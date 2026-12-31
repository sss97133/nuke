-- Contract of 20261231005849_ebay_revisit_watch, on an empty disposable database.
--   psql -v ON_ERROR_STOP=1 -f supabase/sql/test_ebay_revisit_watch.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.system_state') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.system_state (key text PRIMARY KEY, value jsonb, updated_at timestamptz);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c)
  ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(n text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = n RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, failure_is_signal boolean);
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
RETURNS public.job_registry LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES ($1, $11) RETURNING * $$;

\ir ../migrations/20261231005849_ebay_revisit_watch.sql
\ir ../migrations/20261231005849_ebay_revisit_watch.sql

CREATE FUNCTION public.says(v jsonb) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  IF v IS NOT NULL THEN UPDATE public.system_state SET value = v; END IF;
  PERFORM public.ebay_revisit_watch(); RETURN 'passed';
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM; END $$;
DO $$
DECLARE n timestamptz := now(); m text;
BEGIN
  ASSERT (SELECT count(*) FROM cron.job) = 1 AND (SELECT failure_is_signal FROM public.job_registry), 'one job, registered';
  ASSERT NOT has_function_privilege('anon', 'public.ebay_revisit_watch()', 'execute'), 'closed to the public';
  ASSERT public.says(NULL) = 'passed', 'quiet for 26 hours after the migration';
  ASSERT public.says(jsonb_build_object('at', n, 'calls', 151, 'ended', 140, 'errors', 3)) = 'passed', 'a few refusals are normal';
  ASSERT public.says(jsonb_build_object('at', n, 'calls', 151, 'ended', 0, 'errors', 0)) = 'passed', 'nothing to close is not a fault';
  m := public.says(jsonb_build_object('at', n, 'calls', 151, 'ended', 0, 'errors', 150, 'first_error', 'item response mismatch'));
  ASSERT m LIKE '%150 of 151 calls failed%item response mismatch', 'every answer refused: ' || m;
  m := public.says(jsonb_build_object('at', n, 'calls', 1, 'ended', 0, 'errors', 0, 'stopped', 'quota'));
  ASSERT m LIKE '%asked for no ad%stopped: quota', 'stopped after asking only for the allowance: ' || m;
  ASSERT public.says(jsonb_build_object('at', n, 'calls', 0, 'errors', 0)) LIKE '%asked for no ad%', 'no call at all';
  ASSERT public.says(jsonb_build_object('at', n, 'calls', 2, 'ended', 0, 'errors', 0)) = 'passed', 'one ad asked';
  ASSERT public.says(jsonb_build_object('at', n - interval '27 hours', 'calls', 151, 'ended', 9, 'errors', 0)) LIKE '%silent%', 'silent for a day';
END $$;
\ir ../rollbacks/20261231005849_ebay_revisit_watch_down.sql
DO $$ BEGIN
  ASSERT to_regprocedure('public.ebay_revisit_watch()') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job), 'undone';
END $$;
