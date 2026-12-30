-- The nightly count of what the database still needs gets a job of its own.
--
-- Defect: cron job snapshot-stack-dominoes did two things in one session. First snapshot_stack_coverage(), the count every agent
-- starts from (v_stack_needs_open): 4.5 s (explain analyze, 2026-12-30). Then a read of every sale at every house for
-- stack_cohort_depth: the other 1,043 s that night. The governor switched the job off for the second (job_governor_ledger 558:
-- 1,048 s, 1.21% of a day against 1.1%), and the count went with it.
-- Fix:
--   snapshot-stack-coverage  every night at 04:25 UTC, the same minute and writer as before. Nothing else is in it.
--   snapshot-stack-dominoes  the read alone, Sundays at 04:40 UTC. In nine nightly readings its cohorts of ten or more sales went
--                            from 8,252 to 8,260, at 488 to 1,048 s a night, so a weekly reading loses nothing a reader could see.
--                            Its budget is restated for one run of the longest kind; a week falls from about 4,900 s to one run.
-- Not touched: stack_cohort_prices (568,252 rows), which that read also fills and nothing reads.
-- Rows written: job_registry, job_governor_ledger and ops_cron_change_log (through the registry functions), cron.job, and the schedule
-- named in four pipeline_registry rows ("daily", and "no schedule yet" for the count). Idempotent.
-- Contract: supabase/sql/test_need_count_job.sql. Undo: supabase/rollbacks/20261230080500_need_count_own_job_down.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $split$
DECLARE
  c_actor  CONSTANT text := 'migration 20261230080500_need_count_own_job';
  c_file   CONSTANT text := 'supabase/migrations/20261230080500_need_count_own_job.sql';
  c_count  CONSTANT text := 'snapshot-stack-coverage';
  c_read   CONSTANT text := 'snapshot-stack-dominoes';
  c_shared CONSTANT text := $q$SELECT public.snapshot_stack_coverage('cron:snapshot-stack-dominoes'); $q$;
  v_cmd    text;
  j        record;
  g        public.job_registry;
BEGIN
  PERFORM cron.schedule(c_count, '25 4 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.snapshot_stack_coverage('cron:snapshot-stack-coverage');$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = c_count) THEN
    PERFORM public.job_registry_register(
      p_jobname := c_count, p_owner := 'skylar',
      p_purpose := 'Every night: one row per question saying which of its needs the database meets (stack_coverage_snapshots). v_stack_needs_open, the list agents start from, reads the newest reading.',
      p_max_runtime_ms := 120000, p_max_runs_per_hour := 2, p_max_failure_rate := 0.34, p_failure_window := interval '48 hours', p_max_daily_db_share := 0.002,
      p_budget_basis := 'EXPLAIN ANALYZE of stack_coverage(NULL): 4.5 s on 2026-12-30, before the listing_snapshots clock index (20261230071500). One run a day. The runtime budget is the job''s own statement_timeout, and its share (172 s) allows one run that long.',
      p_actor := c_actor, p_defined_in := c_file);
  END IF;

  SELECT * INTO j FROM cron.job WHERE jobname = c_read;
  IF NOT FOUND THEN RETURN; END IF;
  IF position('snapshot_stack_coverage' IN j.command) > 0 THEN
    v_cmd := replace(j.command, c_shared, '');
    IF position('snapshot_stack_coverage' IN v_cmd) > 0 OR position('snapshot_stack_dominoes_begin' IN v_cmd) = 0 THEN
      RAISE EXCEPTION '% does not hold the command read on 2026-12-30; read it again before splitting it', c_read USING ERRCODE = '55000';
    END IF;
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '40 4 * * 0', command := v_cmd);
    INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
    VALUES (j.jobid, c_read, 'weekly (40 4 * * 0), without snapshot_stack_coverage()',
            'the count has its own job, snapshot-stack-coverage; this read moves by 8 cohorts in 8,252 over nine nights',
            format('SELECT cron.alter_job(job_id := %s, schedule := %L, command := %L);', j.jobid, j.schedule, j.command));
  END IF;

  SELECT * INTO g FROM public.job_registry WHERE jobname = c_read;
  IF g.status = 'paused_by_governor' THEN
    PERFORM public.job_registry_set_budget(c_read, 1500000, g.max_runs_per_hour, g.max_failure_rate, g.failure_window, 0.018,
      'cron.job_run_details, eight nights to 2026-12-30: 488 to 1048 s a run. Once a week from here on. Runtime 1.4 times the longest; share allows one run that long in a day.',
      c_actor, g.failure_is_signal, g.min_runs_for_rate);
    PERFORM public.job_governor_resume(c_read, c_actor, 'paused on 2026-12-30 for its nightly cost; it runs once a week now and no longer carries the count');
  END IF;
  UPDATE public.job_registry
     SET purpose = 'Every Sunday: how many sales each year, make and model has at each house, and at pairs of houses (stack_cohort_depth, stack_input_support). Read by v_hypothesis_support and v_stack_dominoes.',
         purpose_source = 'stated', defined_in = c_file
   WHERE jobname = c_read AND defined_in IS DISTINCT FROM c_file;
END $split$;

UPDATE public.pipeline_registry
   SET write_via = replace(write_via, 'cron job snapshot-stack-dominoes daily', 'cron job snapshot-stack-dominoes, Sundays at 04:40 UTC (20261230080500)')
 WHERE table_name IN ('stack_cohort_depth', 'stack_cohort_prices', 'stack_input_support') AND write_via LIKE '%cron job snapshot-stack-dominoes daily%';
UPDATE public.pipeline_registry
   SET write_via = replace(write_via, 'No schedule yet (standing-runner ruling pending); the lead calls it after each registry change.',
                           'Cron job snapshot-stack-coverage, every night at 04:25 UTC (20261230080500).')
 WHERE table_name = 'stack_coverage_snapshots' AND write_via LIKE '%No schedule yet (standing-runner ruling pending)%';

RESET lock_timeout;
RESET statement_timeout;
