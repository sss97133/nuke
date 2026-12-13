-- 20261209270000 requires coverage of the active run's vehicles, not an
-- equally sized unrelated population. Install the gate and picker together.
-- No calls, cron changes or index builds on apply. Use the existing ask,
-- run and (vehicle_id, run_id) indexes. The v2 cursor would omit NULL
-- updated_at and change the listing_updated_at priority of active asks.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid = 'public.pricing_v3_promote_if_ready(text)'::regprocedure
    AND md5(pg_get_functiondef(oid)) IN ('b8b578cf5fbae508fd3181b284758fc1', '628f23d8ea169d4fba5537a8acedbd3c')
  ) OR NOT EXISTS (
    SELECT FROM pg_proc WHERE oid = 'public.pricing_v3_score_next(integer)'::regprocedure
    AND md5(pg_get_functiondef(oid)) IN ('373cfcaa0ae06c79c5682b99d8c313b6', '0bdfe5d63b3a9a521b63386b5b655bd5')
  ) THEN
    RAISE EXCEPTION 'pricing v3 gate or picker changed since 20261209270000, recheck both before replacing';
  END IF;
END $guard$;

-- CREATE OR REPLACE preserves the service-only execute permissions.
CREATE OR REPLACE FUNCTION public.pricing_v3_promote_if_ready(p_run text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '120s' AS $fn$
DECLARE
  v_rep jsonb; v_active text; v_src text; v_ev jsonb;
  v_n_active bigint; v_n_run bigint; v_n_shared bigint;
BEGIN
  SELECT value INTO v_active FROM public.pricing_config WHERE key = 'active_v2_run';
  IF v_active = p_run THEN RETURN jsonb_build_object('status', 'already_active'); END IF;

  -- The report uses the same OOT lots as params.src_run (20261209230000).
  -- Recalibration replaces result.calibrate and archives the prior report in calibrate_raw.
  SELECT params->>'src_run', result->'calibrate' INTO v_src, v_rep
  FROM public.pricing_runs WHERE run_id = p_run AND kind = 'backtest';
  IF jsonb_typeof(v_rep) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status', 'not_calibrated');
  END IF;
  IF nullif(btrim(v_src), '') IS NULL OR v_src IS DISTINCT FROM v_active
     OR NOT EXISTS (SELECT FROM public.pricing_runs WHERE run_id = v_src AND kind = 'fit')
     OR NOT EXISTS (SELECT FROM public.pricing_config WHERE key = 'active_estimate_model' AND value = 'v2')
     OR NOT EXISTS (SELECT FROM public.pricing_config WHERE key = 'scoring_v3_run' AND value = p_run) THEN
    RETURN jsonb_build_object('status', 'not_ready', 'reason', 'source_or_model_mismatch',
                              'src_run', v_src, 'from', v_active, 'to', p_run);
  END IF;

  -- One snapshot and one ordered pass over (vehicle_id, run_id). Extra target
  -- vehicles count toward rows_run but never replace a missing active vehicle.
  SELECT count(*) FILTER (WHERE in_active), count(*) FILTER (WHERE in_run),
         count(*) FILTER (WHERE in_active AND in_run)
    INTO v_n_active, v_n_run, v_n_shared
  FROM (
    SELECT vehicle_id, bool_or(run_id = v_active) AS in_active, bool_or(run_id = p_run) AS in_run
    FROM public.nuke_estimates_v2
    WHERE run_id = v_active OR run_id = p_run
    GROUP BY vehicle_id ORDER BY vehicle_id
  ) membership;
  v_ev := jsonb_build_object(
    'mdape_v3', v_rep->'mdape_v3', 'mdape_v2', v_rep->'mdape_v2', 'n_oot', v_rep->'n_oot',
    'coverage_80', v_rep#>'{coverage,stated_80}', 'rows_run', v_n_run, 'rows_active', v_n_active,
    'rows_shared', v_n_shared, 'src_run', v_src, 'from', v_active, 'to', p_run);

  -- SQL NULL must never pass the gate. The report writer emits JSON numbers.
  IF jsonb_typeof(v_rep->'n_oot') IS DISTINCT FROM 'number'
     OR jsonb_typeof(v_rep->'mdape_v3') IS DISTINCT FROM 'number'
     OR jsonb_typeof(v_rep->'mdape_v2') IS DISTINCT FROM 'number'
     OR jsonb_typeof(v_rep#>'{coverage,stated_80}') IS DISTINCT FROM 'number' THEN
    RETURN jsonb_build_object('status', 'not_calibrated') || v_ev;
  END IF;
  IF (v_n_active > 0 AND 100 * v_n_shared >= 98 * v_n_active
      AND (v_rep->>'n_oot')::numeric > 0
      AND (v_rep->>'mdape_v3')::numeric < (v_rep->>'mdape_v2')::numeric
      AND abs((v_rep#>>'{coverage,stated_80}')::numeric - 0.80) <= 0.05) IS NOT TRUE THEN
    RETURN jsonb_build_object('status', 'not_ready') || v_ev;
  END IF;

  -- Lock and revalidate the evidence and model only on the success path.
  -- No config or run locks held while scanning the estimate population.
  PERFORM 1 FROM public.pricing_runs r
    JOIN public.pricing_runs src ON src.run_id = v_src AND src.kind = 'fit'
    JOIN public.pricing_config m ON m.key = 'active_estimate_model' AND m.value = 'v2'
    JOIN public.pricing_config s ON s.key = 'scoring_v3_run' AND s.value = p_run
  WHERE r.run_id = p_run AND r.kind = 'backtest' AND r.params->>'src_run' = v_src
    AND r.result->'calibrate' = v_rep
  FOR SHARE OF r, src, m, s;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_ready', 'reason', 'evidence_changed'); END IF;

  UPDATE public.pricing_config SET value = p_run, set_at = now(), set_by = 'pricing_v3_promote_if_ready',
         reason = 'v3 beat ' || v_active || ' out of time with calibrated coverage and coverage parity; evidence in pricing_runs promote-' || p_run
  WHERE key = 'active_v2_run' AND value = v_src;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_ready', 'reason', 'active_run_changed'); END IF;

  INSERT INTO public.pricing_runs (run_id, kind, params, result, finished_at)
  VALUES ('promote-' || p_run, 'promote',
          jsonb_build_object('rule', 'mdape_v3 < mdape_v2 and |cov80-0.80|<=0.05 and shared >= 98% of nonempty active',
                             'src_run', v_src), v_ev, now())
  ON CONFLICT (run_id) DO UPDATE SET params = excluded.params, result = excluded.result, finished_at = now();
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-promote';
  RETURN jsonb_build_object('status', 'promoted') || v_ev;
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_score_next(p_limit int DEFAULT 800)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_run text; v_src text; v_ids uuid[]; v_n int; v_cur uuid; v_last uuid;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v3_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT params->>'src_run', (params->>'score_cursor')::uuid INTO v_src, v_cur
  FROM public.pricing_runs WHERE run_id = v_run AND params ? 'disp_cut1';
  IF v_src IS NULL THEN RETURN 0; END IF;

  -- Keep the freshness check set-based even when almost every ask is fresh.
  -- OFFSET 0 keeps PG17 from pushing v.id into each UNION ALL arm (two
  -- parameterized probes per ask), without spooling the whole run to disk.
  WITH fresh AS (
    SELECT vehicle_id FROM public.nuke_estimates_v2
    WHERE run_id = v_run AND computed_at > now() - interval '7 days'
    UNION ALL
    SELECT vehicle_id FROM public.pricing_v2_skips
    WHERE run_id = v_run AND skipped_at > now() - interval '7 days'
    OFFSET 0
  ),
  -- Apply LIMIT outside the anti-join. Even a small requested batch may
  -- need the last ask, and a nested loop can rescan all fresh IDs per ask.
  due AS MATERIALIZED (
    SELECT v.id, v.listing_updated_at FROM public.vehicles v
    WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL AND v.asking_price IS NOT NULL AND v.asking_price > 0 AND v.year IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.vehicle_id = v.id)
  )
  SELECT array_agg(id ORDER BY listing_updated_at DESC NULLS LAST, id) INTO v_ids FROM (
    SELECT id, listing_updated_at FROM due
    ORDER BY listing_updated_at DESC NULLS LAST, id
    LIMIT p_limit) q;

  -- 2. otherwise every vehicle the v2 run scores, by vehicle_id keyset (wraps)
  IF v_ids IS NULL THEN
    SELECT array_agg(vehicle_id ORDER BY vehicle_id) INTO v_ids FROM (
      SELECT e.vehicle_id FROM public.nuke_estimates_v2 e
      WHERE e.run_id = v_src AND e.vehicle_id > coalesce(v_cur, '00000000-0000-0000-0000-000000000000'::uuid)
      ORDER BY e.vehicle_id LIMIT p_limit) q;
    -- Advance over the entire page, including a fresh tail. Empty page resets to NULL.
    v_last := v_ids[cardinality(v_ids)];
    UPDATE public.pricing_runs SET params = params || jsonb_build_object('score_cursor', v_last) WHERE run_id = v_run;
    IF v_ids IS NULL THEN RETURN 0; END IF;   -- cursor wrapped to null; next call starts over
    SELECT array_agg(i) INTO v_ids FROM unnest(v_ids) i
    WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days');
    IF v_ids IS NULL THEN RETURN 0; END IF;
  END IF;

  v_n := public.pricing_v3_score_vehicles(v_run, v_ids);
  -- An attempted refresh can produce no row while an old estimate remains.
  -- Apply the same seven-day retry window as for a missing estimate.
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                    AND e.computed_at > now() - interval '7 days')
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $fn$;

COMMIT;
