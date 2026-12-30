-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_resume_jobs -f this-file.sql
-- Proves 20261230062500: it brings back only what the governor paused, sets the budget
-- first, keeps the job's other limits, leaves a person's pause alone, registers and starts the one job that had no row, and does
-- nothing the second time.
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
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text, active boolean NOT NULL DEFAULT true);
INSERT INTO cron.job VALUES ('refresh-finish-track-record-cache', '23 */3 * * *', 'by hand', false);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO cron.job AS j VALUES (p_name, p_schedule, p_command) ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command $$;
-- As live: a job that is off when it is registered comes in as a person's pause.
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.calls (what, jobname) VALUES ('register', p_jobname);
  INSERT INTO public.job_registry SELECT p_jobname, CASE WHEN j.active THEN 'active' ELSE 'paused_by_human' END, p_max_runtime_ms, p_max_runs_per_hour, p_max_failure_rate, p_failure_window,
    p_max_daily_db_share, p_budget_basis, p_failure_is_signal, p_min_runs_for_rate, now(), now() FROM cron.job j WHERE j.jobname = p_jobname $$;
INSERT INTO public.job_registry
SELECT j, s, 5000, h, 0.34, interval '36 hours', 0.01, 'old', sig, 3, '2026-12-16', '2026-12-25'
  FROM (VALUES ('agent-usage-tick', 'paused_by_governor', 9, false), ('agent-usage-watch', 'paused_by_governor', 2, true), ('ebay-relist-read-watch', 'paused_by_human', 1, true),
               ('treemap-refresh', 'paused_by_governor', 2, false), ('another-job', 'paused_by_governor', 2, false)) v(j, s, h, sig);

\ir ../migrations/20261230062500_resume_jobs_paused_on_slow_days.sql
\ir ../migrations/20261230062500_resume_jobs_paused_on_slow_days.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
SELECT public.t_assert((SELECT string_agg(what || ' ' || jobname, ', ' ORDER BY n) FROM public.calls)
  = 'budget agent-usage-tick, resume agent-usage-tick, budget agent-usage-watch, resume agent-usage-watch, budget treemap-refresh, resume treemap-refresh, '
    || 'register refresh-finish-track-record-cache, resume refresh-finish-track-record-cache', 'budget or registration, then resume, once each');
SELECT public.t_assert((SELECT command ~ 'refresh_finish_track_record_cache\(\) WHERE NOT public.auction_close_yield' AND schedule = '23 */3 * * *' FROM cron.job), 'the hand-made job has the recorded definition');
SELECT public.t_assert((SELECT string_agg(jobname, ' ' ORDER BY jobname) FROM public.job_registry WHERE status <> 'active') = 'another-job ebay-relist-read-watch', 'a person''s pause and other jobs stay');
SELECT public.t_assert((SELECT (max_runtime_ms, max_daily_db_share, max_runs_per_hour, failure_window, failure_is_signal, min_runs_for_rate) = (20000, 0.010, 2, interval '36 hours', true, 3)
  FROM public.job_registry WHERE jobname = 'agent-usage-watch'), 'only the runtime and share change');
