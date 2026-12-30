-- cleanup-cron-log finds the old rows by run id instead of reading the whole log.
--
-- The job deletes runs older than 7 days four times a day. cron.job_run_details has no index on start_time, so each run read all
-- of it: 368,798 rows on 2026-12-30. 2 of its 29 runs in the log hit their own 10 s limit, both that day (00:17 and 12:17Z), and
-- each miss leaves 12,500 more rows for the next run.
--
--   finding the rows, EXPLAIN ANALYZE, warm:   whole log 3,632 ms    first 25,000 run ids 482 ms
--
-- Run ids rise with time, so the old rows are the first ones. 50,124 runs are logged a day, 12,531 per firing; 25,000 is twice
-- that, so a missed run is caught up by the next ones. The date test stays, so no row younger than 7 days can go. The extension
-- owns the table; no index is added.
-- Undo: supabase/sql/revert_20261230234200_cleanup_cron_log_by_runid.sql
SET lock_timeout = '5s';
SET statement_timeout = '15s';

DO $job$
DECLARE
  j record;
  c_job CONSTANT text := 'cleanup-cron-log';
  c_old CONSTANT text := $c$DELETE FROM cron.job_run_details WHERE start_time < now() - interval '7 days'$c$;
  c_new CONSTANT text := $c$DELETE FROM cron.job_run_details WHERE runid = ANY (ARRAY(SELECT runid FROM cron.job_run_details ORDER BY runid LIMIT 25000)) AND start_time < now() - interval '7 days'$c$;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = c_job;
  IF NOT FOUND THEN RAISE EXCEPTION '% is not scheduled', c_job; END IF;
  IF position(c_new IN j.command) > 0 THEN RETURN; END IF;
  IF position(c_old IN j.command) = 0 THEN
    RAISE EXCEPTION '% does not hold the command read on 2026-12-30; read it again before changing it', c_job USING ERRCODE = '55000';
  END IF;
  PERFORM cron.alter_job(job_id := j.jobid, command := replace(j.command, c_old, c_new));
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, c_job, 'finds old rows among the first 25,000 run ids instead of scanning the log',
          'the scan of 368,798 rows hit the 10 s limit in 2 of 29 runs',
          format('SELECT cron.alter_job(job_id := %s, command := %L);', j.jobid, j.command));
  UPDATE public.job_registry
     SET purpose = 'Deletes cron.job_run_details rows older than 7 days, up to 25,000 a run, four times a day.',
         purpose_source = 'stated', defined_in = 'supabase/migrations/20261230234200_cleanup_cron_log_by_runid.sql'
   WHERE jobname = c_job;
END $job$;

RESET lock_timeout;
RESET statement_timeout;
