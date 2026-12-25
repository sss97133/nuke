-- Two checks that compared the wrong things.
-- 1. A yacht's model was held on the length of its picture, which counts a bowsprit and a lowered stern platform: 64.6 m
--    against a published 58.6 m hull. A model may now carry hull_length_m, and that is what is checked.
-- 2. A poll that returned only fixes we already had was stored as ok. On 2026-12-24 the newest fix stayed at 21:28 UTC
--    for the next nine hourly reads, all ok. It is now a repeat. v_island_vessel_day reads ok rows only and loses no
--    day, because the first read of every fix is still ok. Rows already stored are left as they are.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE island.vessel_model
  ADD COLUMN hull_length_m numeric(5,2),
  ADD CONSTRAINT vessel_model_hull_length CHECK (hull_length_m BETWEEN 0.8 * plan_length_m AND plan_length_m);
COMMENT ON COLUMN island.vessel_model.hull_length_m IS 'Hull length of the model in metres, without bowsprit or lowered platforms. Null when plan_length_m is the hull.';

ALTER TABLE island.vessel_read DROP CONSTRAINT vessel_read_status_check;
ALTER TABLE island.vessel_read ADD CONSTRAINT vessel_read_status_check CHECK (status IN ('ok', 'repeat', 'capped', 'error'));
COMMENT ON TABLE island.vessel_read IS 'One poll of one box of sea. ok = complete, repeat = answered with nothing newer than an earlier ok read, capped = the feed''s row limit was hit so vessels are missing, error = nothing was read.';
COMMENT ON COLUMN island.vessel_read.status IS 'ok | repeat | capped | error.';

CREATE OR REPLACE FUNCTION public.island_land_vessel_reads(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; n_repeat int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_reads: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_reads', true);
  WITH x AS (
    SELECT * FROM jsonb_to_recordset(p) AS x(box text, fetched_at timestamptz, bbox numeric[], status text, vessels int,
                                             newest_seen timestamptz, error text, document_id uuid)
  ), w AS (
    INSERT INTO island.vessel_read (box, fetched_at, bbox, status, vessels, newest_seen, error, document_id)
    SELECT x.box, x.fetched_at, x.bbox,
           CASE WHEN x.status = 'ok' AND (
                  EXISTS (SELECT 1 FROM island.vessel_read r
                          WHERE r.box = x.box AND r.status = 'ok' AND r.fetched_at < x.fetched_at AND r.newest_seen >= x.newest_seen)
                  OR EXISTS (SELECT 1 FROM x y
                             WHERE y.box = x.box AND y.status = 'ok' AND y.fetched_at < x.fetched_at AND y.newest_seen >= x.newest_seen))
                THEN 'repeat' ELSE x.status END,
           x.vessels, x.newest_seen, x.error, x.document_id
    FROM x
    ON CONFLICT ON CONSTRAINT vessel_read_key DO NOTHING
    RETURNING status)
  SELECT count(*), count(*) FILTER (WHERE status = 'repeat') INTO n, n_repeat FROM w;
  RETURN jsonb_build_object('reads_inserted', n, 'reads_repeat', n_repeat, 'reads_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_reads(jsonb) IS 'Sanctioned writer for island.vessel_read. p = [{box, fetched_at, bbox, status, vessels, newest_seen, error, document_id}]. Insert only; an ok read with nothing newer lands as repeat. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_vessel_reads(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_vessel_reads(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.island_land_vessel_models(p jsonb)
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
    INSERT INTO island.vessel_model AS c (vessel_id, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m, hull_length_m,
                                          grade, photos_used, status, status_reason, document_id)
    SELECT v.id, x.model_url, x.model_bytes, x.pin_url, x.plan_url, x.plan_length_m, x.plan_beam_m, x.hull_length_m, x.grade, x.photos_used,
           CASE WHEN i.ok THEN 'attached' ELSE 'held' END,
           CASE WHEN NOT i.ok THEN format('model is %s m long, the vessel is %s m', coalesce(x.hull_length_m, x.plan_length_m), coalesce(h.length_m::text, '?')) END,
           x.document_id
    FROM jsonb_to_recordset(p) AS x(vessel_key text, model_url text, model_bytes integer, pin_url text, plan_url text,
                                    plan_length_m numeric, plan_beam_m numeric, hull_length_m numeric, grade text, photos_used smallint, document_id uuid)
    JOIN island.vessel v ON v.vessel_key = x.vessel_key
    CROSS JOIN LATERAL (SELECT coalesce((SELECT q.source_length_m FROM island.vessel_profile q
                                         WHERE q.vessel_id = v.id AND q.status = 'attached' AND q.source_length_m IS NOT NULL
                                         ORDER BY q.read_date DESC, q.landed_at DESC LIMIT 1), v.length_m) AS length_m) h
    CROSS JOIN LATERAL (SELECT coalesce(abs(coalesce(x.hull_length_m, x.plan_length_m) - h.length_m) <= greatest(3.0, 0.05 * h.length_m), false) AS ok) i
    ON CONFLICT (vessel_id) DO UPDATE SET
      model_url = EXCLUDED.model_url, model_bytes = EXCLUDED.model_bytes, pin_url = EXCLUDED.pin_url, plan_url = EXCLUDED.plan_url,
      plan_length_m = EXCLUDED.plan_length_m, plan_beam_m = EXCLUDED.plan_beam_m, hull_length_m = EXCLUDED.hull_length_m, grade = EXCLUDED.grade,
      photos_used = EXCLUDED.photos_used, status = EXCLUDED.status, status_reason = EXCLUDED.status_reason, document_id = EXCLUDED.document_id
    WHERE (c.model_url, c.model_bytes, c.pin_url, c.plan_url, c.plan_length_m, c.plan_beam_m, c.hull_length_m, c.grade, c.photos_used, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.model_url, EXCLUDED.model_bytes, EXCLUDED.pin_url, EXCLUDED.plan_url, EXCLUDED.plan_length_m,
                        EXCLUDED.plan_beam_m, EXCLUDED.hull_length_m, EXCLUDED.grade, EXCLUDED.photos_used, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('models_written', n, 'models_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_models(jsonb) IS 'Sanctioned writer for island.vessel_model. p = [{vessel_key, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m, hull_length_m, grade, photos_used, document_id}]. One current model per vessel; held when its hull length (plan_length_m when none is given) does not fit the published length, or the broadcast one when none is published. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_vessel_models(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_vessel_models(jsonb) TO service_role;

COMMIT;
