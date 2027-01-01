-- Five wanted jobs the governor paused between 2026-12-30 18:00Z and 12-31 08:00Z run again. The first is the one that reports failing jobs.
--
-- Between 12-31 00:00Z and 09:00Z what reads the run log was slow: job-governor-tick went from 0.5 s to 3 to 4 s and back, while jobs
-- that do not read it kept their times. Nothing returns a job the governor paused, so they stayed off. Read from
-- cron.job_run_details and EXPLAIN ANALYZE on production, 2027-01-01 13:40Z:
--
--   job                             a run, before        paused for     now
--   job-health-runs-fold            0.5 to 1.5 s         runtime 5 s    10 s, the role's own statement_timeout; 2% of a day
--   cleanup-cron-log                2 to 5 s             failure_rate   as it was; 20261230234200 mended it six hours after the pause
--                                                                       (finding its rows: 81 ms). 111,758 rows are past their 7 days
--   taxonomy-replay-by-vehicle-id   0.6 to 0.9 s         runtime 5 s    30 s, its own statement_timeout
--   refresh-template-descriptions   0.2 to 0.3 s         runtime 5 s    55 s, its own statement_timeout
--   person-public-days              26 s, 48 a day       db_share 1%    once an hour instead of twice; 1.5% of a day
--
-- With its limit at its own timeout the alarm job cannot be paused for its run time again. A job that is no longer paused by the
-- governor is left as it is, so this is safe to replay. Contract: supabase/sql/test_resume_jobs_paused_on_the_slow_night.sql.
-- Undo: supabase/rollbacks/20270101134917_resume_jobs_paused_on_the_slow_night_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $resume$
DECLARE r record; c_actor CONSTANT text := 'migration 20270101134917_resume_jobs_paused_on_the_slow_night';
BEGIN
  FOR r IN
    SELECT g.*, w.runtime_ms, w.share, w.basis, j.jobid, j.schedule
      FROM (VALUES
        ('job-health-runs-fold', 10000, 0.02, 'cron.job_run_details: 0.5 to 1.5 s a run on 2026-12-29 and the morning of 12-30, 4 to 6 s in the slow night of 12-31. The budget is the role''s statement_timeout.'),
        ('cleanup-cron-log', 15000, 0.01, 'cron.job_run_details: 1.6 to 5.0 s a run from 2026-12-28 to 12-30, two runs cut off at 10 s. Since 20261230234200 it finds its rows by run id: 81 ms on 2027-01-01.'),
        ('taxonomy-replay-by-vehicle-id', 30000, 0.01, 'cron.job_run_details: 0.6 to 0.9 s a run from 2026-12-23 to 12-30, 4.4 s in the slow night of 12-31. The budget is the job''s own statement_timeout.'),
        ('refresh-template-descriptions', 55000, 0.01, 'cron.job_run_details: 0.2 to 0.3 s a run from 2026-12-23 to 12-30, 3.5 s in the slow night of 12-31. The budget is the job''s own statement_timeout.'),
        ('person-public-days', 60000, 0.015, 'cron.job_run_details: 26 s a run on 2026-12-30, 36 s in the slow night of 12-31. Once an hour that is 0.7 to 1.0% of a day.')
      ) AS w(jobname, runtime_ms, share, basis)
      JOIN public.job_registry g USING (jobname)
      JOIN cron.job j USING (jobname)
     WHERE g.status = 'paused_by_governor'
     ORDER BY g.jobname
  LOOP
    IF r.jobname = 'person-public-days' AND r.schedule = '24,54 * * * *' THEN
      PERFORM cron.alter_job(job_id := r.jobid, schedule := '24 * * * *');
      INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
      VALUES (r.jobid, r.jobname, 'schedule 24,54 * * * * to 24 * * * *', 'twice an hour took 1.4% of a day, over its 1%',
              format('SELECT cron.alter_job(job_id := %s, schedule := %L);', r.jobid, r.schedule));
    END IF;
    PERFORM public.job_registry_set_budget(r.jobname, r.runtime_ms, r.max_runs_per_hour, r.max_failure_rate, r.failure_window, r.share,
                                           r.basis, c_actor, r.failure_is_signal, r.min_runs_for_rate);
    PERFORM public.job_governor_resume(r.jobname, c_actor, 'paused on a slow night that has passed, or mended since; budget restated from the measured runs');
  END LOOP;
END $resume$;
