-- recycle_api_backends must take the pool at every 5-minute run and must not wait when there is nothing old to close.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon NOLOGIN; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TABLE IF NOT EXISTS public.job_registry (jobname text PRIMARY KEY, max_runs_per_hour integer, max_failure_rate numeric,
  failure_window interval, failure_is_signal boolean, min_runs_for_rate integer);
\ir ../migrations/20261223210000_recycle_api_pool_before_memory_runs_out.sql
DO $$
DECLARE t timestamptz := clock_timestamp(); d text;
BEGIN
  IF public.recycle_api_backends() <> 0 THEN RAISE EXCEPTION 'closed something with no API pool present'; END IF;
  IF clock_timestamp() - t > interval '900 milliseconds' THEN RAISE EXCEPTION 'waited although nothing was old'; END IF;
  SELECT pg_get_function_arguments('public.recycle_api_backends(interval)'::regprocedure) INTO d;
  IF d !~ '00:04:00' THEN RAISE EXCEPTION 'default age must stay under the 5-minute cadence, got %', d; END IF;
  IF has_function_privilege('anon', 'public.recycle_api_backends(interval)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.recycle_api_backends(interval)', 'EXECUTE')
     OR has_function_privilege('service_role', 'public.recycle_api_backends(interval)', 'EXECUTE') THEN
    RAISE EXCEPTION 'API roles must not be able to close connections';
  END IF;
END $$;
SELECT 'recycle_api_backends ok' AS result;
