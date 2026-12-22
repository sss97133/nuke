-- library_career_map_v1: a person's photo library mapped into places and the runs of days they were there.
-- Metadata only (MVP gate 1): it reads library_inventory's capture time and its coarsened location; no pixel, no model.
--
-- Source: library_inventory (20261112000000) holds one row per device-library asset with creation_date and a location
-- already rounded on the phone to 2 decimals (~1.1 km). Its gate_verdict 'at_site' is the phone's own test against the
-- user's confirmed sites (SiteStore.isAtSite: user_sites rows, radius per row; with none confirmed, Config.shopLocations),
-- frozen once a row leaves 'pending'. This map does not use gate_verdict: it rebuilds places from the coordinates.
--
-- Objects:
--   platform_config 'library_career_map'  the rule row: span gap, seed threshold, attach window, undated cutoff, basis.
--   library_places                         one row per user x place; random uuid ids, stable across rebuilds (keyed on the
--                                           place's seed cell), name and area cited by table and row id.
--   library_place_cells                    which 0.01-degree cell belongs to which place (derived, rebuilt per user).
--   library_career_map_builds              one row per user: when the places were built, from which inventory runs, rules.
--   library_career_map_build(uuid)         the fold for one user (service_role and the cron job only).
--   library_career_map_refresh(integer)    the cron cursor: rebuilds users whose inventory changed since their build.
--   library_career_map(uuid, integer)      the owner's reader: per year, top places by days present, with their spans.
--
-- Places: a cell is the coarse (lat, lon) pair as stored. A cell that holds a named row the user is tied to (an
-- organization the user is a contributor of, its organization_locations, a known_places row linked to one of those
-- organizations, or one of the user's own user_sites) is its own place and never absorbs a neighbour, so a name always
-- means "photos inside the cell holding that row". Of the other cells, one seen on at least seed_min_days days seeds a
-- place; a lighter cell joins the busiest adjacent unnamed seed (grid neighbour, no chaining), or seeds its own.
-- A named place says "cell containing X": at this precision home and a shop a few hundred metres apart can share or
-- swap cells, and an affiliation row says nothing about the dates the person was there.
--
-- Days: a located photo's day is its local solar day (UTC + longitude/15 h), so a trip abroad is not split at a
-- foreign midnight. Unlocated photos and screenshots (the phone stores no location for them) are attached by time to the
-- nearest located photo within attach_window_hours and counted separately as assumed-from-time; they never create a
-- place or a day. creation_date before undated_before (the 1969-12-31 null fallback) is excluded and counted.
--
-- Privacy: these are a person's private locations. Every table is owner-only under RLS; nothing is granted to anon.
-- The reader is SECURITY INVOKER and refuses any p_user other than the caller. Coordinates stay at the inventory's
-- 2-decimal grain. The build is a SECURITY DEFINER fold callable by service_role only.
--
-- Revert: SELECT cron.unschedule('library-career-map-refresh'); DROP FUNCTION public.library_career_map(uuid, integer),
--   public.library_career_map_refresh(integer), public.library_career_map_build(uuid);
--   DROP TABLE public.library_place_cells, public.library_places, public.library_career_map_builds;
--   DELETE FROM public.platform_config WHERE config_key = 'library_career_map';  (derived rows only; no testimony)

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- 1. The rule row --------------------------------------------------------------------------------------------------
INSERT INTO public.platform_config (config_key, config_value, description)
VALUES ('library_career_map', jsonb_build_object(
  'version', 1,
  'span_gap_days', 30,
  'seed_min_days', 5,
  'attach_window_hours', 3,
  'undated_before', '1970-01-02',
  'area_max_km', 15,
  'area_min_sample', 3,
  'basis', jsonb_build_object(
    'span_gap_days', 'A span ends when a place goes more than 30 days with no located photo there. Measured 2026-12-22 on the one library in library_inventory (83,466 rows), after this clustering, over the 11 places with 50 or more days: 3,326 gaps between consecutive photo-days at the same place; 86.6% are 7 days or less, 90.5% 14 or less, 93.8% 30 or less, 96.1% 60 or less. Gaps per gap-day fall from 18.4 (8-14 days) to 6.9 (15-30) to 2.5 (31-60) to 1.2 (61-120): there is no clean elbow, and 30 days is where a month with no photo starts a new run. A gap is days with no photo, not proof of absence.',
    'seed_min_days', 'A cell seen on 5 or more distinct days is a place of its own; a lighter cell is a drive-by or a rounding spill and joins a busy unnamed neighbour. On 2026-12-22 98 of 997 located cells reached 5 days.',
    'attach_window_hours', 'An unlocated photo or screenshot is attributed to the place of the nearest located photo within 3 hours, else to no place. Assumed from time, never seen in the photo.',
    'undated_before', 'PhotoKit reports 1969-12-31 when the date is missing; such rows are excluded and counted (1 row on 2026-12-22).',
    'area_max_km', 'The area label is the nearest city_geocode_lookup row within 15 km of the place centroid; none beyond that. It is an area hint, not the place.',
    'area_min_sample', 'Only city_geocode_lookup rows built from 3 or more coordinates: on 2026-12-22 single-sample rows included a city from another state sitting on the coordinate of a large Nevada city.')),
  'Rules for library_career_map_build / library_career_map (migration 20261222040000): span gap, seed threshold, unlocated attach window, undated cutoff, area radius and sample floor, with the basis of each.')
ON CONFLICT (config_key) DO NOTHING;

-- 2. Tables ----------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.library_career_map_builds (
  user_id      uuid        PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
  built_at     timestamptz NOT NULL DEFAULT now(),
  rules        jsonb       NOT NULL,     -- the platform_config value the build used
  inventory    jsonb       NOT NULL,     -- rows, located, undated_excluded, runs [{run_id, rows}], newest_last_seen_at
  places       integer     NOT NULL,
  cells        integer     NOT NULL,
  duration_ms  integer
);
COMMENT ON TABLE public.library_career_map_builds IS
  'One row per user: the last library_career_map_build run (what it read from library_inventory, which rules). The reader cites it. Derived; rebuilt in place.';

CREATE TABLE IF NOT EXISTS public.library_places (
  place_id      uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid        NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  seed_lat      numeric(6,2) NOT NULL,
  seed_lon      numeric(7,2) NOT NULL,
  kind          text        NOT NULL CHECK (kind IN ('named_cell','cluster')),
  active        boolean     NOT NULL DEFAULT true,
  centroid_lat  numeric(6,2),
  centroid_lon  numeric(7,2),
  cells         integer     NOT NULL DEFAULT 0,
  photos        integer     NOT NULL DEFAULT 0,
  days_present  integer     NOT NULL DEFAULT 0,
  first_day     date,
  last_day      date,
  name          text,
  name_ambiguous boolean    NOT NULL DEFAULT false,
  name_rows     jsonb       NOT NULL DEFAULT '[]'::jsonb,
  area          text,
  area_row      jsonb,
  first_built_at timestamptz NOT NULL DEFAULT now(),
  built_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, seed_lat, seed_lon)
);
COMMENT ON TABLE public.library_places IS
  'Places in one person''s photo library, built from library_inventory time and coarse location only (library_career_map_build). place_id is random and stable while the seed cell is unchanged; a place no longer produced is kept with active=false. name and area cite their source rows in name_rows / area_row. Owner-only.';
COMMENT ON COLUMN public.library_places.name_rows IS
  'Every named row whose coordinates round into this place''s cells: [{table, id, name, kind, organization_id, role, start_date}]. name is the first by priority (organizations, organization_locations, known_places, user_sites); name_ambiguous when more than one organization or named site.';
COMMENT ON COLUMN public.library_places.kind IS
  'named_cell: exactly the cell holding a named row the user is tied to; cluster: an unnamed busy cell plus adjacent light cells.';

CREATE TABLE IF NOT EXISTS public.library_place_cells (
  user_id   uuid         NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  cell_lat  numeric(6,2) NOT NULL,
  cell_lon  numeric(7,2) NOT NULL,
  place_id  uuid         NOT NULL REFERENCES public.library_places (place_id) ON DELETE CASCADE,
  photos    integer      NOT NULL,
  days      integer      NOT NULL,
  PRIMARY KEY (user_id, cell_lat, cell_lon)
);
CREATE INDEX IF NOT EXISTS library_place_cells_place_idx ON public.library_place_cells (place_id);
COMMENT ON TABLE public.library_place_cells IS
  'Cell to place membership for library_places (derived by library_career_map_build; replaced per user on each build). Owner-only.';

ALTER TABLE public.library_career_map_builds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_places            ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_place_cells       ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS library_career_map_builds_owner_select ON public.library_career_map_builds;
CREATE POLICY library_career_map_builds_owner_select ON public.library_career_map_builds
  FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
DROP POLICY IF EXISTS library_places_owner_select ON public.library_places;
CREATE POLICY library_places_owner_select ON public.library_places
  FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
DROP POLICY IF EXISTS library_place_cells_owner_select ON public.library_place_cells;
CREATE POLICY library_place_cells_owner_select ON public.library_place_cells
  FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
REVOKE ALL ON public.library_career_map_builds, public.library_places, public.library_place_cells FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.library_career_map_builds, public.library_places, public.library_place_cells TO authenticated;
GRANT ALL ON public.library_career_map_builds, public.library_places, public.library_place_cells TO service_role;

-- 3. The fold for one user --------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.library_career_map_build(p_user uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rules    jsonb;
  v_seedmin  integer;
  v_cutoff   timestamptz;
  v_area_km  numeric;
  v_area_min integer;
  v_t0       timestamptz := clock_timestamp();
  v_now      timestamptz := now();
  c          record;
  v_sla      numeric;
  v_slo      numeric;
  v_inv      jsonb;
  v_places   integer;
  v_cells    integer;
BEGIN
  IF p_user IS NULL THEN RAISE EXCEPTION 'library_career_map_build: user required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('library_career_map:' || p_user::text, 0));

  SELECT config_value INTO v_rules FROM public.platform_config WHERE config_key = 'library_career_map';
  IF v_rules IS NULL THEN RAISE EXCEPTION 'library_career_map_build: rule row platform_config.library_career_map missing'; END IF;
  v_seedmin := (v_rules ->> 'seed_min_days')::integer;
  v_cutoff  := (v_rules ->> 'undated_before')::timestamptz;
  v_area_km := (v_rules ->> 'area_max_km')::numeric;
  v_area_min := COALESCE((v_rules ->> 'area_min_sample')::integer, 1);

  -- what the build read, for the reader to cite
  SELECT jsonb_build_object(
           'rows', count(*),
           'located', count(*) FILTER (WHERE li.has_location AND li.loc_lat_coarse IS NOT NULL AND li.loc_lon_coarse IS NOT NULL
                                         AND li.creation_date >= v_cutoff),
           'undated_excluded', count(*) FILTER (WHERE li.creation_date IS NULL OR li.creation_date < v_cutoff),
           'newest_last_seen_at', max(li.last_seen_at))
    INTO v_inv
  FROM public.library_inventory li WHERE li.user_id = p_user;
  v_inv := v_inv || jsonb_build_object('runs', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('run_id', r.inventory_run_id, 'rows', r.n, 'last_seen_at', r.last_seen) ORDER BY r.last_seen)
    FROM (SELECT li.inventory_run_id, count(*) AS n, max(li.last_seen_at) AS last_seen
          FROM public.library_inventory li WHERE li.user_id = p_user GROUP BY 1) r), '[]'::jsonb));

  -- cells with photo and solar-day counts
  CREATE TEMP TABLE _cells ON COMMIT DROP AS
  SELECT li.loc_lat_coarse AS la, li.loc_lon_coarse AS lo, count(*)::integer AS photos,
         count(DISTINCT ((li.creation_date AT TIME ZONE 'UTC') + make_interval(secs => (li.loc_lon_coarse * 240)::double precision))::date)::integer AS days,
         false AS anchored, NULL::numeric(6,2) AS seed_la, NULL::numeric(7,2) AS seed_lo
  FROM public.library_inventory li
  WHERE li.user_id = p_user AND li.has_location AND li.loc_lat_coarse IS NOT NULL AND li.loc_lon_coarse IS NOT NULL
    AND li.creation_date >= v_cutoff
  GROUP BY 1, 2;

  -- named rows the user is tied to, rounded with the inventory's own 2-decimal rule
  CREATE TEMP TABLE _anchors ON COMMIT DROP AS
  WITH orgs AS (
    SELECT DISTINCT ON (oc.organization_id) oc.organization_id, oc.role, oc.start_date
    FROM public.organization_contributors oc
    WHERE oc.user_id = p_user AND COALESCE(oc.status, 'active') = 'active'
    ORDER BY oc.organization_id, oc.start_date NULLS LAST)
  SELECT round(o.latitude, 2) AS la, round(o.longitude, 2) AS lo, 1 AS prio, 'organizations' AS tbl, o.id::text AS id,
         o.name, 'organization' AS kind, o.id AS organization_id, g.role, g.start_date
  FROM orgs g JOIN public.organizations o ON o.id = g.organization_id
  WHERE o.latitude IS NOT NULL AND o.longitude IS NOT NULL
  UNION ALL
  SELECT round(ol.latitude, 2), round(ol.longitude, 2), 2, 'organization_locations', ol.id::text,
         o.name, 'organization_location', o.id, g.role, g.start_date
  FROM orgs g JOIN public.organization_locations ol ON ol.organization_id = g.organization_id
  JOIN public.organizations o ON o.id = g.organization_id
  WHERE ol.latitude IS NOT NULL AND ol.longitude IS NOT NULL
  UNION ALL
  SELECT round(kp.latitude::numeric, 2), round(kp.longitude::numeric, 2), 3, 'known_places', kp.id::text,
         kp.name, COALESCE(kp.place_type, 'place'), g.organization_id, g.role, g.start_date
  FROM public.known_places kp
  JOIN orgs g ON kp.metadata ->> 'organization_id' = g.organization_id::text
  WHERE kp.latitude IS NOT NULL AND kp.longitude IS NOT NULL
  UNION ALL
  SELECT round(us.lat::numeric, 2), round(us.lon::numeric, 2), 4, 'user_sites', us.id::text,
         CASE WHEN us.name ~ '^SITE [0-9]+$' THEN NULL ELSE us.name END, 'confirmed_site', NULL::uuid, NULL, us.created_at::date
  FROM public.user_sites us
  WHERE us.user_id = p_user AND us.lat IS NOT NULL AND us.lon IS NOT NULL;

  UPDATE _cells SET anchored = true, seed_la = la, seed_lo = lo
  WHERE (la, lo) IN (SELECT a.la, a.lo FROM _anchors a);

  -- leader assignment: named cells and busy cells seed; light cells join the busiest adjacent unnamed seed
  FOR c IN SELECT la, lo, days FROM _cells WHERE NOT anchored
           ORDER BY (days >= v_seedmin) DESC, days DESC, photos DESC, la, lo LOOP
    v_sla := NULL; v_slo := NULL;
    IF c.days < v_seedmin THEN
      SELECT s.la, s.lo INTO v_sla, v_slo FROM _cells s
      WHERE s.seed_la = s.la AND s.seed_lo = s.lo AND NOT s.anchored
        AND abs(s.la - c.la) <= 0.01 AND abs(s.lo - c.lo) <= 0.01
      ORDER BY s.days DESC, s.photos DESC, s.la, s.lo LIMIT 1;
    END IF;
    UPDATE _cells SET seed_la = COALESCE(v_sla, c.la), seed_lo = COALESCE(v_slo, c.lo)
    WHERE la = c.la AND lo = c.lo;
  END LOOP;

  -- places: upsert by seed cell so ids survive rebuilds
  INSERT INTO public.library_places AS p (user_id, seed_lat, seed_lon, kind, active, built_at)
  SELECT p_user, s.la, s.lo, CASE WHEN s.anchored THEN 'named_cell' ELSE 'cluster' END, true, v_now
  FROM _cells s WHERE s.seed_la = s.la AND s.seed_lo = s.lo
  ON CONFLICT (user_id, seed_lat, seed_lon) DO UPDATE SET kind = EXCLUDED.kind, active = true, built_at = v_now;
  UPDATE public.library_places SET active = false, built_at = v_now
  WHERE user_id = p_user AND active AND built_at <> v_now;

  DELETE FROM public.library_place_cells WHERE user_id = p_user;
  INSERT INTO public.library_place_cells (user_id, cell_lat, cell_lon, place_id, photos, days)
  SELECT p_user, s.la, s.lo, p.place_id, s.photos, s.days
  FROM _cells s JOIN public.library_places p ON p.user_id = p_user AND p.seed_lat = s.seed_la AND p.seed_lon = s.seed_lo;

  -- place totals over the union of member cells' days
  WITH d AS (
    SELECT pc.place_id, count(*) AS photos,
           count(DISTINCT ((li.creation_date AT TIME ZONE 'UTC') + make_interval(secs => (li.loc_lon_coarse * 240)::double precision))::date) AS days,
           min(((li.creation_date AT TIME ZONE 'UTC') + make_interval(secs => (li.loc_lon_coarse * 240)::double precision))::date) AS first_day,
           max(((li.creation_date AT TIME ZONE 'UTC') + make_interval(secs => (li.loc_lon_coarse * 240)::double precision))::date) AS last_day
    FROM public.library_inventory li
    JOIN public.library_place_cells pc ON pc.user_id = li.user_id AND pc.cell_lat = li.loc_lat_coarse AND pc.cell_lon = li.loc_lon_coarse
    WHERE li.user_id = p_user AND li.has_location AND li.creation_date >= v_cutoff
    GROUP BY 1),
  w AS (
    SELECT pc.place_id, count(*) AS cells,
           round(sum(pc.cell_lat * pc.photos) / sum(pc.photos), 2) AS clat,
           round(sum(pc.cell_lon * pc.photos) / sum(pc.photos), 2) AS clon
    FROM public.library_place_cells pc WHERE pc.user_id = p_user GROUP BY 1)
  UPDATE public.library_places p SET
    cells = w.cells, photos = d.photos, days_present = d.days, first_day = d.first_day, last_day = d.last_day,
    centroid_lat = w.clat, centroid_lon = w.clon
  FROM d JOIN w USING (place_id) WHERE p.place_id = d.place_id;

  -- names: every anchor whose cell is one of the place's cells (cleared first, so a lost anchor clears its name)
  UPDATE public.library_places SET name = NULL, name_rows = '[]'::jsonb, name_ambiguous = false, area = NULL, area_row = NULL
  WHERE user_id = p_user;
  -- The name is the organization (or named site) with the most rows agreeing on this cell; ties go to the stronger
  -- source. Rows from different tables can put one organization in different cells, so every candidate is kept.
  WITH pa AS (
    SELECT pc.place_id, a.*, COALESCE(a.organization_id::text, a.tbl || ':' || a.id) AS ident
    FROM public.library_place_cells pc JOIN _anchors a ON a.la = pc.cell_lat AND a.lo = pc.cell_lon
    WHERE pc.user_id = p_user),
  cand AS (
    SELECT pa.place_id, pa.ident, count(*) AS votes, min(pa.prio) AS prio,
           (array_agg(pa.name ORDER BY pa.prio, pa.name))[1] AS nm
    FROM pa WHERE pa.name IS NOT NULL GROUP BY 1, 2),
  best AS (
    SELECT DISTINCT ON (cand.place_id) cand.place_id, cand.nm, count(*) OVER (PARTITION BY cand.place_id) AS n_cand
    FROM cand ORDER BY cand.place_id, cand.votes DESC, cand.prio, cand.nm),
  n AS (
    SELECT pa.place_id,
           jsonb_agg(jsonb_build_object('table', pa.tbl, 'id', pa.id, 'name', pa.name, 'kind', pa.kind,
                     'organization_id', pa.organization_id, 'role', pa.role, 'start_date', pa.start_date,
                     'votes', (SELECT cv.votes FROM cand cv WHERE cv.place_id = pa.place_id AND cv.ident = pa.ident))
                     ORDER BY pa.prio, pa.name) AS name_rows,
           max(b.nm) AS name, COALESCE(max(b.n_cand), 0) > 1 AS ambiguous
    FROM pa LEFT JOIN best b ON b.place_id = pa.place_id GROUP BY 1)
  UPDATE public.library_places p SET
    name = n.name, name_rows = n.name_rows, name_ambiguous = n.ambiguous
  FROM n WHERE p.place_id = n.place_id;
  -- area: nearest city_geocode_lookup row within area_max_km (bounding box first, then haversine)
  UPDATE public.library_places p SET area = x.area, area_row = x.area_row
  FROM (
    SELECT p2.place_id, c2.city || ', ' || c2.state AS area,
           jsonb_build_object('table', 'city_geocode_lookup', 'key', jsonb_build_array(c2.city, c2.state), 'km', round(c2.km::numeric, 1)) AS area_row
    FROM public.library_places p2
    CROSS JOIN LATERAL (
      SELECT cg.city, cg.state,
             6371 * 2 * asin(sqrt(power(sin(radians(cg.latitude - p2.centroid_lat) / 2), 2)
               + cos(radians(p2.centroid_lat)) * cos(radians(cg.latitude)) * power(sin(radians(cg.longitude - p2.centroid_lon) / 2), 2))) AS km
      FROM public.city_geocode_lookup cg
      WHERE cg.sample_size >= v_area_min
        AND cg.latitude BETWEEN p2.centroid_lat - 0.25 AND p2.centroid_lat + 0.25
        AND cg.longitude BETWEEN p2.centroid_lon - 0.35 AND p2.centroid_lon + 0.35
      ORDER BY 3 LIMIT 1) c2
    WHERE p2.user_id = p_user AND p2.active AND c2.km <= v_area_km) x
  WHERE p.place_id = x.place_id;
  SELECT count(*) INTO v_places FROM public.library_places WHERE user_id = p_user AND active;
  SELECT count(*) INTO v_cells FROM _cells;
  INSERT INTO public.library_career_map_builds AS b (user_id, built_at, rules, inventory, places, cells, duration_ms)
  VALUES (p_user, v_now, v_rules, v_inv, v_places, v_cells, (extract(epoch FROM clock_timestamp() - v_t0) * 1000)::integer)
  ON CONFLICT (user_id) DO UPDATE SET built_at = EXCLUDED.built_at, rules = EXCLUDED.rules, inventory = EXCLUDED.inventory,
    places = EXCLUDED.places, cells = EXCLUDED.cells, duration_ms = EXCLUDED.duration_ms;

  RETURN jsonb_build_object('user_id', p_user, 'places', v_places, 'cells', v_cells, 'inventory', v_inv - 'runs',
                            'duration_ms', (extract(epoch FROM clock_timestamp() - v_t0) * 1000)::integer);
END $$;

-- 4. The cursor: rebuild users whose inventory moved since their last build ----------------------------------------
CREATE OR REPLACE FUNCTION public.library_career_map_refresh(p_max_users integer DEFAULT 1)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE u record; v_out jsonb := '[]'::jsonb;
BEGIN
  FOR u IN
    SELECT i.user_id FROM (
      SELECT li.user_id, max(li.last_seen_at) AS newest FROM public.library_inventory li GROUP BY 1) i
    LEFT JOIN public.library_career_map_builds b ON b.user_id = i.user_id
    WHERE b.user_id IS NULL OR i.newest > (b.inventory ->> 'newest_last_seen_at')::timestamptz
    ORDER BY b.built_at NULLS FIRST
    LIMIT GREATEST(p_max_users, 1)
  LOOP
    v_out := v_out || public.library_career_map_build(u.user_id);
  END LOOP;
  RETURN jsonb_build_object('rebuilt', jsonb_array_length(v_out), 'builds', v_out);
END $$;

-- 5. The owner's reader ------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.library_career_map(p_user uuid DEFAULT NULL, p_top integer DEFAULT 5)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid    uuid := COALESCE(p_user, auth.uid());
  v_build  public.library_career_map_builds%ROWTYPE;
  v_gap    integer;
  v_win    interval;
  v_cutoff timestamptz;
  v_newest timestamptz;
  v_years  jsonb;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'library_career_map: not authenticated' USING ERRCODE = '28000'; END IF;
  IF auth.uid() IS NOT NULL AND v_uid <> auth.uid() THEN
    RAISE EXCEPTION 'library_career_map: a person reads only their own map' USING ERRCODE = '42501';
  END IF;
  IF auth.uid() IS NULL AND current_user NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'library_career_map: not authenticated' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_build FROM public.library_career_map_builds WHERE user_id = v_uid;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('user_id', v_uid, 'status', 'not_built',
      'inherits', jsonb_build_object('library_career_map_builds', NULL));
  END IF;
  v_gap    := (v_build.rules ->> 'span_gap_days')::integer;
  v_win    := make_interval(hours => (v_build.rules ->> 'attach_window_hours')::integer);
  v_cutoff := (v_build.rules ->> 'undated_before')::timestamptz;
  SELECT max(li.last_seen_at) INTO v_newest FROM public.library_inventory li WHERE li.user_id = v_uid;

  WITH rows AS (
    SELECT li.creation_date AS ts, li.is_screenshot, pc.place_id,
           CASE WHEN pc.place_id IS NOT NULL THEN
             ((li.creation_date AT TIME ZONE 'UTC') + make_interval(secs => (li.loc_lon_coarse * 240)::double precision))::date END AS day
    FROM public.library_inventory li
    LEFT JOIN public.library_place_cells pc
      ON pc.user_id = li.user_id AND li.has_location AND pc.cell_lat = li.loc_lat_coarse AND pc.cell_lon = li.loc_lon_coarse
    WHERE li.user_id = v_uid AND li.creation_date >= v_cutoff),
  grp AS (
    SELECT r.*, count(r.place_id) OVER (ORDER BY r.ts, r.place_id NULLS LAST ROWS UNBOUNDED PRECEDING) AS g_prev,
                count(r.place_id) OVER (ORDER BY r.ts DESC, r.place_id NULLS LAST ROWS UNBOUNDED PRECEDING) AS g_next
    FROM rows r),
  nb AS (
    SELECT g.*,
           first_value(g.ts)       OVER (PARTITION BY g.g_prev ORDER BY g.ts, g.place_id NULLS LAST) AS p_ts,
           first_value(g.place_id) OVER (PARTITION BY g.g_prev ORDER BY g.ts, g.place_id NULLS LAST) AS p_place,
           first_value(g.day)      OVER (PARTITION BY g.g_prev ORDER BY g.ts, g.place_id NULLS LAST) AS p_day,
           first_value(g.ts)       OVER (PARTITION BY g.g_next ORDER BY g.ts DESC, g.place_id NULLS LAST) AS n_ts,
           first_value(g.place_id) OVER (PARTITION BY g.g_next ORDER BY g.ts DESC, g.place_id NULLS LAST) AS n_place,
           first_value(g.day)      OVER (PARTITION BY g.g_next ORDER BY g.ts DESC, g.place_id NULLS LAST) AS n_day
    FROM grp g),
  att AS (   -- every dated row gets a place and day: located ones by coordinates, the rest by the nearest located neighbour
    SELECT CASE WHEN n.place_id IS NOT NULL THEN 'located' ELSE 'by_time' END AS how, n.is_screenshot,
           COALESCE(n.place_id, CASE
             WHEN n.p_place IS NOT NULL AND n.g_prev > 0 AND n.ts - n.p_ts <= v_win
                  AND (n.n_place IS NULL OR n.g_next = 0 OR n.ts - n.p_ts <= n.n_ts - n.ts) THEN n.p_place
             WHEN n.n_place IS NOT NULL AND n.g_next > 0 AND n.n_ts - n.ts <= v_win THEN n.n_place END) AS place_id,
           COALESCE(n.day, CASE
             WHEN n.p_place IS NOT NULL AND n.g_prev > 0 AND n.ts - n.p_ts <= v_win
                  AND (n.n_place IS NULL OR n.g_next = 0 OR n.ts - n.p_ts <= n.n_ts - n.ts) THEN n.p_day
             WHEN n.n_place IS NOT NULL AND n.g_next > 0 AND n.n_ts - n.ts <= v_win THEN n.n_day END) AS day,
           extract(year FROM n.ts AT TIME ZONE 'UTC')::integer AS ts_year
    FROM nb n),
  pd AS (    -- place x day; a day counts as present only from located photos
    SELECT a.place_id, a.day,
           count(*) FILTER (WHERE a.how = 'located') AS photos,
           count(*) FILTER (WHERE a.how = 'by_time' AND a.is_screenshot) AS ss,
           count(*) FILTER (WHERE a.how = 'by_time' AND NOT a.is_screenshot) AS unloc
    FROM att a WHERE a.place_id IS NOT NULL GROUP BY 1, 2),
  pdp AS (SELECT * FROM pd WHERE photos > 0),
  lg AS (
    SELECT p.*, p.day - lag(p.day) OVER (PARTITION BY p.place_id ORDER BY p.day) AS gap FROM pdp p),
  isl AS (
    SELECT l.*, sum(CASE WHEN l.gap > v_gap THEN 1 ELSE 0 END) OVER (PARTITION BY l.place_id ORDER BY l.day) AS span_no
    FROM lg l),
  sp AS (
    SELECT i.place_id, i.span_no, min(i.day) AS first_day, max(i.day) AS last_day, count(*) AS days_present,
           sum(i.photos) AS photos, sum(i.ss) AS ss, sum(i.unloc) AS unloc
    FROM isl i GROUP BY 1, 2),
  -- rows attached by time to a day with no located photo at that place still count toward the span they fall inside
  sp2 AS (
    SELECT s.place_id, s.span_no, s.first_day, s.last_day, s.days_present, s.photos,
           s.ss + COALESCE(sum(x.ss), 0) AS ss, s.unloc + COALESCE(sum(x.unloc), 0) AS unloc
    FROM sp s LEFT JOIN pd x ON x.place_id = s.place_id AND x.photos = 0 AND x.day BETWEEN s.first_day AND s.last_day
    GROUP BY s.place_id, s.span_no, s.first_day, s.last_day, s.days_present, s.photos, s.ss, s.unloc),
  py AS (    -- place x year
    SELECT p.place_id, extract(year FROM p.day)::integer AS yr, count(*) AS days, sum(p.photos) AS photos
    FROM pdp p GROUP BY 1, 2),
  ranked AS (
    SELECT py.*, row_number() OVER (PARTITION BY py.yr ORDER BY py.days DESC, py.photos DESC, py.place_id) AS rk FROM py),
  yt AS (    -- year totals over every dated row (screenshots and unlocated included), by capture year in UTC
    SELECT a.ts_year AS yr, count(*) AS dated_rows,
           count(*) FILTER (WHERE a.how = 'located') AS located,
           count(*) FILTER (WHERE a.how = 'by_time' AND a.place_id IS NOT NULL) AS attached_by_time,
           count(*) FILTER (WHERE a.how = 'by_time' AND a.place_id IS NULL) AS unplaced,
           count(*) FILTER (WHERE a.is_screenshot) AS screenshots
    FROM att a GROUP BY 1),
  yd AS (SELECT extract(year FROM p.day)::integer AS yr, count(DISTINCT p.day) AS located_days, count(DISTINCT p.place_id) AS places
         FROM pdp p GROUP BY 1)
  SELECT jsonb_agg(jsonb_build_object(
           'year', yt.yr,
           'dated_rows', yt.dated_rows, 'located_rows', yt.located, 'attached_by_time', yt.attached_by_time,
           'unplaced_rows', yt.unplaced, 'screenshots', yt.screenshots,
           'located_days', COALESCE(yd.located_days, 0), 'places_seen', COALESCE(yd.places, 0),
           'top_places', COALESCE((
             SELECT jsonb_agg(jsonb_build_object(
                      'place_id', r.place_id, 'name', lp.name, 'name_ambiguous', lp.name_ambiguous, 'name_rows', lp.name_rows,
                      'area', lp.area, 'area_row', lp.area_row, 'kind', lp.kind,
                      'centroid', jsonb_build_array(lp.centroid_lat, lp.centroid_lon), 'cells', lp.cells,
                      'days_present', r.days, 'photos', r.photos, 'rank', r.rk,
                      'spans', (SELECT jsonb_agg(jsonb_build_object(
                                  'first_day', s.first_day, 'last_day', s.last_day, 'days_present', s.days_present,
                                  'photos', s.photos, 'screenshots_by_time', s.ss, 'unlocated_photos_by_time', s.unloc,
                                  'screenshot_share', round(s.ss::numeric / NULLIF(s.photos + s.ss + s.unloc, 0), 3))
                                  ORDER BY s.first_day)
                                FROM sp2 s WHERE s.place_id = r.place_id
                                  AND s.first_day <= make_date(yt.yr, 12, 31) AND s.last_day >= make_date(yt.yr, 1, 1)))
                    ORDER BY r.rk)
             FROM ranked r JOIN public.library_places lp ON lp.place_id = r.place_id
             WHERE r.yr = yt.yr AND r.rk <= GREATEST(p_top, 1)), '[]'::jsonb))
         ORDER BY yt.yr)
    INTO v_years
  FROM yt LEFT JOIN yd ON yd.yr = yt.yr;

  RETURN jsonb_build_object(
    'user_id', v_uid,
    'status', CASE WHEN v_newest > (v_build.inventory ->> 'newest_last_seen_at')::timestamptz THEN 'stale' ELSE 'current' END,
    'years', COALESCE(v_years, '[]'::jsonb),
    'definitions', jsonb_build_object(
      'day', 'located photo: local solar day (UTC + longitude/15 h); unlocated row: the day of the located photo it is attached to',
      'days_present', 'distinct days with at least one located photo in the place''s cells; days overlap across places, so a year can sum past 365',
      'span', 'consecutive present days at one place with no gap longer than span_gap_days',
      'by_time', 'unlocated photos and screenshots attributed to the nearest located photo within attach_window_hours: assumed from time, not seen',
      'year_totals', 'dated_rows and its parts are by capture year in UTC; top_places days are by solar day'),
    'inherits', jsonb_build_object(
      'library_inventory', v_build.inventory || jsonb_build_object('newest_last_seen_at_now', v_newest),
      'library_career_map_builds', jsonb_build_object('built_at', v_build.built_at, 'places', v_build.places, 'cells', v_build.cells),
      'library_places', 'place_id, name_rows (organizations, organization_locations, known_places, user_sites), area_row (city_geocode_lookup)',
      'rules', jsonb_build_object('table', 'platform_config', 'config_key', 'library_career_map', 'value', v_build.rules - 'basis')));
END $$;

COMMENT ON FUNCTION public.library_career_map(uuid, integer) IS
  'Owner reader: one person''s photo library as places and spans by year (top p_top places per year by days present), built from library_inventory time and coarse location only. Cites the inventory runs, the build and the rule row it used. Owner-only; never granted to anon.';

REVOKE ALL ON FUNCTION public.library_career_map_build(uuid), public.library_career_map_refresh(integer),
  public.library_career_map(uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.library_career_map_build(uuid), public.library_career_map_refresh(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.library_career_map(uuid, integer) TO authenticated, service_role;

-- 6. The job ------------------------------------------------------------------------------------------------------------
DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'library-career-map-refresh';
  PERFORM cron.schedule('library-career-map-refresh', '17,47 * * * *',
    $cmd$SET lock_timeout = '5s'; SELECT public.library_career_map_refresh(1);$cmd$);
END
$job$;

SELECT public.job_registry_register('library-career-map-refresh', 'library',
  'Rebuilds library_places / library_place_cells for users whose library_inventory changed since their last build (cursor: max(last_seen_at) vs library_career_map_builds.inventory.newest_last_seen_at), one user per run.',
  10000, 2, 0.2, interval '1 day', 0.02,
  'Two runs an hour. A run with nothing to rebuild is one grouped scan of library_inventory (83,466 rows, one user, 2026-12-22). A rebuild of that user reads its rows about four times plus a loop over its 997 cells; measured on a local copy of that user''s rows at 1.2-1.6 s, inside the role''s 10 s statement_timeout, which the job does not raise. The inventory rewrites last_seen_at on each phone rescan (6 h incremental, weekly full), so a user is rebuilt a few times a week at most.',
  'library-career-map', false, 3,
  'supabase/migrations/20261222040000_library_career_map_v1.sql');

COMMIT;
