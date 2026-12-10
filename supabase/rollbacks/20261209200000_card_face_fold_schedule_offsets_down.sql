-- Restores card-face-fold to 4-59/10 * * * *.
BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '4-59/10 * * * *')
  FROM cron.job WHERE jobname = 'card-face-fold';
COMMIT;
