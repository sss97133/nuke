-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_resume_jobs_paused_on_the_slow_night.sql
-- Proves 20270101134917: it brings back only what the governor paused, budget first, keeps each job's other limits, leaves a person's pause
-- and other jobs alone, halves the schedule of person-public-days once, and does nothing the second time.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.job_registry') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, status text NOT NULL, max_runtime_ms integer, max_runs_per_hour integer, max_failure_rate numeric,
  failure_window interval, max_daily_db_share numeric, budget_basis text, failure_is_signal boolean, min_runs_for_rate integer, budget_set_at timestamptz, paused_at timestamptz);
CREATE TABLE public.calls (n integer GENERATED ALWAYS AS IDENTITY, what text, jobname text);
-- The two functions with the refusals of the live ones (2026-12-29): a resume needs a budget set after the pause.
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.job_registry SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour, max_failure_rate = p_max_failure_rate, failure_window = p_failure_window,
    max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis, failure_is_signal = p_failure_is_signal, min_runs_for_rate = p_min_runs_for_rate, budget_set_at = clock_timestamp()
   WHERE jobname = p_jobname;
  INSERT INTO public.calls (what, jobname) VALUES ('budget', p_jobname);
END $$;
CREATE FUNCTION public.job_governor_resume(p_jobname text, p_actor text, p_reason text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF length(btrim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'reason'; END IF;
  IF (SELECT status = 'paused_by_governor' AND budget_set_at <= paused_at FROM public.job_registry WHERE jobname = p_jobname) THEN RAISE EXCEPTION 'set its budget first'; END IF;
  UPDATE public.job_registry SET status = 'active', paused_at = NULL WHERE jobname = p_jobname;
  INSERT INTO public.calls (what, jobname) VALUES ('resume', p_jobname);
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text, command text, active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command) WHERE j.jobid = job_id $$;
CREATE TABLE public.ops_cron_change_log (jobid bigint, jobname text, change text, reason text, revert_sql text);
INSERT INTO cron.job VALUES (1, 'job-health-runs-fold', '*/5 * * * *', 'a', false), (2, 'cleanup-cron-log', '17 */6 * * *', 'b', false),
  (3, 'taxonomy-replay-by-vehicle-id', '5-59/10 * * * *', 'c', false), (4, 'person-public-days', '24,54 * * * *', 'd', false), (5, 'another-job', '24,54 * * * *', 'e', false);
INSERT INTO public.job_registry
SELECT j, s, 5000, h, 0.34, interval '6 hours', 0.01, 'old', sig, 3, '2026-12-16', '2026-12-31'
  FROM (VALUES ('job-health-runs-fold', 'paused_by_governor', 18, true), ('cleanup-cron-log', 'paused_by_governor', 2, false),
               ('taxonomy-replay-by-vehicle-id', 'paused_by_human', 9, false), ('person-public-days', 'paused_by_governor', 3, false),
               ('another-job', 'paused_by_governor', 2, false)) v(j, s, h, sig);

\ir ../migrations/20270101134917_resume_jobs_paused_on_the_slow_night.sql
\ir ../migrations/20270101134917_resume_jobs_paused_on_the_slow_night.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
SELECT public.t_assert((SELECT string_agg(what || ' ' || jobname, ', ' ORDER BY n) FROM public.calls)
  = 'budget cleanup-cron-log, resume cleanup-cron-log, budget job-health-runs-fold, resume job-health-runs-fold, budget person-public-days, resume person-public-days',
  'budget, then resume, once each');
SELECT public.t_assert((SELECT string_agg(jobname, ' ' ORDER BY jobname) FROM public.job_registry WHERE status <> 'active') = 'another-job taxonomy-replay-by-vehicle-id', 'a person''s pause and other jobs stay');
SELECT public.t_assert((SELECT (max_runtime_ms, max_daily_db_share, max_runs_per_hour, max_failure_rate, failure_window, failure_is_signal, min_runs_for_rate)
  = (10000, 0.02, 18, 0.34, interval '6 hours', true, 3) FROM public.job_registry WHERE jobname = 'job-health-runs-fold'), 'only the runtime and share change');
SELECT public.t_assert((SELECT string_agg(jobname || ' ' || schedule, ', ' ORDER BY jobid) FROM cron.job WHERE jobid >= 4) = 'person-public-days 24 * * * *, another-job 24,54 * * * *', 'one schedule moves');
SELECT public.t_assert((SELECT count(*) = 1 AND min(revert_sql) = 'SELECT cron.alter_job(job_id := 4, schedule := ''24,54 * * * *'');' FROM public.ops_cron_change_log), 'logged once, with its undo');
