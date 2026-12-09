-- Restores the old schedules: treemap-refresh 10 9 * * *, map-facts-nightly 20 9 * * *.
BEGIN;
SELECT cron.alter_job(job_id := j.jobid, schedule := '10 9 * * *') FROM cron.job j WHERE j.jobname = 'treemap-refresh';
SELECT cron.alter_job(job_id := j.jobid, schedule := '20 9 * * *') FROM cron.job j WHERE j.jobname = 'map-facts-nightly';
COMMIT;
