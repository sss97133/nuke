-- Five wanted jobs the governor paused on 2026-12-24 and 12-25 come back. Nobody was told of the pauses (the alarm for them is
-- 20261230005300). Read from cron.job_run_details: the jobs had not grown, the database was slow on those two days.
--
--   job                               before        on the slow days     paused for   budget now
--   agent-usage-tick                  0.9 to 1.4 s  5.6 to 8.6 s (avg)   db_share     25 s, 1.5% of a day (was 20 s, 1%)
--   agent-usage-watch                 0.4 to 0.8 s  4.6 s, one 20 s      runtime      20 s, its own statement_timeout (was 5 s)
--   ebay-relist-read-watch            2.9 s         13.6 to 29.5 s       runtime      30 s, its own statement_timeout (was 15 s)
--   grade-closed-hammer-predictions   54 s, one 73  62 s, one 85         runtime      130 s: three statements of up to 55 s (was 55 s)
--   treemap-refresh                   408 s         1031 s               db_share     1500 s, 1.5% of a day (was 900 s, 1.1%)
--
-- Run times of 143 jobs from 12-26 to 12-29 were 0.76 to 0.84 of those on 12-23 (median). treemap-refresh fills the public treemap
-- views, which have stood still since 12-25. Runs an hour, failure rate and window stay as they were.
--
-- refresh-finish-track-record-cache was scheduled by hand on 2026-12-21, in no migration and with no registry row, and was paused
-- before its first run for that reason. finish_track_record(), which any visitor may call, then computes live: 13.2 s cold, signed
-- out, on 2026-12-30. Its definition is recorded here, registered and switched on.
-- Rows written: job_registry, job_governor_ledger, ops_cron_change_log (through the two functions), cron.job.active.
-- Undo: job_governor_pause(<job>, <actor>, <reason>).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $resume$
DECLARE r record; c_actor CONSTANT text := 'migration 20261230062500_resume_jobs_paused_on_slow_days';
BEGIN
  FOR r IN
    SELECT g.*, w.runtime_ms, w.share, w.basis
      FROM (VALUES
        ('agent-usage-tick', 25000, 0.015, 'cron.job_run_details: 0.9 to 1.4 s a run on 2026-12-22 and 12-23, 5.6 to 8.6 s on the slow days 12-24 and 12-25, when it used 1.0% of a day.'),
        ('agent-usage-watch', 20000, 0.010, 'cron.job_run_details: 0.4 to 0.8 s a run on 2026-12-22 and 12-23, 4.6 s on the slow days with one of 20 s. The budget is the job''s own statement_timeout.'),
        ('ebay-relist-read-watch', 30000, 0.010, 'EXPLAIN ANALYZE 2.9 s on 2026-12-24; 13.6 to 29.5 s a run on the slow days 12-24 and 12-25. The budget is the job''s own statement_timeout.'),
        ('grade-closed-hammer-predictions', 130000, 0.005, 'cron.job_run_details: 54 s a run on 2026-12-23 and 62 s on 12-24, the longest 85 s, over three statements of up to 55 s each. The budget is 1.5 times the longest.'),
        ('treemap-refresh', 1500000, 0.015, 'cron.job_run_details: 408 s on 2026-12-23, 444 s on 12-24, 1031 s on the slow day 12-25 (1.2% of a day). The budget is 1.5 times the longest.')
      ) AS w(jobname, runtime_ms, share, basis)
      JOIN public.job_registry g USING (jobname)
     WHERE g.status = 'paused_by_governor'
     ORDER BY g.jobname
  LOOP
    PERFORM public.job_registry_set_budget(r.jobname, r.runtime_ms, r.max_runs_per_hour, r.max_failure_rate, r.failure_window, r.share,
                                           r.basis, c_actor, r.failure_is_signal, r.min_runs_for_rate);
    PERFORM public.job_governor_resume(r.jobname, c_actor, 'paused on 2026-12-24 or 12-25, when the whole database was slow; budget restated from the measured runs');
  END LOOP;
END $resume$;

DO $track$
DECLARE c_job CONSTANT text := 'refresh-finish-track-record-cache'; c_actor CONSTANT text := 'migration 20261230062500_resume_jobs_paused_on_slow_days';
BEGIN
  IF EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = c_job) THEN RETURN; END IF;
  PERFORM cron.schedule(c_job, '23 */3 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '45s'; SELECT public.refresh_finish_track_record_cache() WHERE NOT public.auction_close_yield('refresh-finish-track-record-cache');$cmd$);
  PERFORM public.job_registry_register(
    p_jobname := c_job, p_owner := 'skylar',
    p_purpose := 'Every 3 h: stores the graded record of the finish estimates (market_stats_cache, reader finish_track_record), which the market pages show.',
    p_max_runtime_ms := 45000, p_max_runs_per_hour := 1, p_max_failure_rate := 0.34, p_failure_window := interval '36 hours', p_max_daily_db_share := 0.005,
    p_budget_basis := 'pg_stat_statements: 17.7 s a run on 2026-12-24 (20261224235822), 8 runs a day is 0.16% of a day. The runtime budget is the job''s own statement_timeout.',
    p_actor := c_actor, p_defined_in := 'supabase/migrations/20261230062500_resume_jobs_paused_on_slow_days.sql');
  IF (SELECT status FROM public.job_registry WHERE jobname = c_job) <> 'active' THEN
    PERFORM public.job_governor_resume(c_job, c_actor, 'paused on 2026-12-21 for want of a registry row; registered here with a measured budget');
  END IF;
END $track$;
