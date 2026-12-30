-- Reverse 20261230033000_library_place_names: both readers as they were, the writer and the view gone. Words people gave are testimony, so the
-- table is dropped only when it is empty; otherwise it stays, unread.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
CREATE OR REPLACE VIEW public.v_library_career_work WITH (security_invoker = true) AS
SELECT w.user_id,
       extract(year FROM w.session_date)::integer AS year,
       w.place_id,
       p.name AS place,
       p.area,
       count(*)::integer AS sessions,
       count(DISTINCT w.vehicle_id)::integer AS vehicles,
       array_agg(DISTINCT w.vehicle_id) AS vehicle_ids,
       min(w.session_date) AS first_day,
       max(w.session_date) AS last_day,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'own_photos'))::integer AS placed_by_own_photos,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'library_window'))::integer AS placed_by_library
  FROM public.work_sessions w
  LEFT JOIN public.library_places p ON p.place_id = w.place_id
 WHERE (SELECT auth.uid()) IS NULL OR w.user_id = (SELECT auth.uid())
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;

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

DROP FUNCTION IF EXISTS public.record_library_place_name(uuid, text);
DROP VIEW IF EXISTS public.v_library_places_named;
DELETE FROM public.pipeline_registry WHERE table_name = 'library_place_names';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.library_place_names) THEN DROP TABLE public.library_place_names; END IF;
END $$;
COMMIT;
