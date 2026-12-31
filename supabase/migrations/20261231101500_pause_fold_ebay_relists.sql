-- Pauses fold-ebay-relists: the job stays scheduled with its command and stops running. No pair is decided or dropped; approved
-- pairs wait in merge_proposals and import_queue, and the reader keeps filing.
--
-- Held as a draft. Measured 2026-12-31 on the 1,211 merges of Dec 29 and 30: the merged-away row holds only a place and a price,
-- and 3 kept cars lack one of them. Release this only if merges have to stop.
-- Undo: supabase/sql/revert_20261231101500_pause_fold_ebay_relists.sql
SET lock_timeout = '5s';
SET statement_timeout = '15s';

DO $job$
DECLARE
  j record;
  c_job CONSTANT text := 'fold-ebay-relists';
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = c_job;
  IF NOT FOUND THEN RAISE EXCEPTION '% is not scheduled', c_job; END IF;
  IF NOT j.active THEN RETURN; END IF;
  PERFORM cron.alter_job(job_id := j.jobid, active := false);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, c_job, 'paused', 'merge_into_primary is being corrected; merges wait until it is live',
          format('SELECT cron.alter_job(job_id := %s, active := true);', j.jobid));
END $job$;

RESET lock_timeout;
RESET statement_timeout;
