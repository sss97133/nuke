-- Undo of 20261231120000_mecum_results_job. The function keeps its queue_results action; nothing calls it then but its own six-hourly pass.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'mecum-results';
DELETE FROM public.job_registry WHERE jobname = 'mecum-results';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone with 20261231120000_mecum_results_job' WHERE key = 'one-mecum-lot-is-one-car' AND closed_at IS NULL;
COMMIT;
