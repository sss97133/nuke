-- island: a 3D model of each yacht, and the way she was pointing when last heard.
--
-- Grain and keys
--   island.vessel_model              one row per vessel: her current model. A better one replaces it in place; file names
--                                    hold the content hash, so an address never changes what it serves.
--   island.vessel_position.heading   degrees from true north, as broadcast. Null = not broadcast. Older fixes stay null:
--                                    fixes are insert only, and a yacht at anchor has swung since.
-- The models are our own work, made by measuring published photos. A model is held when its length does not fit the length
-- the vessel broadcasts. public.v_island_vessel shows only attached models graded good or fair that were measured on
-- at least two photos.
-- Changes: vessel_position gains heading and its writer is replaced whole to carry it; public.v_island_vessel gains
-- columns at the end. Touches island.* and that view only.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

ALTER TABLE island.vessel_position ADD COLUMN heading numeric(4,1) CHECK (heading >= 0 AND heading < 360);
COMMENT ON COLUMN island.vessel_position.heading IS 'Degrees from true north the bow pointed, as broadcast. Null = not broadcast, or landed before 2026-12-25.';

CREATE TABLE island.vessel_model (
  vessel_id      uuid PRIMARY KEY REFERENCES island.vessel(id),
  model_url      text NOT NULL CHECK (model_url ~ '^https://.*[.]usdz$'),
  model_bytes    integer NOT NULL CHECK (model_bytes > 0),
  pin_url        text NOT NULL CHECK (pin_url ~ '^https://'),
  plan_url       text NOT NULL CHECK (plan_url ~ '^https://'),
  plan_length_m  numeric(5,2) NOT NULL CHECK (plan_length_m > 0),
  plan_beam_m    numeric(5,2) NOT NULL CHECK (plan_beam_m > 0),
  grade          text NOT NULL CHECK (grade IN ('good', 'fair', 'poor')),
  photos_used    smallint NOT NULL CHECK (photos_used >= 0),
  status         text NOT NULL CHECK (status IN ('attached', 'held')),
  status_reason  text,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_model_reason CHECK (status = 'attached' OR status_reason IS NOT NULL)
);
COMMENT ON TABLE island.vessel_model IS 'The current 3D model of a yacht, made by us from measured photos, and two pictures rendered from it.';
COMMENT ON COLUMN island.vessel_model.vessel_id IS 'Hull.';
COMMENT ON COLUMN island.vessel_model.model_url IS 'USDZ file, metres, true size.';
COMMENT ON COLUMN island.vessel_model.model_bytes IS 'Size of the USDZ file.';
COMMENT ON COLUMN island.vessel_model.pin_url IS 'Three-quarter view rendered from the model, transparent, for the map pin.';
COMMENT ON COLUMN island.vessel_model.plan_url IS 'View from straight above rendered from the model, transparent, cropped to its extents, bow at the top.';
COMMENT ON COLUMN island.vessel_model.plan_length_m IS 'Metres the plan picture covers from bottom to top. Includes swim platforms and bowsprits, so it is not the published length.';
COMMENT ON COLUMN island.vessel_model.plan_beam_m IS 'Metres the plan picture covers from side to side. Includes opened balconies.';
COMMENT ON COLUMN island.vessel_model.grade IS 'How well the model matches the photos, judged against them: good | fair | poor.';
COMMENT ON COLUMN island.vessel_model.photos_used IS 'Photos the model was measured on.';
COMMENT ON COLUMN island.vessel_model.status IS 'attached | held (length does not fit the hull).';
COMMENT ON COLUMN island.vessel_model.status_reason IS 'Why it is held.';
COMMENT ON COLUMN island.vessel_model.document_id IS 'Witness: the manifest of finished models.';
COMMENT ON COLUMN island.vessel_model.landed_at IS 'When the row was first written.';
ALTER TABLE island.vessel_model ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.vessel_model FROM PUBLIC, anon, authenticated;
GRANT SELECT ON island.vessel_model TO service_role;

-- ---------------------------------------------------------------------------------------------------------- writers
CREATE OR REPLACE FUNCTION public.island_land_vessel_positions(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; n_heading int; v_bad int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_positions: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_positions', true);
  SELECT x.mmsi INTO v_bad FROM jsonb_to_recordset(p) AS x(mmsi int)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel_mmsi m WHERE m.mmsi = x.mmsi) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_positions: unknown mmsi %', v_bad USING ERRCODE = '23503';
  END IF;
  INSERT INTO island.vessel_source (code, credit)
  SELECT DISTINCT ON (x.source) x.source, x.credit
  FROM jsonb_to_recordset(p) AS x(source text, credit text)
  WHERE x.source IS NOT NULL AND x.credit IS NOT NULL
  ORDER BY x.source, x.credit
  ON CONFLICT (code) DO NOTHING;
  INSERT INTO island.vessel_position (vessel_id, seen, mmsi, lat, lon, speed_kn, nav_status, destination, source, method, document_id, heading)
  SELECT m.vessel_id, x.seen, x.mmsi, x.lat, x.lon, x.speed_kn, x.nav_status, nullif(btrim(x.destination), ''), x.source,
         x.method, x.document_id, x.heading
  FROM jsonb_to_recordset(p) AS x(mmsi int, seen timestamptz, lat numeric, lon numeric, speed_kn numeric,
                                  nav_status smallint, destination text, source text, method text, document_id uuid, heading numeric)
  CROSS JOIN LATERAL (SELECT e.vessel_id FROM island.vessel_mmsi e WHERE e.mmsi = x.mmsi
                      ORDER BY e.last_heard DESC LIMIT 1) m
  ON CONFLICT (vessel_id, seen) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  -- fixes landed before the heading was kept: a repeat read of the same fix fills it, and never changes one that is there
  UPDATE island.vessel_position c SET heading = x.heading
  FROM jsonb_to_recordset(p) AS x(mmsi int, seen timestamptz, heading numeric), island.vessel_mmsi m
  WHERE x.heading IS NOT NULL AND m.mmsi = x.mmsi AND c.vessel_id = m.vessel_id AND c.mmsi = x.mmsi AND c.seen = x.seen AND c.heading IS NULL;
  GET DIAGNOSTICS n_heading = ROW_COUNT;
  RETURN jsonb_build_object('positions_inserted', n, 'headings_filled', n_heading, 'positions_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_positions(jsonb) IS 'Sanctioned writer for island.vessel_position (and island.vessel_source credits). p = [{mmsi, seen, lat, lon, speed_kn, nav_status, destination, source, credit, method, document_id, heading}]. Insert only on (vessel, seen), except that a fix without a heading takes it from a repeat read. service_role only.';

CREATE FUNCTION public.island_land_vessel_models(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad text; n int; n_held int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_models: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_models', true);
  SELECT coalesce(x.vessel_key, '(none)') INTO v_bad FROM jsonb_to_recordset(p) AS x(vessel_key text)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel v WHERE v.vessel_key = x.vessel_key) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_models: unknown vessel %', v_bad USING ERRCODE = '23503';
  END IF;
  WITH w AS (
    INSERT INTO island.vessel_model AS c (vessel_id, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m,
                                          grade, photos_used, status, status_reason, document_id)
    SELECT v.id, x.model_url, x.model_bytes, x.pin_url, x.plan_url, x.plan_length_m, x.plan_beam_m, x.grade, x.photos_used,
           CASE WHEN i.ok THEN 'attached' ELSE 'held' END,
           CASE WHEN NOT i.ok THEN format('model is %s m long, the vessel broadcasts %s m', x.plan_length_m, coalesce(v.length_m::text, '?')) END,
           x.document_id
    FROM jsonb_to_recordset(p) AS x(vessel_key text, model_url text, model_bytes integer, pin_url text, plan_url text,
                                    plan_length_m numeric, plan_beam_m numeric, grade text, photos_used smallint, document_id uuid)
    JOIN island.vessel v ON v.vessel_key = x.vessel_key
    CROSS JOIN LATERAL (SELECT coalesce(abs(x.plan_length_m - v.length_m) <= greatest(3.0, 0.05 * v.length_m), false) AS ok) i
    ON CONFLICT (vessel_id) DO UPDATE SET
      model_url = EXCLUDED.model_url, model_bytes = EXCLUDED.model_bytes, pin_url = EXCLUDED.pin_url, plan_url = EXCLUDED.plan_url,
      plan_length_m = EXCLUDED.plan_length_m, plan_beam_m = EXCLUDED.plan_beam_m, grade = EXCLUDED.grade,
      photos_used = EXCLUDED.photos_used, status = EXCLUDED.status, status_reason = EXCLUDED.status_reason, document_id = EXCLUDED.document_id
    WHERE (c.model_url, c.model_bytes, c.pin_url, c.plan_url, c.plan_length_m, c.plan_beam_m, c.grade, c.photos_used, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.model_url, EXCLUDED.model_bytes, EXCLUDED.pin_url, EXCLUDED.plan_url, EXCLUDED.plan_length_m,
                        EXCLUDED.plan_beam_m, EXCLUDED.grade, EXCLUDED.photos_used, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('models_written', n, 'models_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_models(jsonb) IS 'Sanctioned writer for island.vessel_model. p = [{vessel_key, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m, grade, photos_used, document_id}]. One current model per vessel; held when its length does not fit the hull. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_vessel_models(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_vessel_models(jsonb) TO service_role;

-- ------------------------------------------------------------------------------------------------------------- view
CREATE OR REPLACE VIEW public.v_island_vessel WITH (security_invoker = true) AS
WITH f AS (
  SELECT p.vessel_id, p.seen, p.near_island,
         (p.near_island IS DISTINCT FROM lag(p.near_island) OVER w
          OR p.seen - lag(p.seen) OVER w > interval '72 hours')::int AS starts
  FROM island.vessel_position p
  WINDOW w AS (PARTITION BY p.vessel_id ORDER BY p.seen)
), g AS (
  SELECT f.*, sum(f.starts) OVER (PARTITION BY f.vessel_id ORDER BY f.seen) AS run FROM f
), r AS (
  SELECT g.vessel_id, g.run, min(g.seen) AS first_heard, max(g.seen) AS last_heard,
         g.run = max(max(g.run)) OVER (PARTITION BY g.vessel_id) AS is_last, g.near_island
  FROM g GROUP BY g.vessel_id, g.run, g.near_island
), s AS (
  SELECT DISTINCT ON (r.vessel_id) r.vessel_id, r.first_heard, r.last_heard, r.is_last
  FROM r WHERE r.near_island ORDER BY r.vessel_id, r.run DESC
)
SELECT v.id AS vessel_id, v.name, coalesce(pr.rig, CASE v.ais_type WHEN 36 THEN 'sail' ELSE 'motor' END) AS rig,
       v.length_m, v.beam_m, v.flag, p.lat, p.lon, s.first_heard, s.last_heard,
       CASE WHEN NOT s.is_last THEN 'left'
            WHEN s.last_heard > now() - interval '48 hours' THEN 'heard_here'
            ELSE 'not_heard_lately' END AS presence,
       o.value AS reported_owner, o.wording AS owner_wording, o.source_name AS owner_source,
       o.source_url AS owner_source_url, o.source_date AS owner_source_date,
       t.value AS support_vessel_to, src.credit AS position_credit,
       pr.builder,
       pr.built,
       pr.refit,
       pr.former_names,
       pr.exterior_designer,
       pr.interior_designer,
       pr.source_length_m AS profile_length_m,
       pr.gross_tons,
       pr.guests,
       pr.cabins,
       pr.crew,
       pr.top_speed_kn,
       pr.range_nm,
       pr.charter_status,
       pr.rate_low,
       pr.rate_high,
       pr.rate_currency,
       pr.rate_season,
       pr.toys,
       pr.tenders,
       pr.photos,
       pr.photo_credit,
       pr.source_name AS profile_source,
       pr.source_url AS profile_source_url,
       pr.read_date AS profile_read_date,
       ch.value AS charter_company,
       ch.source_url AS charter_source_url,
       st.stories,
       pv.last_heard AS previous_visit,
       pr.pin_url,
       yr.marks AS year_marks,
       yr.ends AS year_ends,
       se.seasons_at_least,
       se.seasons,
       se.sources AS season_sources,
       p.heading,
       md.model_url,
       md.model_bytes,
       md.pin_url AS model_pin_url,
       md.plan_url AS model_plan_url,
       md.plan_length_m AS model_plan_length_m,
       md.plan_beam_m AS model_plan_beam_m
FROM s
JOIN island.vessel v ON v.id = s.vessel_id
JOIN island.vessel_position p ON p.vessel_id = s.vessel_id AND p.seen = s.last_heard
LEFT JOIN island.vessel_source src ON src.code = p.source
LEFT JOIN LATERAL (
  SELECT c.* FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'reported_owner' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) o ON true
LEFT JOIN LATERAL (
  SELECT c.value FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'support_vessel_to' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) t ON true
LEFT JOIN LATERAL (
  SELECT q.* FROM island.vessel_profile q WHERE q.vessel_id = v.id AND q.status = 'attached'
  ORDER BY q.read_date DESC, q.landed_at DESC LIMIT 1) pr ON true
LEFT JOIN LATERAL (
  SELECT c.value, c.source_url FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'charter_company' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) ch ON true
LEFT JOIN LATERAL (
  SELECT jsonb_agg(jsonb_build_object('text', c.value, 'source', c.source_name, 'url', c.source_url) ORDER BY c.source_date DESC, c.id) AS stories
  FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'story' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')) st ON true
LEFT JOIN LATERAL (
  SELECT max(e.last_heard) AS last_heard FROM r e
  WHERE e.vessel_id = v.id AND e.near_island AND e.last_heard < s.first_heard
    AND EXISTS (SELECT 1 FROM r away WHERE away.vessel_id = v.id AND NOT away.near_island
                  AND away.first_heard > e.last_heard AND away.last_heard < s.first_heard)) pv ON true
LEFT JOIN island.vessel_model md ON md.vessel_id = v.id AND md.status = 'attached' AND md.grade IN ('good', 'fair')
  AND md.photos_used >= 2
LEFT JOIN island.v_vessel_season se ON se.vessel_id = v.id
CROSS JOIN LATERAL (
  SELECT t.today AS ends,
         string_agg(CASE d.state WHEN 'here' THEN 'h' WHEN 'elsewhere' THEN 'e' ELSE '.' END, '' ORDER BY n.n DESC) AS marks
  FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS today) t
  CROSS JOIN generate_series(0, 364) AS n(n)
  LEFT JOIN island.vessel_day d ON d.vessel_id = v.id AND d.day = t.today - n.n
  GROUP BY t.today) yr
WHERE v.ais_type IN (36, 37) AND v.length_m BETWEEN 24 AND 200
  AND p.mmsi NOT BETWEEN 980000000 AND 989999999
  AND s.last_heard > now() - interval '120 days';
-- replacing the view with (security_invoker = true) set the option again: it reads island.* as its owner, read-only
REVOKE ALL ON public.v_island_vessel FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel TO anon, authenticated, service_role;
ALTER VIEW public.v_island_vessel RESET (security_invoker);
COMMENT ON COLUMN public.v_island_vessel.heading IS 'Degrees from true north the bow pointed at last_heard; null when not broadcast.';
COMMENT ON COLUMN public.v_island_vessel.model_url IS 'USDZ model made from photos of the yacht, metres, true size. Say that it is a model made from photos.';
COMMENT ON COLUMN public.v_island_vessel.model_bytes IS 'Size of the model file.';
COMMENT ON COLUMN public.v_island_vessel.model_pin_url IS 'Three-quarter view of the model, for the map pin.';
COMMENT ON COLUMN public.v_island_vessel.model_plan_url IS 'The model from straight above, bow at the top, cropped to its extents.';
COMMENT ON COLUMN public.v_island_vessel.model_plan_length_m IS 'Metres the plan picture covers bow to stern.';
COMMENT ON COLUMN public.v_island_vessel.model_plan_beam_m IS 'Metres the plan picture covers side to side.';
COMMIT;

NOTIFY pgrst, 'reload schema';
