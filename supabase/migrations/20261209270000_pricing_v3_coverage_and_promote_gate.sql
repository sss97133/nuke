-- pricing v3: score every vehicle v2 scores, then promote automatically only when v3 beats v2 out of time AND
-- covers what v2 covers (20261209270000).
--
-- WHY. The full out-of-time backtest (pricing_runs v3-exp-20261209 result.calibrate, PROGRESS.md) is the bar.
-- Flipping pricing_config.active_v2_run to a run that only holds for-sale rows would drop estimates from every
-- other vehicle page, so promotion waits for coverage parity.
-- WHAT.
-- 1. pricing_v3_score_next(limit): active asks first (as before); when none are due, walks the v2 run's
--    vehicles by vehicle_id with a keyset cursor stored on the v3 run (params.score_cursor), wrapping around so
--    rows are refreshed. Cron pricing-v3-score moves to every 5 minutes, 800 vehicles.
-- 2. pricing_v3_promote_if_ready(run): promotes (active_v2_run = run, scoring kept) only if the stored report has
--    mdape_v3 < mdape_v2 on the same lots, stated-80% coverage realised within +-5 pts, and the run covers >= 98%
--    of the active run's vehicles. Writes a pricing_runs 'promote' row with the evidence. Cron
--    pricing-v3-promote (hourly) calls it and unschedules itself after promoting.
-- 3. Removes the temporary pricing-v3-backtest cron (calibrated: OOT n=12,000 MdAPE v3 .2417 vs v2 .2754,
--    within20 .428 vs .382, stated 80% realised .783).
-- RECOVER v2: UPDATE pricing_config SET value = 'v2-fit-20261201' WHERE key = 'active_v2_run'; (v1: active_estimate_model = 'v1')
-- REVERT: supabase/rollbacks/20261209270000_pricing_v3_coverage_and_promote_gate_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.pricing_v3_score_next(p_limit int DEFAULT 800)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_run text; v_src text; v_ids uuid[]; v_n int; v_cur uuid; v_last uuid;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v3_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT params->>'src_run', (params->>'score_cursor')::uuid INTO v_src, v_cur
  FROM public.pricing_runs WHERE run_id = v_run AND params ? 'disp_cut1';
  IF v_src IS NULL THEN RETURN 0; END IF;

  -- 1. active asks due (idx_vehicles_active_asks)
  SELECT array_agg(id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
    WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL AND v.asking_price IS NOT NULL AND v.asking_price > 0 AND v.year IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = v.id AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days')
      AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k WHERE k.vehicle_id = v.id AND k.run_id = v_run
                      AND k.skipped_at > now() - interval '7 days')
    ORDER BY v.listing_updated_at DESC NULLS LAST
    LIMIT p_limit) q;

  -- 2. otherwise every vehicle the v2 run scores, by vehicle_id keyset (wraps)
  IF v_ids IS NULL THEN
    SELECT array_agg(vehicle_id ORDER BY vehicle_id), max(vehicle_id) INTO v_ids, v_last FROM (
      SELECT e.vehicle_id FROM public.nuke_estimates_v2 e
      WHERE e.run_id = v_src AND e.vehicle_id > coalesce(v_cur, '00000000-0000-0000-0000-000000000000'::uuid)
      ORDER BY e.vehicle_id LIMIT p_limit) q;
    UPDATE public.pricing_runs SET params = params || jsonb_build_object('score_cursor', v_last) WHERE run_id = v_run;
    IF v_ids IS NULL THEN RETURN 0; END IF;   -- cursor wrapped to null; next call starts over
    SELECT array_agg(i) INTO v_ids FROM unnest(v_ids) i
    WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days');
    IF v_ids IS NULL THEN RETURN 0; END IF;
  END IF;

  v_n := public.pricing_v3_score_vehicles(v_run, v_ids);
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run)
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_promote_if_ready(p_run text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '120s' AS $fn$
DECLARE v_rep jsonb; v_active text; v_n_active bigint; v_n_run bigint; v_ok boolean; v_ev jsonb;
BEGIN
  SELECT result->'calibrate' INTO v_rep FROM public.pricing_runs WHERE run_id = p_run;
  SELECT value INTO v_active FROM public.pricing_config WHERE key = 'active_v2_run';
  IF v_active = p_run THEN RETURN jsonb_build_object('status', 'already_active'); END IF;
  IF v_rep IS NULL THEN RETURN jsonb_build_object('status', 'not_calibrated'); END IF;
  SELECT count(*) INTO v_n_active FROM public.nuke_estimates_v2 WHERE run_id = v_active;
  SELECT count(*) INTO v_n_run FROM public.nuke_estimates_v2 WHERE run_id = p_run;
  v_ok := (v_rep->>'mdape_v3')::numeric < (v_rep->>'mdape_v2')::numeric
          AND abs((v_rep->'coverage'->>'stated_80')::numeric - 0.80) <= 0.05
          AND v_n_run >= 0.98 * v_n_active;
  v_ev := jsonb_build_object('mdape_v3', v_rep->'mdape_v3', 'mdape_v2', v_rep->'mdape_v2', 'n_oot', v_rep->'n_oot',
            'coverage_80', v_rep->'coverage'->'stated_80', 'rows_run', v_n_run, 'rows_active', v_n_active, 'from', v_active, 'to', p_run);
  IF NOT v_ok THEN RETURN jsonb_build_object('status', 'not_ready') || v_ev; END IF;
  UPDATE public.pricing_config SET value = p_run, set_at = now(), set_by = 'pricing_v3_promote_if_ready',
         reason = 'v3 beat ' || v_active || ' out of time with calibrated coverage and coverage parity; evidence in pricing_runs promote-' || p_run
  WHERE key = 'active_v2_run';
  INSERT INTO public.pricing_runs (run_id, kind, params, result, finished_at)
  VALUES ('promote-' || p_run, 'promote', jsonb_build_object('rule', 'mdape_v3 < mdape_v2 and |cov80-0.80|<=0.05 and rows >= 98%'), v_ev, now())
  ON CONFLICT (run_id) DO UPDATE SET result = excluded.result, finished_at = now();
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-promote';
  RETURN jsonb_build_object('status', 'promoted') || v_ev;
END $fn$;

REVOKE ALL ON FUNCTION public.pricing_v3_score_next(int), public.pricing_v3_promote_if_ready(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v3_score_next(int), public.pricing_v3_promote_if_ready(text) TO service_role;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname IN ('pricing-v3-score', 'pricing-v3-promote', 'pricing-v3-backtest');  -- backtest done: calibrated 14:59Z on 12,000 oot / 2,400 calib
    PERFORM cron.schedule('pricing-v3-score', '3-58/5 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '180s'; SET lock_timeout = '5s'; SELECT public.pricing_v3_score_next(800) WHERE NOT public.auction_close_yield('pricing-v3-score');$cmd$);
    PERFORM cron.schedule('pricing-v3-promote', '17 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '150s'; SET lock_timeout = '5s'; SELECT public.pricing_v3_promote_if_ready('v3-exp-20261209');$cmd$);
  END IF;
END
$cron$;

commit;
