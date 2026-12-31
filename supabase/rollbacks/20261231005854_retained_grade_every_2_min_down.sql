-- Rollback for 20261231005854_retained_grade_every_2_min.sql: one job, every 6 minutes. The evening job's registry row stays
-- (rows there are never deleted); with no cron job it breaches nothing.
BEGIN;
SELECT cron.unschedule('retained-projection-grade-evening');
SELECT cron.alter_job(j.jobid, schedule := '*/6 * * * *') FROM cron.job j WHERE j.jobname = 'retained-projection-grade';
SELECT public.job_registry_set_budget(g.jobname, g.max_runtime_ms, 15, g.max_failure_rate, g.failure_window, 0.03,
  'back to 10 runs an hour', 'rollback 20261231005854', g.failure_is_signal, g.min_runs_for_rate)
  FROM public.job_registry g WHERE g.jobname = 'retained-projection-grade';
COMMIT;
