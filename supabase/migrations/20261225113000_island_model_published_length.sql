-- A yacht's 3D model is checked against her published length first, as island_land_vessel_seasons already does. The
-- broadcast length is typed in by the crew: one yacht sends 44 m where her builder and her model say 40.8 m, so a right
-- model was held. The broadcast length still decides when nothing is published.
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
    INSERT INTO island.vessel_model AS c (vessel_id, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m,
                                          grade, photos_used, status, status_reason, document_id)
    SELECT v.id, x.model_url, x.model_bytes, x.pin_url, x.plan_url, x.plan_length_m, x.plan_beam_m, x.grade, x.photos_used,
           CASE WHEN i.ok THEN 'attached' ELSE 'held' END,
           CASE WHEN NOT i.ok THEN format('model is %s m long, the vessel is %s m', x.plan_length_m, coalesce(h.length_m::text, '?')) END,
           x.document_id
    FROM jsonb_to_recordset(p) AS x(vessel_key text, model_url text, model_bytes integer, pin_url text, plan_url text,
                                    plan_length_m numeric, plan_beam_m numeric, grade text, photos_used smallint, document_id uuid)
    JOIN island.vessel v ON v.vessel_key = x.vessel_key
    CROSS JOIN LATERAL (SELECT coalesce((SELECT q.source_length_m FROM island.vessel_profile q
                                         WHERE q.vessel_id = v.id AND q.status = 'attached' AND q.source_length_m IS NOT NULL
                                         ORDER BY q.read_date DESC, q.landed_at DESC LIMIT 1), v.length_m) AS length_m) h
    CROSS JOIN LATERAL (SELECT coalesce(abs(x.plan_length_m - h.length_m) <= greatest(3.0, 0.05 * h.length_m), false) AS ok) i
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
COMMENT ON FUNCTION public.island_land_vessel_models(jsonb) IS 'Sanctioned writer for island.vessel_model. p = [{vessel_key, model_url, model_bytes, pin_url, plan_url, plan_length_m, plan_beam_m, grade, photos_used, document_id}]. One current model per vessel; held when its length does not fit the published length, or the broadcast one when none is published. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_vessel_models(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_vessel_models(jsonb) TO service_role;
