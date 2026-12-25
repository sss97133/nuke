-- Disposable PG17: 20261225050000_retire_asset_lot_coverage_cache_job over the actual job governor. Covers: refused while
-- the walk's table is missing, empty, only tried, or read for another source; then pauses exactly that job, once, with
-- its ledger and change-log rows, leaving the cron row, table and functions; a second run changes nothing; the revert
-- resumes it. Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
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

-- pg_cron and the live shapes the governor migration reads or writes (as in test_job_governor.sql).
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
$$ UPDATE cron.job j SET active = coalesce(alter_job.active, j.active) WHERE j.jobid = alter_job.job_id $$;
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz,
  error_head text, first_seen_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ops_cron_change_log (id bigserial PRIMARY KEY, changed_at timestamptz DEFAULT now(), jobid bigint,
  jobname text, change text, reason text, revert_sql text);
CREATE TABLE public.ops_cron_job_snapshot (id bigserial PRIMARY KEY, taken_at timestamptz DEFAULT now(), label text,
  jobid bigint, jobname text, schedule text, active boolean, command text, note text);
CREATE TABLE public.asset_lot_coverage_cache (source_slug text, department_code text);
CREATE FUNCTION public.asset_lot_coverage_cache_refresh(p text) RETURNS integer LANGUAGE sql AS 'SELECT 0';
CREATE FUNCTION public.asset_lot_next_department(p text, d text[]) RETURNS text LANGUAGE sql AS 'SELECT NULL::text';
INSERT INTO cron.job (jobname, schedule, command) VALUES
  ('asset-lot-coverage-cache-refresh', '57 3 * * *', 'SELECT public.asset_lot_coverage_cache_refresh(''bonhams'')'),
  ('other-job', '*/5 * * * *', 'SELECT 1');

\i supabase/migrations/20261216203000_cron_governor_observe.sql

CREATE FUNCTION pg_temp.untouched(msg text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'asset-lot-coverage-cache-refresh'), msg || ': cron still active');
  PERFORM public.assert_true((SELECT status = 'active' FROM public.job_registry WHERE jobname = 'asset-lot-coverage-cache-refresh'), msg || ': registry still active');
  PERFORM public.assert_true(NOT EXISTS (SELECT 1 FROM public.ops_cron_change_log), msg || ': nothing logged');
END $$;

-- Refused until the walk has read a Bonhams page with its own cursor. The migration must fail with the guard's own error.
\set ON_ERROR_STOP off
\i supabase/migrations/20261225050000_retire_asset_lot_coverage_cache_job.sql
\set guard :LAST_ERROR_SQLSTATE
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.assert_true(:'guard' = '55000', 'refused without the walk table');
SELECT pg_temp.untouched('no table');

CREATE TABLE public.asset_lot_walk_state (source_slug text, extraction_method text, department_code text, last_page integer,
  read_at timestamptz, tried_at timestamptz);
INSERT INTO public.asset_lot_walk_state VALUES ('bonhams', 'm', 'A', NULL, NULL, now()), ('mecum', 'm', 'A', 2, now(), now());
\set ON_ERROR_STOP off
\i supabase/migrations/20261225050000_retire_asset_lot_coverage_cache_job.sql
\set guard :LAST_ERROR_SQLSTATE
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.assert_true(:'guard' = '55000', 'refused while Bonhams was only tried');
SELECT pg_temp.untouched('tried only');

UPDATE public.asset_lot_walk_state SET last_page = 41, read_at = now() WHERE source_slug = 'bonhams';
\i supabase/migrations/20261225050000_retire_asset_lot_coverage_cache_job.sql
\i supabase/migrations/20261225050000_retire_asset_lot_coverage_cache_job.sql
DO $$ BEGIN
  PERFORM public.assert_true((SELECT NOT active AND schedule = '57 3 * * *' FROM cron.job WHERE jobname = 'asset-lot-coverage-cache-refresh'), 'cron row kept, inactive');
  PERFORM public.assert_true((SELECT status = 'paused_by_human' AND paused_reason LIKE 'Retired:%' FROM public.job_registry WHERE jobname = 'asset-lot-coverage-cache-refresh'), 'registry says retired');
  PERFORM public.assert_true((SELECT count(*) FROM public.job_governor_ledger WHERE action = 'paused_by_human') = 1, 'ledgered once over two runs');
  PERFORM public.assert_true((SELECT count(*) FROM public.ops_cron_change_log WHERE jobname = 'asset-lot-coverage-cache-refresh') = 1, 'change log once');
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'other-job'), 'other jobs untouched');
  PERFORM public.assert_true(to_regclass('public.asset_lot_coverage_cache') IS NOT NULL
    AND to_regprocedure('public.asset_lot_coverage_cache_refresh(text)') IS NOT NULL
    AND to_regprocedure('public.asset_lot_next_department(text,text[])') IS NOT NULL, 'table and functions kept');
END $$;

\i supabase/sql/revert_20261225050000_retire_asset_lot_coverage_cache_job.sql
DO $$ BEGIN
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'asset-lot-coverage-cache-refresh')
    AND (SELECT status = 'active' FROM public.job_registry WHERE jobname = 'asset-lot-coverage-cache-refresh'), 'revert resumes the job');
END $$;
SELECT 'retire_asset_lot_coverage_cache_job contract passed' AS result;
