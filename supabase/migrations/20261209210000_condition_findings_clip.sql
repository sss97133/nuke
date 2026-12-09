-- condition findings from the on-device CLIP pass (20261209210000).
--
-- WHY. Layer 2 of pricing: a deep look at condition from photos, linked by keys (vehicle, photo) and rolled up
-- into vehicle_condition_index -> c_eff in the v2 estimate. Owner approval 2026-12-02 (answer to the approval card,
-- relayed in his chat): the condition_findings table and a free on-device CLIP pass ($0, no paid API) under the
-- 2026-11-10 photo rule. Entry in scripts/guardrails/photo-stores.allow.json.
--
-- WHAT.
-- 1. public.condition_findings: one row per photo read, append-only (UPDATE/DELETE refused except the FK cascade
--    that follows a vehicle or photo deletion). Provenance: run_id, rubric_version, model, prompt set hash, image
--    sha256 and fetch time in provenance; citation: vehicle_id, image_id, image_url. Scores are zero-shot
--    probabilities of the "bad" prompt over the "good" prompt per condition key (0..1, higher = worse).
-- 2. vehicle_condition_index gains clip_badness / clip_n_photos.
-- 3. pricing_condition_clip_rollup(run, base_run, clip_run): copies the base condition run, adds the CLIP mean
--    badness per vehicle (cited by its top photos) and sets c_eff = -(badness - mean) / sd (higher = better) where
--    CLIP read the car; mean/sd are stored on the run. pricing_v2_calibrate then learns beta_cond from sold lots.
-- 4. pricing_v2_clone_run(src, dst): a new fit run with the same comps coefficients and backtest base predictions,
--    so a condition change is calibrated and compared without touching the promoted run.
-- No data is written by this file.
-- REVERT: supabase/rollbacks/20261209210000_condition_findings_clip_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.condition_findings (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  run_id text NOT NULL,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  image_id uuid REFERENCES public.vehicle_images(id) ON DELETE SET NULL,
  image_url text NOT NULL,
  finding_key text NOT NULL,          -- the worst-scoring condition key on this photo
  score real NOT NULL CHECK (score BETWEEN 0 AND 1),
  scores jsonb NOT NULL,              -- {condition_key: p_bad}
  rubric_version text NOT NULL,
  model text NOT NULL,
  provenance jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (run_id, image_url)
);
CREATE INDEX IF NOT EXISTS condition_findings_vehicle_idx ON public.condition_findings (vehicle_id, run_id);
CREATE INDEX IF NOT EXISTS condition_findings_image_idx ON public.condition_findings (image_id) WHERE image_id IS NOT NULL;
COMMENT ON TABLE public.condition_findings IS
  'Append-only photo condition readings (on-device CLIP, $0). Owner-approved 2026-12-02. One row per photo per run; rolled up by pricing_condition_clip_rollup.';

CREATE OR REPLACE FUNCTION public.condition_findings_append_only()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
BEGIN
  IF pg_trigger_depth() > 1 THEN  -- FK cascade / set null after a vehicle or photo is deleted
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  RAISE EXCEPTION 'condition_findings is append-only (%); write a new run instead', TG_OP;
END $fn$;
REVOKE ALL ON FUNCTION public.condition_findings_append_only() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS condition_findings_append_only ON public.condition_findings;
CREATE TRIGGER condition_findings_append_only BEFORE UPDATE OR DELETE ON public.condition_findings
  FOR EACH ROW EXECUTE FUNCTION public.condition_findings_append_only();

ALTER TABLE public.condition_findings ENABLE ROW LEVEL SECURITY;
-- photo-keyed rows: service role only (no client policy; readers go through the vehicle-level rollup)
REVOKE ALL ON public.condition_findings FROM PUBLIC, anon, authenticated;

ALTER TABLE public.vehicle_condition_index ADD COLUMN IF NOT EXISTS clip_badness double precision;
ALTER TABLE public.vehicle_condition_index ADD COLUMN IF NOT EXISTS clip_n_photos int;

CREATE OR REPLACE FUNCTION public.pricing_condition_clip_rollup(p_run text, p_base_run text, p_clip_run text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '600s' SET work_mem = '256MB' AS $fn$
DECLARE v_mean double precision; v_sd double precision; v_n int; v_veh int;
BEGIN
  CREATE TEMP TABLE _clip ON COMMIT DROP AS
  SELECT f.vehicle_id, avg(b.bad) AS badness, count(*)::int AS n,
         (jsonb_agg(jsonb_build_object('table', 'condition_findings', 'id', f.id, 'image_id', f.image_id, 'url', f.image_url,
                                       'key', f.finding_key, 'badness', round(b.bad::numeric, 3)) ORDER BY b.bad DESC))
           -> 0 AS top_cite,
         (array_agg(f.id ORDER BY b.bad DESC))[1:3] AS top_ids
  FROM public.condition_findings f
  CROSS JOIN LATERAL (SELECT avg(value::double precision) AS bad FROM jsonb_each_text(f.scores)) b
  WHERE f.run_id = p_clip_run
  GROUP BY f.vehicle_id;
  SELECT avg(badness), stddev_samp(badness), count(*) INTO v_mean, v_sd, v_veh FROM _clip;
  IF coalesce(v_veh, 0) < 30 OR coalesce(v_sd, 0) = 0 THEN RAISE EXCEPTION 'clip run % has too few vehicles (%)', p_clip_run, v_veh; END IF;

  INSERT INTO public.pricing_runs (run_id, kind, params) VALUES (p_run, 'condition',
    jsonb_build_object('base_run', p_base_run, 'clip_run', p_clip_run, 'clip_mean', v_mean, 'clip_sd', v_sd, 'clip_vehicles', v_veh))
  ON CONFLICT (run_id) DO UPDATE SET params = excluded.params;

  INSERT INTO public.vehicle_condition_index (vehicle_id, run_id, running_state, photo_badness, photo_zone_coverage,
         text_condition, c_eff, n_sources, citations, clip_badness, clip_n_photos)
  SELECT coalesce(b.vehicle_id, c.vehicle_id), p_run, b.running_state, b.photo_badness, b.photo_zone_coverage, b.text_condition,
         CASE WHEN c.vehicle_id IS NOT NULL THEN -(c.badness - v_mean) / v_sd END,
         coalesce(b.n_sources, 0) + (c.vehicle_id IS NOT NULL)::int,
         coalesce(b.citations, '[]'::jsonb) || coalesce(jsonb_build_array(c.top_cite || jsonb_build_object('n_photos', c.n, 'top_ids', to_jsonb(c.top_ids))), '[]'::jsonb),
         c.badness, c.n
  FROM (SELECT * FROM public.vehicle_condition_index WHERE run_id = p_base_run) b
  FULL JOIN _clip c ON c.vehicle_id = b.vehicle_id
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET running_state = excluded.running_state, photo_badness = excluded.photo_badness,
    photo_zone_coverage = excluded.photo_zone_coverage, text_condition = excluded.text_condition, c_eff = excluded.c_eff,
    n_sources = excluded.n_sources, citations = excluded.citations, clip_badness = excluded.clip_badness,
    clip_n_photos = excluded.clip_n_photos, as_of = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('rows', v_n, 'clip_vehicles', v_veh, 'clip_mean', round(v_mean::numeric, 4), 'clip_sd', round(v_sd::numeric, 4));
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v2_clone_run(p_src text, p_dst text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_c int; v_b int;
BEGIN
  INSERT INTO public.pricing_runs (run_id, kind, params)
  SELECT p_dst, kind, coalesce(params, '{}'::jsonb) || jsonb_build_object('cloned_from', p_src) FROM public.pricing_runs WHERE run_id = p_src
  ON CONFLICT (run_id) DO NOTHING;
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_dst, scope, scope_key, term, beta, beta_raw, n, k_shrink FROM public.pricing_v2_coefficients
  WHERE run_id = p_src AND scope NOT IN ('running', 'condition')
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_c = ROW_COUNT;
  INSERT INTO public.pricing_v2_backtest (run_id, auction_event_id, vehicle_id, split, platform, event_at, level, n_comps, actual_lp, pred_lp_base)
  SELECT p_dst, auction_event_id, vehicle_id, split, platform, event_at, level, n_comps, actual_lp, pred_lp_base
  FROM public.pricing_v2_backtest WHERE run_id = p_src
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_b = ROW_COUNT;
  INSERT INTO public.pricing_channel_adjustments (run_id, channel, band, gap_log, ratio, n_cells, n_asks, n_hammers, method)
  SELECT p_dst, channel, band, gap_log, ratio, n_cells, n_asks, n_hammers, method FROM public.pricing_channel_adjustments WHERE run_id = p_src
  ON CONFLICT DO NOTHING;
  RETURN jsonb_build_object('coefficients', v_c, 'backtest', v_b);
END $fn$;

REVOKE ALL ON FUNCTION public.pricing_condition_clip_rollup(text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.pricing_v2_clone_run(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_condition_clip_rollup(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.pricing_v2_clone_run(text, text) TO service_role;

commit;
