-- Disposable PG17, on the real governor (20261216203000). Proves 20270101145323: a job paused for slowness comes back after 1 day, then after
-- 3, then not again until a person resumes it; its budget does not move; every other pause stays; at most two a call; nothing in observe
-- mode. Run: scripts/ci/run-db-contracts.sh test_job_governor_retry.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.job_registry') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;

CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

-- pg_cron, stubbed with its live columns and the two functions the governor calls.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL DEFAULT '*/5 * * * *',
  command text NOT NULL DEFAULT 'SELECT 1', active boolean NOT NULL DEFAULT true, username text DEFAULT 'postgres', database text DEFAULT 'postgres');
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, job_pid int, database text, username text,
  command text, status text, return_message text, start_time timestamptz, end_time timestamptz);
CREATE FUNCTION cron.schedule(n text, sch text, cmd text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, sch, cmd)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET active = coalesce(alter_job.active, j.active), command = coalesce(alter_job.command, j.command) WHERE j.jobid = alter_job.job_id $$;
-- Live shapes the migration writes or reads.
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz,
  error_head text, first_seen_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ops_cron_change_log (id bigserial PRIMARY KEY, changed_at timestamptz DEFAULT now(), jobid bigint,
  jobname text, change text, reason text, revert_sql text);
CREATE TABLE public.ops_cron_job_snapshot (id bigserial PRIMARY KEY, taken_at timestamptz DEFAULT now(), label text,
  jobid bigint, jobname text, schedule text, active boolean, command text, note text);

INSERT INTO cron.job (jobname, command, active) VALUES
  ('job-a', 'SELECT public.some_fn()', true),
  ('job-fail', 'SET statement_timeout = ''55s''; SELECT public.slow_fn()', true),
  ('watch-x', 'SELECT public.assay_x()', true),
  ('job-flood', 'SELECT 1', true),
  ('job-slow', 'SELECT pg_sleep(1)', true),
  ('job-off', 'SELECT 1', false),
  ('edge-y', 'select net.http_post(url:=''https://x.supabase.co/functions/v1/extract-y'', body:=''{}''::jsonb)', true);

\i supabase/migrations/20261216203000_cron_governor_observe.sql


UPDATE cron.job SET command = 'SET client_min_messages = error; SELECT public.job_governor_tick();' WHERE jobname = 'job-governor-tick';
\ir ../migrations/20270101145323_job_governor_tries_a_paused_job_again.sql
\ir ../migrations/20270101145323_job_governor_tries_a_paused_job_again.sql
SELECT public.assert_true((SELECT command = 'SET client_min_messages = error; SELECT public.job_governor_tick(); COMMIT; SELECT public.job_governor_retry();'
  FROM cron.job WHERE jobname = 'job-governor-tick'), 'the tick calls it, once');

CREATE FUNCTION pg_temp.pause(p_job text, p_breaches text[], p_ago interval, p_ev jsonb DEFAULT '{}') RETURNS void LANGUAGE sql AS $$
  UPDATE cron.job SET active = false WHERE jobname = p_job;
  UPDATE public.job_registry SET status = 'paused_by_governor', paused_reason = 'budget breach', paused_at = now() - p_ago, paused_by = 'job_governor' WHERE jobname = p_job;
  INSERT INTO public.job_governor_ledger (jobname, jobid, action, mode, breaches, evidence, actor, reason)
  SELECT p_job, jobid, 'paused', 'enforce', p_breaches, p_ev, 'job_governor', 'budget breach' FROM cron.job WHERE jobname = p_job $$;
CREATE FUNCTION pg_temp.try() RETURNS text LANGUAGE sql AS $$ SELECT array_to_string(public.job_governor_retry(), ' ') $$;

SELECT pg_temp.pause('job-slow', '{runtime}', '2 days');
SELECT public.assert_true(pg_temp.try() = '', 'nothing in observe mode');
UPDATE public.job_governor_settings SET enforce = true, updated_by = 'test', reason = 'test of the retry';
SELECT max_runtime_ms AS budget_before FROM public.job_registry WHERE jobname = 'job-slow' \gset
SELECT public.assert_true(pg_temp.try() = 'job-slow', 'back after a day');
SELECT public.assert_true((SELECT g.status = 'active' AND j.active AND g.evaluate_from IS NOT NULL AND g.max_runtime_ms = :budget_before
  FROM public.job_registry g JOIN cron.job j USING (jobname) WHERE jobname = 'job-slow'), 'on, judged from now, on the same budget');
SELECT public.assert_true((SELECT actor = 'job_governor' AND reason LIKE 'try 1 of 2%' FROM public.job_governor_ledger WHERE action = 'resumed'), 'in the ledger');
SELECT pg_temp.pause('job-slow', '{runtime,db_share}', '23 hours');
SELECT public.assert_true(pg_temp.try() = '', 'the second wait is longer');
SELECT pg_temp.pause('job-slow', '{runtime}', '2 days');
SELECT public.assert_true(pg_temp.try() = '', 'two days are not enough');
SELECT pg_temp.pause('job-slow', '{runtime}', '4 days');
SELECT public.assert_true(pg_temp.try() = 'job-slow', 'the second and last try');
SELECT pg_temp.pause('job-slow', '{runtime}', '90 days');
SELECT public.assert_true(pg_temp.try() = '', 'then it stays paused');
-- A person's resume starts the count again.
INSERT INTO public.job_governor_ledger (jobname, action, actor, reason) VALUES ('job-slow', 'resumed', 'a person', 'looked at it');
SELECT pg_temp.pause('job-slow', '{runtime}', '2 days');
SELECT public.assert_true(pg_temp.try() = 'job-slow', 'after a person it may try again');

-- Pauses that are not about slowness, or not the governor's, or too young.
SELECT pg_temp.pause('job-a', '{runtime}', '5 hours');
SELECT pg_temp.pause('job-flood', '{runtime,runs_per_hour}', '9 days');
SELECT pg_temp.pause('edge-y', '{unregistered}', '9 days');
SELECT pg_temp.pause('watch-x', '{failure_rate}', '9 days', '{"failed_counted": 3, "failed_resource": 2}');
SELECT public.assert_true(pg_temp.try() = '', 'the others stay');
SELECT public.assert_true((SELECT status = 'paused_by_human' FROM public.job_registry WHERE jobname = 'job-off'), 'a person''s pause stays');
-- Timeouts only, and two a call, oldest first.
SELECT pg_temp.pause('job-fail', '{failure_rate}', '3 days', '{"failed_counted": 2, "failed_resource": 2}');
SELECT pg_temp.pause('watch-x', '{db_share}', '2 days');
SELECT pg_temp.pause('job-a', '{db_share}', '26 hours');
SELECT public.assert_true(pg_temp.try() = 'job-fail watch-x', 'two a call, oldest first');
SELECT public.assert_true(pg_temp.try() = 'job-a', 'the third next time');

SET ROLE anon;
SELECT public.assert_true(pg_temp.fails('SELECT public.job_governor_retry()', '42501'), 'a visitor cannot');
RESET ROLE;
\ir ../rollbacks/20270101145323_job_governor_tries_a_paused_job_again_down.sql
SELECT public.assert_true(to_regprocedure('public.job_governor_retry(integer)') IS NULL AND (SELECT command !~ 'retry|COMMIT' FROM cron.job WHERE jobname = 'job-governor-tick'), 'the undo');
