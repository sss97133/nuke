-- Rollback for 20261209000000_slow_lane_error_path_gb15.sql (GB-15 r4). Restores the round-3 function bodies, command and schedule; drops no data.
-- r4 undo: back to the round-3 command and schedule
SELECT cron.alter_job(j.jobid, schedule := '*/4 * * * *', command := $c$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$) FROM cron.job j WHERE j.jobname = 'model-fold-slow';

-- r4_labor_fold_one UNDO: inverse replace restores the exact previous body (md5 0bb8294caa60860f7188a926c0fcc68c)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure;
  IF md5(src) = '0bb8294caa60860f7188a926c0fcc68c' THEN RAISE NOTICE 'r4_labor_fold_one_undo: already applied'; RETURN; END IF;
  IF md5(src) <> 'e1a5de6f2c82e28d19dbb66a7a8088d9' THEN RAISE EXCEPTION 'r4_labor_fold_one_undo: live body md5 % is not the expected e1a5de6f2c82e28d19dbb66a7a8088d9', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$    -- GB-15 r4 incremental labor: a stored appraisal made under today's labor logic with no evidence change since is
    -- current, so a heavy car is not recomputed by a fold that was forced for another reason (logic key, other stages)
    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle)
       and not exists (select 1 from public.vehicle_labor_appraisal_state s
                        where s.vehicle_id = p_vehicle and s.error is null and s.read_hash is not null
                          and s.folded_key = public.vehicle_labor_appraisal_logic_key()
                          and s.folded_at >= coalesce(s.evidence_changed_at, '-infinity'::timestamptz)) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;$gbq$, ''))) / length($gbq$    -- GB-15 r4 incremental labor: a stored appraisal made under today's labor logic with no evidence change since is
    -- current, so a heavy car is not recomputed by a fold that was forced for another reason (logic key, other stages)
    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle)
       and not exists (select 1 from public.vehicle_labor_appraisal_state s
                        where s.vehicle_id = p_vehicle and s.error is null and s.read_hash is not null
                          and s.folded_key = public.vehicle_labor_appraisal_logic_key()
                          and s.folded_at >= coalesce(s.evidence_changed_at, '-infinity'::timestamptz)) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_labor_fold_one_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$    -- GB-15 r4 incremental labor: a stored appraisal made under today's labor logic with no evidence change since is
    -- current, so a heavy car is not recomputed by a fold that was forced for another reason (logic key, other stages)
    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle)
       and not exists (select 1 from public.vehicle_labor_appraisal_state s
                        where s.vehicle_id = p_vehicle and s.error is null and s.read_hash is not null
                          and s.folded_key = public.vehicle_labor_appraisal_logic_key()
                          and s.folded_at >= coalesce(s.evidence_changed_at, '-infinity'::timestamptz)) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;$gbq$, $gbq$    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '0bb8294caa60860f7188a926c0fcc68c' FROM pg_proc WHERE oid = 'public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure;

-- r4_846_slow_run UNDO: inverse replace restores the exact previous body (md5 2506b6671445f6ee9876d7eccf464bd8)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_slow_run()'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_slow_run()'::regprocedure;
  IF md5(src) = '2506b6671445f6ee9876d7eccf464bd8' THEN RAISE NOTICE 'r4_846_slow_run_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '8ce151ded4797de1c6172e8886ff5f0e' THEN RAISE EXCEPTION 'r4_846_slow_run_undo: live body md5 % is not the expected 8ce151ded4797de1c6172e8886ff5f0e', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$      WHEN query_canceled THEN
        -- GB-15 r4: the statement limit is recorded and the run commits (it used to roll back and fail the cron run)
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, 'did not finish within the slow-lane statement limit');
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err = message_text;
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, left(v_err, 300));
        -- GB-15 r4: plpgsql_check's call stack stays stale in this session after a caught error, and the next plpgsql
        -- call fails with 'pldbgapi2 statement call stack is broken'; the cron command stops calling plpgsql on this flag
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
    END;$gbq$, ''))) / length($gbq$      WHEN query_canceled THEN
        -- GB-15 r4: the statement limit is recorded and the run commits (it used to roll back and fail the cron run)
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, 'did not finish within the slow-lane statement limit');
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err = message_text;
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, left(v_err, 300));
        -- GB-15 r4: plpgsql_check's call stack stays stale in this session after a caught error, and the next plpgsql
        -- call fails with 'pldbgapi2 statement call stack is broken'; the cron command stops calling plpgsql on this flag
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
    END;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_846_slow_run_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$      WHEN query_canceled THEN
        -- GB-15 r4: the statement limit is recorded and the run commits (it used to roll back and fail the cron run)
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, 'did not finish within the slow-lane statement limit');
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err = message_text;
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, left(v_err, 300));
        -- GB-15 r4: plpgsql_check's call stack stays stale in this session after a caught error, and the next plpgsql
        -- call fails with 'pldbgapi2 statement call stack is broken'; the cron command stops calling plpgsql on this flag
        PERFORM set_config('gb15.fold_session_tainted', '1', false);
    END;$gbq$, $gbq$      WHEN query_canceled THEN RAISE;   -- statement limit: roll back this run only; begin() records it next time
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err = message_text;
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, left(v_err, 300));
    END;$gbq$);
  n := (length(d) - length(replace(d, $gbq$    BEGIN
      -- GB-15 r4: inside the handler, so a failure here is recorded as the stage's error instead of failing the run
      v_first := w.slow_stage_errors IS NULL AND v_stage = (SELECT g.stages[1] FROM public.model_fold_stages_for(w.vehicle_id) g);
      r := public.model_fold_one($gbq$, ''))) / length($gbq$    BEGIN
      -- GB-15 r4: inside the handler, so a failure here is recorded as the stage's error instead of failing the run
      v_first := w.slow_stage_errors IS NULL AND v_stage = (SELECT g.stages[1] FROM public.model_fold_stages_for(w.vehicle_id) g);
      r := public.model_fold_one($gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_846_slow_run_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$    BEGIN
      -- GB-15 r4: inside the handler, so a failure here is recorded as the stage's error instead of failing the run
      v_first := w.slow_stage_errors IS NULL AND v_stage = (SELECT g.stages[1] FROM public.model_fold_stages_for(w.vehicle_id) g);
      r := public.model_fold_one($gbq$, $gbq$    v_first := w.slow_stage_errors IS NULL AND v_stage = (SELECT g.stages[1] FROM public.model_fold_stages_for(w.vehicle_id) g);
    BEGIN
      r := public.model_fold_one($gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '2506b6671445f6ee9876d7eccf464bd8' FROM pg_proc WHERE oid = 'public.model_fold_slow_run()'::regprocedure;
