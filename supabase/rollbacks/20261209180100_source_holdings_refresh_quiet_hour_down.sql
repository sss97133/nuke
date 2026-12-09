-- Restores source-holdings-refresh to 35 10 * * * and its earlier command.
BEGIN;
SELECT cron.alter_job(job_id := j.jobid, schedule := '35 10 * * *',
       command := $c$SET statement_timeout = '20min'; SELECT public.source_holdings_refresh();$c$)
  FROM cron.job j WHERE j.jobname = 'source-holdings-refresh';
COMMIT;
