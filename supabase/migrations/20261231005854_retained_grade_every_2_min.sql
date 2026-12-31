-- retained-projection-grade every 2 minutes from 23:00 to 18:00 UTC; every 6 minutes, as today, from 18:00 to 23:00 UTC,
-- when most lots close. Same command, same procedure. One cron expression cannot hold both, so the evening gets its own
-- job, retained-projection-grade-evening.
-- MEASURED 2026-12-31 07:20-07:58 UTC (0.3% sample): about 48,000 new listing facts a day; at 240 runs a day new facts get
-- about 21,700 grades a day and are 8 days behind. 620 runs give about 56,000, so the gap closes by about 8,000 a day.
-- A run takes 3.3 s and reads about 17 MB (pg_stat_statements, 113 runs): about 10 GB a day instead of 4.
-- The two never overlap: the procedure holds an advisory lock, and a second call returns at once.
-- Undo: supabase/rollbacks/20261231005854_retained_grade_every_2_min_down.sql
-- Contract: supabase/sql/test_retained_grade_schedule.sql
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $schedule$
DECLARE j record; g public.job_registry;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'retained-projection-grade';
  IF NOT FOUND OR j.schedule <> '*/6 * * * *' OR NOT j.active THEN
    RAISE EXCEPTION 'retained-projection-grade changed since review: % %', j.schedule, j.active;
  END IF;
  PERFORM cron.alter_job(j.jobid, schedule := '*/2 0-17,23 * * *');
  PERFORM cron.schedule('retained-projection-grade-evening', '*/6 18-22 * * *', j.command);

  SELECT * INTO g FROM public.job_registry WHERE jobname = 'retained-projection-grade';
  IF NOT FOUND THEN RAISE EXCEPTION 'retained-projection-grade is not in job_registry'; END IF;
  PERFORM public.job_registry_set_budget(g.jobname, g.max_runtime_ms, 45, g.max_failure_rate, g.failure_window, 0.07,
    '2026-12-31: 30 runs an hour at 3.3 s (pg_stat_statements, 113 runs); 10 an hour before', 'migration 20261231005854_retained_grade_every_2_min',
    g.failure_is_signal, g.min_runs_for_rate);
  PERFORM public.job_registry_register('retained-projection-grade-evening', g.owner,
    'The evening half of retained-projection-grade: the same call every 6 minutes from 18:00 to 23:00 UTC, when most lots close.',
    g.max_runtime_ms, 15, g.max_failure_rate, g.failure_window, 0.03,
    '2026-12-31: 10 runs an hour at 3.3 s (pg_stat_statements, 113 runs)', 'migration 20261231005854_retained_grade_every_2_min',
    g.failure_is_signal, g.min_runs_for_rate, 'supabase/migrations/20261231005854_retained_grade_every_2_min.sql');
END
$schedule$;
COMMIT;
