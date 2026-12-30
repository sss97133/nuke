-- Undo of 20261230234200_cleanup_cron_log_by_runid.sql: the job scans the whole log again.
SELECT cron.alter_job(job_id := jobid, command := $c$SET statement_timeout = '10s'; SET lock_timeout = '3s'; DELETE FROM cron.job_run_details WHERE start_time < now() - interval '7 days'$c$)
  FROM cron.job WHERE jobname = 'cleanup-cron-log';
