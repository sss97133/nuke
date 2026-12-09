-- Restores pricing-v3-backtest to 2-59/4 * * * * (a no-op when the job has finished and unscheduled itself).
BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '2-59/4 * * * *')
  FROM cron.job WHERE jobname = 'pricing-v3-backtest';
COMMIT;
