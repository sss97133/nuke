-- Reverse of supabase/migrations/20261231101500_pause_fold_ebay_relists.sql: the job runs again, with the command it kept.
SET lock_timeout = '5s';
SET statement_timeout = '15s';

DO $job$
DECLARE
  j record;
  c_job CONSTANT text := 'fold-ebay-relists';
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = c_job;
  IF NOT FOUND THEN RAISE EXCEPTION '% is not scheduled', c_job; END IF;
  IF j.active THEN RETURN; END IF;
  PERFORM cron.alter_job(job_id := j.jobid, active := true);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, c_job, 'running again', 'the pause is over',
          format('SELECT cron.alter_job(job_id := %s, active := false);', j.jobid));
END $job$;

RESET lock_timeout;
RESET statement_timeout;
