-- Island zones: the island, its quartiers and its cadastral sections as keyed rows, folded to parcels, so anything
-- said about a place by quartier or section (a utility outage, an event) is an edge, not a name.
--
--   island.zone         one row per zone_key. Contract (the landers' join key):
--                         sbh:island                    the whole island
--                         sbh:quartier:<slug>           a quartier; slug = name with accents stripped, lowercased,
--                                                       every run of non [a-z0-9] -> '-' ('Anse des Lézards' ->
--                                                       'anse-des-lezards', 'Saint-Jean' -> 'saint-jean')
--                         sbh:section:<AA>              a cadastral section (island.parcel.section)
--                       Quartiers land through island_land_zones; the island and every section present in
--                       island.parcel are kept by the fold itself (centroid = mean of their parcels' points).
--   island.zone_parcel  fold: which parcels a zone covers. island -> every parcel; section -> its parcels;
--                       quartier -> each parcel of the quartier's sections goes to the nearest quartier centroid
--                       among the quartiers listing that section (quartier_nearest), or to the only quartier listing
--                       it when that one has no centroid (quartier_only_in_section). A quartier is a named place
--                       with no published boundary, so quartier parcels are an inference and say so in method.
--   island.pulse_zone   edge: a concierge_pulse row (an outage notice, an event) is about these zones. A link table,
--                       not concierge_pulse.zone_id: one outage notice names up to 18 quartiers (outages.csv,
--                       2026-12-10), and a scalar column would keep one of them.
--   public.v_island_zone  anon read: zone, centroid, parcel count, and whether a utility outage is live there now.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

CREATE TABLE island.zone (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  zone_key        text NOT NULL UNIQUE
                  CHECK (zone_key ~ '^sbh:(island|quartier:[a-z0-9]+(-[a-z0-9]+)*|section:[A-Z]{2})$'),
  kind            text NOT NULL CHECK (kind IN ('island', 'quartier', 'section')),
  name            text NOT NULL CHECK (name <> ''),
  parent_zone_id  uuid REFERENCES island.zone(id) ON DELETE RESTRICT,
  aliases         text[] NOT NULL DEFAULT '{}',
  sections        text[] NOT NULL DEFAULT '{}',
  lat             numeric(9,6),
  lon             numeric(9,6),
  centroid_source text,
  document_id     uuid REFERENCES island.document(id),
  landed_at       timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CHECK (split_part(zone_key, ':', 2) = kind),
  CHECK ((lat IS NULL) = (lon IS NULL) AND (lat IS NULL OR centroid_source IS NOT NULL)),
  CHECK (lat IS NULL OR (lat BETWEEN 17.8 AND 18.0 AND lon BETWEEN -63.0 AND -62.7)),
  CHECK (parent_zone_id <> id)
);
COMMENT ON TABLE island.zone IS 'A place on the island addressed by zone_key: sbh:island, sbh:quartier:<slug>, sbh:section:<AA>. Quartiers land through island_land_zones; the island and the cadastral sections are kept by island_fold_zone_parcels.';

CREATE TABLE island.zone_parcel (
  zone_id     uuid NOT NULL REFERENCES island.zone(id) ON DELETE RESTRICT,
  parcel      text NOT NULL REFERENCES island.parcel(parcel) ON DELETE RESTRICT,
  method      text NOT NULL CHECK (method IN ('island', 'section', 'quartier_nearest', 'quartier_only_in_section')),
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (zone_id, parcel)
);
CREATE INDEX zone_parcel_parcel_idx ON island.zone_parcel (parcel);
COMMENT ON TABLE island.zone_parcel IS 'Fold (island_fold_zone_parcels): the parcels a zone covers, with how. Quartier membership is inferred (nearest quartier centroid within the parcel''s section); island and section membership is exact.';

CREATE TABLE island.pulse_zone (
  pulse_id    uuid NOT NULL REFERENCES public.concierge_pulse(id) ON DELETE CASCADE,
  zone_id     uuid NOT NULL REFERENCES island.zone(id) ON DELETE RESTRICT,
  asserted_by text NOT NULL,
  landed_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (pulse_id, zone_id)
);
CREATE INDEX pulse_zone_zone_idx ON island.pulse_zone (zone_id);
COMMENT ON TABLE island.pulse_zone IS 'Edge: this concierge_pulse row (an outage notice, an event) is about this zone. Written by island_land_pulse_zones by the pulse''s event_key.';

ALTER TABLE island.zone        ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.zone_parcel ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.pulse_zone  ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON island.zone, island.zone_parcel, island.pulse_zone TO service_role;

-- Fold: keep the island and section zones, then recompute zone_parcel. Deterministic from island.zone and
-- island.parcel; rows that no longer follow are removed (a fold, not testimony).
CREATE FUNCTION public.island_fold_zone_parcels() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  n_zone int;
  n_up int;
  n_del int;
  v_island uuid;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_zone_parcels', true);
  DROP TABLE IF EXISTS pg_temp.pc, pg_temp.want;

  CREATE TEMP TABLE pc ON COMMIT DROP AS
  SELECT p.parcel, p.section,
         public.st_y(public.st_pointonsurface(p.geom))::numeric AS plat,
         public.st_x(public.st_pointonsurface(p.geom))::numeric AS plon
    FROM island.parcel p
   WHERE p.geom IS NOT NULL;

  INSERT INTO island.zone AS z (zone_key, kind, name, lat, lon, centroid_source)
  SELECT 'sbh:island', 'island', 'Saint-Barthélemy', round(avg(plat), 6), round(avg(plon), 6),
         'cadastre: mean point of ' || count(*) || ' parcels'
    FROM pc
  UNION ALL
  SELECT 'sbh:section:' || section, 'section', 'Section ' || section, round(avg(plat), 6), round(avg(plon), 6),
         'cadastre: mean point of ' || count(*) || ' parcels'
    FROM pc WHERE section ~ '^[A-Z]{2}$' GROUP BY section
  ON CONFLICT (zone_key) DO UPDATE SET lat = EXCLUDED.lat, lon = EXCLUDED.lon,
    centroid_source = EXCLUDED.centroid_source, updated_at = now()
  WHERE (z.lat, z.lon, z.centroid_source) IS DISTINCT FROM (EXCLUDED.lat, EXCLUDED.lon, EXCLUDED.centroid_source);
  GET DIAGNOSTICS n_zone = ROW_COUNT;

  SELECT id INTO v_island FROM island.zone WHERE zone_key = 'sbh:island';
  UPDATE island.zone SET parent_zone_id = v_island, updated_at = now()
   WHERE kind IN ('section', 'quartier') AND parent_zone_id IS NULL AND id <> v_island;

  CREATE TEMP TABLE want ON COMMIT DROP AS
  SELECT v_island AS zone_id, pc.parcel, 'island'::text AS method FROM pc
  UNION ALL
  SELECT z.id, pc.parcel, 'section' FROM island.zone z JOIN pc ON z.zone_key = 'sbh:section:' || pc.section
  UNION ALL
  SELECT x.zone_id, x.parcel, x.method FROM (
    SELECT DISTINCT ON (pc.parcel) q.id AS zone_id, pc.parcel,
           CASE WHEN q.lat IS NULL THEN 'quartier_only_in_section' ELSE 'quartier_nearest' END AS method
      FROM pc
      JOIN island.zone q ON q.kind = 'quartier' AND pc.section = ANY (q.sections)
     WHERE q.lat IS NOT NULL
        OR (SELECT count(*) FROM island.zone q2 WHERE q2.kind = 'quartier' AND pc.section = ANY (q2.sections)) = 1
     ORDER BY pc.parcel, (q.lat IS NULL), ((q.lon - pc.plon) * 0.9516) ^ 2 + (q.lat - pc.plat) ^ 2, q.zone_key
  ) x;

  INSERT INTO island.zone_parcel AS zp (zone_id, parcel, method)
  SELECT zone_id, parcel, method FROM want
  ON CONFLICT (zone_id, parcel) DO UPDATE SET method = EXCLUDED.method, computed_at = now()
  WHERE zp.method IS DISTINCT FROM EXCLUDED.method;
  GET DIAGNOSTICS n_up = ROW_COUNT;

  DELETE FROM island.zone_parcel zp
   WHERE NOT EXISTS (SELECT 1 FROM want w WHERE w.zone_id = zp.zone_id AND w.parcel = zp.parcel);
  GET DIAGNOSTICS n_del = ROW_COUNT;

  RETURN jsonb_build_object('zones_kept', n_zone, 'zone_parcels_written', n_up, 'zone_parcels_removed', n_del,
    'zones', (SELECT count(*) FROM island.zone),
    'quartiers_with_parcels', (SELECT count(DISTINCT zp.zone_id) FROM island.zone_parcel zp
                                 JOIN island.zone z ON z.id = zp.zone_id WHERE z.kind = 'quartier'),
    'parcels_in_a_quartier', (SELECT count(DISTINCT zp.parcel) FROM island.zone_parcel zp
                                JOIN island.zone z ON z.id = zp.zone_id WHERE z.kind = 'quartier'),
    'parcels', (SELECT count(*) FROM pc));
END
$$;
COMMENT ON FUNCTION public.island_fold_zone_parcels() IS 'Fold writer for island.zone_parcel (and the island and section zones). Idempotent; called by island_land_zones and after parcels re-land. service_role only.';

CREATE FUNCTION public.island_land_zones(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  n_ins int;
  n_all int;
  n_parent int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_zones: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_zones', true);
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p) e WHERE e->>'kind' IS DISTINCT FROM 'quartier') THEN
    RAISE EXCEPTION 'island_land_zones: lands quartiers only (the island and sections are kept by the fold)' USING ERRCODE = '22023';
  END IF;
  WITH up AS (
    INSERT INTO island.zone AS z (zone_key, kind, name, aliases, sections, lat, lon, centroid_source, document_id)
    SELECT r.zone_key, r.kind, r.name, coalesce(r.aliases, '{}'), coalesce(r.sections, '{}'), r.lat, r.lon,
           nullif(r.centroid_source, ''), r.document_id
      FROM jsonb_to_recordset(p) AS r(zone_key text, kind text, name text, aliases text[], sections text[], lat numeric,
                                      lon numeric, centroid_source text, document_id uuid)
    ON CONFLICT (zone_key) DO UPDATE SET name = EXCLUDED.name, aliases = EXCLUDED.aliases, sections = EXCLUDED.sections,
      lat = EXCLUDED.lat, lon = EXCLUDED.lon, centroid_source = EXCLUDED.centroid_source,
      document_id = EXCLUDED.document_id, updated_at = now()
    WHERE (z.name, z.aliases, z.sections, z.lat, z.lon, z.centroid_source, z.document_id)
      IS DISTINCT FROM (EXCLUDED.name, EXCLUDED.aliases, EXCLUDED.sections, EXCLUDED.lat, EXCLUDED.lon,
                        EXCLUDED.centroid_source, EXCLUDED.document_id)
    RETURNING (z.xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) INTO n_ins, n_all FROM up;

  -- Parents (a quartier inside another), by key, after every row exists.
  UPDATE island.zone z SET parent_zone_id = pz.id, updated_at = now()
    FROM jsonb_to_recordset(p) AS r(zone_key text, parent_key text)
    JOIN island.zone pz ON pz.zone_key = r.parent_key
   WHERE z.zone_key = r.zone_key AND r.parent_key IS NOT NULL AND z.parent_zone_id IS DISTINCT FROM pz.id;
  GET DIAGNOSTICS n_parent = ROW_COUNT;

  RETURN jsonb_build_object('zones_inserted', n_ins, 'zones_updated', n_all - n_ins, 'parents_set', n_parent,
                            'fold', public.island_fold_zone_parcels());
END
$$;
COMMENT ON FUNCTION public.island_land_zones(jsonb) IS 'Sanctioned writer for island.zone (quartiers). p = [{zone_key, kind=quartier, name, parent_key, aliases[], sections[], lat, lon, centroid_source, document_id}]. Upserts on zone_key, sets parents by key, then runs island_fold_zone_parcels. service_role only.';

CREATE FUNCTION public.island_land_pulse_zones(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  r jsonb;
  v_pulse uuid;
  v_zones uuid[];
  v_missing text[];
  n_pulse int := 0;
  n_unresolved int := 0;
  n_ins int := 0;
  n_del int := 0;
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_pulse_zones: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_pulse_zones', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    SELECT id INTO v_pulse FROM public.concierge_pulse WHERE event_key = r->>'event_key';
    IF v_pulse IS NULL THEN
      n_unresolved := n_unresolved + 1;
      CONTINUE;
    END IF;
    SELECT array_agg(k) FILTER (WHERE z.id IS NULL), array_agg(z.id) FILTER (WHERE z.id IS NOT NULL)
      INTO v_missing, v_zones
      FROM jsonb_array_elements_text(coalesce(r->'zone_keys', '[]')) k
      LEFT JOIN island.zone z ON z.zone_key = k;
    IF v_missing IS NOT NULL THEN
      RAISE EXCEPTION 'island_land_pulse_zones: unknown zone_key % (event %)', v_missing, r->>'event_key' USING ERRCODE = '23503';
    END IF;
    INSERT INTO island.pulse_zone (pulse_id, zone_id, asserted_by)
    SELECT v_pulse, unnest(coalesce(v_zones, '{}')), coalesce(nullif(r->>'asserted_by', ''), 'unknown')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n = ROW_COUNT;
    n_ins := n_ins + n;
    -- The set is the notice's parse: a re-parse that no longer names a zone drops that edge.
    DELETE FROM island.pulse_zone WHERE pulse_id = v_pulse AND zone_id <> ALL (coalesce(v_zones, '{}'));
    GET DIAGNOSTICS n = ROW_COUNT;
    n_del := n_del + n;
    n_pulse := n_pulse + 1;
  END LOOP;
  RETURN jsonb_build_object('pulses', n_pulse, 'pulses_not_found', n_unresolved, 'edges_written', n_ins,
                            'edges_removed', n_del);
END
$$;
COMMENT ON FUNCTION public.island_land_pulse_zones(jsonb) IS 'Sanctioned writer for island.pulse_zone. p = [{event_key, zone_keys[], asserted_by}]: the zone set of each concierge_pulse row (by event_key) becomes exactly zone_keys. A pulse not yet landed is counted, not an error; an unknown zone_key is. service_role only.';

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_fold_zone_parcels()', 'island_land_zones(jsonb)', 'island_land_pulse_zones(jsonb)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END
$$;

-- Anon read. Owner-rights like the other island app views (anon has no grant on island.*); not updatable.
CREATE VIEW public.v_island_zone AS
WITH live AS (
  SELECT pz.zone_id, max(p.ends_at) AS until, array_agg(DISTINCT p.id) AS pulse_ids
    FROM island.pulse_zone pz
    JOIN public.concierge_pulse p ON p.id = pz.pulse_id
   WHERE 'utility_outage' = ANY (p.fits) AND p.starts_at <= now() AND p.ends_at > now()
   GROUP BY pz.zone_id
),
isl AS (SELECT l.* FROM live l JOIN island.zone z ON z.id = l.zone_id AND z.zone_key = 'sbh:island'),
via_quartier AS (   -- a section is touched by a live outage on a quartier that lists it
  SELECT s.id AS zone_id, max(l.until) AS until
    FROM island.zone s
    JOIN island.zone q ON q.kind = 'quartier' AND split_part(s.zone_key, ':', 3) = ANY (q.sections)
    JOIN live l ON l.zone_id = q.id
   WHERE s.kind = 'section'
   GROUP BY s.id
),
pc AS (SELECT zone_id, count(*)::int AS n FROM island.zone_parcel GROUP BY zone_id)
SELECT z.zone_key,
       z.kind,
       z.name,
       pz.zone_key AS parent_key,
       round(z.lat, 4)::float8 AS lat,
       round(z.lon, 4)::float8 AS lon,
       z.centroid_source,
       coalesce(pc.n, 0) AS parcel_count,
       (l.zone_id IS NOT NULL OR vq.zone_id IS NOT NULL OR isl.zone_id IS NOT NULL) AS outage_live,
       CASE WHEN l.zone_id IS NOT NULL THEN 'zone'
            WHEN vq.zone_id IS NOT NULL THEN 'quartier_in_section'
            WHEN isl.zone_id IS NOT NULL THEN 'island' END AS outage_scope,
       greatest(l.until, vq.until, isl.until) AS outage_until,
       (SELECT max(p.created_at) FROM public.concierge_pulse p WHERE 'utility_outage' = ANY (p.fits)) AS outages_as_of
  FROM island.zone z
  LEFT JOIN island.zone pz ON pz.id = z.parent_zone_id
  LEFT JOIN pc ON pc.zone_id = z.id
  LEFT JOIN live l ON l.zone_id = z.id
  LEFT JOIN via_quartier vq ON vq.zone_id = z.id
  LEFT JOIN isl ON true;

COMMENT ON VIEW public.v_island_zone IS
  'Island zones (island, quartiers, cadastral sections) with centroid, parcel count and whether a utility outage '
  '(concierge_pulse fits utility_outage, linked by island.pulse_zone) is live now: on the zone, on a quartier of the '
  'section, or island-wide. outages_as_of = newest outage notice landed.';

REVOKE ALL ON public.v_island_zone FROM anon, authenticated;
GRANT SELECT ON public.v_island_zone TO anon, authenticated;
