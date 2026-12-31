-- Contract of 20261231084500_bat_archive_append_watch, on an empty disposable database.
--   psql -v ON_ERROR_STOP=1 -f supabase/sql/test_bat_archive_append_watch.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.job_assay_readings') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT nullif(current_setting('test.role', true), '') $$;
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms int,
  attempted_at timestamptz, attempt_error text, refresh_every interval NOT NULL, fresh_for interval NOT NULL,
  run_started_at timestamptz);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c)
  ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, failure_is_signal boolean);
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
RETURNS public.job_registry LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES ($1, $11) RETURNING * $$;
\ir revert_20261125171000_actions_reader_heartbeat.sql
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure),
    '''answer-receipt-parts'')', '''answer-receipt-parts'', ''subscription-frame-classifier-actions'')');
END $$;
CREATE TABLE public.was AS SELECT pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure) AS d;

\ir ../migrations/20261231084500_bat_archive_append_watch.sql
\ir ../migrations/20261231084500_bat_archive_append_watch.sql

CREATE FUNCTION public.says() RETURNS text LANGUAGE plpgsql AS $$
BEGIN PERFORM public.bat_archive_append_watch(); RETURN 'passed'; EXCEPTION WHEN raise_exception THEN RETURN SQLERRM; END $$;
DO $$
DECLARE refused boolean := false; m text;
BEGIN
  ASSERT (SELECT count(*) FROM cron.job) = 1 AND (SELECT failure_is_signal FROM public.job_registry), 'one job, registered';
  ASSERT NOT has_function_privilege('anon', 'public.bat_archive_append_watch()', 'execute'), 'closed to the public';
  ASSERT public.says() = 'passed', 'no report yet: passes for 26 hours';
  BEGIN PERFORM public.record_reader_heartbeat('bat-archive-append', '{"ok": true}', 1);
  EXCEPTION WHEN insufficient_privilege THEN refused := true; END;
  ASSERT refused, 'only the service role reports';
  PERFORM set_config('test.role', 'service_role', false);
  PERFORM public.record_reader_heartbeat('bat-archive-append', jsonb_build_object('ok', false, 'message', 'SHORT DAY 2026-11-25: archive 0 of 192',
    'last_good_at', '2026-11-20T20:20:00Z'), 1000);
  m := public.says();
  ASSERT m LIKE '%SHORT DAY 2026-11-25: archive 0 of 192. Last good run: 2026-11-20 20:20Z%', m;
  PERFORM public.record_reader_heartbeat('bat-archive-append', '{"ok": false, "message": "FAILED: x", "last_good_at": null}', 1000);
  ASSERT public.says() LIKE '%FAILED: x. Last good run: none on record%', public.says();
  PERFORM public.record_reader_heartbeat('bat-archive-append', jsonb_build_object('ok', true, 'message', 'done', 'last_good_at', now() - interval '25 hours'), 1000);
  ASSERT public.says() = 'passed', public.says();
  PERFORM public.record_reader_heartbeat('bat-archive-append', jsonb_build_object('ok', true, 'message', 'done', 'last_good_at', now() - interval '27 hours'), 1000);
  ASSERT public.says() LIKE '%silent. Last good run:%', public.says();
  DELETE FROM public.job_assay_readings;
  ASSERT public.says() LIKE '%failed at unknown: no message%', public.says();
END $$;
\ir ../rollbacks/20261231084500_bat_archive_append_watch_down.sql
DO $$ BEGIN
  ASSERT (SELECT d FROM public.was) = pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure), 'the undo restores the heartbeat';
  ASSERT to_regprocedure('public.bat_archive_append_watch()') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job), 'the undo removes the watch';
END $$;
\echo bat_archive_append_watch: ok
