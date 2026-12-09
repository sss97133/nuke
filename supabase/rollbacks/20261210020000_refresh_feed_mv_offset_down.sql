BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '35 */2 * * *') FROM cron.job WHERE jobname = 'refresh-feed-mv';
COMMIT;
