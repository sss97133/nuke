-- One stage a run again, with the budget that was measured on it.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.alter_job(job_id := jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$) FROM cron.job WHERE jobname = 'model-fold-slow';
SELECT public.job_registry_set_budget(p_jobname => 'model-fold-slow', p_max_runtime_ms => 18000, p_max_runs_per_hour => 90, p_max_failure_rate => 0.34,
  p_failure_window => interval '6 hours', p_max_daily_db_share => 0.043, p_budget_basis => 'gb32 seed 2026-12-16, one stage a run: runtime 1.5x p95, runs/hour 1.5x peak, DB share 2x peak day.',
  p_actor => 'rollback 20270101223907_slow_lane_keeps_going');
DROP FUNCTION IF EXISTS public.model_fold_slow_may_go();
COMMIT;
