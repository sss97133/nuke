-- Undo of 20261230091500_done_checks.sql: nothing is counted or rung any more. The readings go with the tables.
-- The row in job_registry stays: its guard refuses every delete. To bring the job back, apply the migration without its job_registry_register call.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname = 'done-checks';
DELETE FROM public.job_run_streak_rules WHERE jobname = 'done-checks';
DELETE FROM public.job_health_alarm_rules WHERE jobname = 'done-checks';
DELETE FROM public.job_assay_readings WHERE jobname = 'done-checks';
UPDATE public.job_health_failures SET cleared_at = now() WHERE jobname = 'done-checks' AND cleared_at IS NULL;
DROP FUNCTION IF EXISTS public.done_checks_record();
DROP VIEW IF EXISTS public.v_done_checks;
DROP TABLE IF EXISTS public.done_check_runs;
DROP TABLE IF EXISTS public.done_checks;
COMMIT;
