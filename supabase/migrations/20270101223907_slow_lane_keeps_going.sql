-- The slow lane does more than one stage a run.
--
-- model-fold-slow folds the heavy cars, one committed stage per run, every 3 minutes. Six stages a car is 3 to 4 cars an hour whatever the stages cost,
-- and they cost little: 0.2 to 0.8 s each on average over 4 days. On 2027-01-01 496 cars waited, the oldest since 2026-12-21, and about 5 an hour arrived.
-- While a car waits, vehicle_labor_appraisal() may not use its stored answer and computes it for every visitor: 143 public cars, 0.5 to 6.2 s a read on one.
--
-- The one-stage run was a repair (20261209000000): after a caught error the next plpgsql call of the session fails (plpgsql_check's stack). slow_run has
-- set gb15.fold_session_tainted since, so a run may go on for as long as that flag is down. Each step is begin(); COMMIT; run(); COMMIT; as before, so
-- a stage that is cut off is still recorded by the next begin(). A run starts no step after 20 s, and stops when begin() claims nothing (lane empty,
-- disabled, an auction closing) or the flag goes up. Worst case: 20 s and one stage at its 40 s limit, inside the 3 minute schedule.
--
-- The registered budget (18 s a run, 0.043 of a day) was measured on one-stage runs and the governor is enforcing, so it is restated here.
-- Undo: supabase/rollbacks/20270101223907_slow_lane_keeps_going_down.sql. Contract: supabase/sql/test_slow_lane_keeps_going.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.model_fold_slow_may_go()
RETURNS boolean
LANGUAGE sql
VOLATILE
SET search_path TO ''
AS $fn$
  SELECT coalesce(current_setting('gb15.fold_session_tainted', true), '') = ''
     AND coalesce(current_setting('nuke.slow_lane_go', true), '') = '1'
     AND extract(epoch FROM clock_timestamp()) < coalesce(nullif(current_setting('nuke.slow_lane_until', true), ''), '0')::numeric
$fn$;
COMMENT ON FUNCTION public.model_fold_slow_may_go() IS
  'Whether a model-fold-slow run may start another step: no caught error in this session, the last begin() claimed a stage, and time is left. Plain SQL on purpose: it is asked after a caught error, when a plpgsql call would fail.';
REVOKE ALL ON FUNCTION public.model_fold_slow_may_go() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.model_fold_slow_may_go() TO service_role;

DO $job$
DECLARE
  j record;
  v_command text := $c$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; $c$
    || $c$SELECT set_config('nuke.slow_lane_until', (extract(epoch FROM clock_timestamp()) + 20)::text, false), set_config('nuke.slow_lane_go', '1', false); COMMIT;$c$
    || repeat($c$ SELECT set_config('nuke.slow_lane_go', CASE WHEN public.model_fold_slow_may_go() THEN CASE WHEN public.model_fold_slow_begin() ? 'vehicle' THEN '1' ELSE '' END ELSE '' END, false); COMMIT;$c$
           || $c$ SELECT CASE WHEN current_setting('nuke.slow_lane_go') = '1' THEN public.model_fold_slow_run() END; COMMIT;$c$, 40);
BEGIN
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'model-fold-slow';
  IF NOT FOUND THEN RAISE EXCEPTION 'model-fold-slow is not scheduled'; END IF;
  IF j.command = v_command THEN RETURN; END IF;
  IF j.command <> $c$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$ THEN
    RAISE EXCEPTION 'model-fold-slow was changed since this was written: %', left(j.command, 300);
  END IF;
  PERFORM cron.alter_job(job_id := j.jobid, command := v_command);
  PERFORM public.job_registry_set_budget(
    p_jobname => 'model-fold-slow', p_max_runtime_ms => 66000, p_max_runs_per_hour => 30, p_max_failure_rate => 0.34,
    p_failure_window => interval '6 hours', p_max_daily_db_share => 0.14,
    p_budget_basis => 'Steps start for 20 s and one may run to its 40 s limit (runtime 60 s plus 10%). 20 runs an hour. 20 s in every 180 s is 0.11 of a day while the lane has a backlog; an empty lane ends the run at once.',
    p_actor => 'migration 20270101223907_slow_lane_keeps_going');
END $job$;
COMMIT;
