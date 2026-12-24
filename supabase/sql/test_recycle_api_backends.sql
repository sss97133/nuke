-- recycle_api_backends must take the pool about every 2 minutes and must not wait when there is nothing old to close.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon NOLOGIN; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TABLE IF NOT EXISTS public.job_registry (jobname text PRIMARY KEY, max_runs_per_hour integer, max_failure_rate numeric,
  failure_window interval, failure_is_signal boolean, min_runs_for_rate integer,
  max_runtime_ms integer, max_daily_db_share numeric, budget_basis text);
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE IF NOT EXISTS cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text);
CREATE OR REPLACE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $f$ UPDATE cron.job j SET schedule = coalesce($2, j.schedule) WHERE j.jobid = $1 $f$;
CREATE OR REPLACE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL) RETURNS public.job_registry LANGUAGE sql AS
  $f$ UPDATE public.job_registry SET max_runtime_ms = $2, max_runs_per_hour = $3, max_daily_db_share = $6, budget_basis = $7
      WHERE jobname = $1 RETURNING * $f$;
INSERT INTO public.job_registry(jobname, max_runs_per_hour) VALUES ('recycle-api-backends', 18);
INSERT INTO cron.job VALUES (735, 'recycle-api-backends', '4-59/5 * * * *'), (736, 'another-job', '4-59/5 * * * *');
\ir ../migrations/20261223210000_recycle_api_pool_before_memory_runs_out.sql
CREATE TEMP TABLE before_body AS SELECT md5(prosrc) AS m FROM pg_proc WHERE oid = 'public.recycle_api_backends(interval)'::regprocedure;
\ir ../migrations/20261225005000_recycle_api_pool_every_two_minutes.sql
\ir ../rollbacks/20261225005000_recycle_api_pool_every_two_minutes_down.sql
DO $$ BEGIN
  IF (SELECT schedule FROM cron.job WHERE jobid = 735) <> '4-59/5 * * * *'
     OR (SELECT max_runs_per_hour FROM public.job_registry WHERE jobname = 'recycle-api-backends') <> 18
     OR pg_get_function_arguments('public.recycle_api_backends(interval)'::regprocedure) !~ '00:04:00' THEN
    RAISE EXCEPTION 'the undo does not restore the 5-minute recycle';
  END IF;
END $$;
\ir ../migrations/20261225005000_recycle_api_pool_every_two_minutes.sql
\ir ../migrations/20261225005000_recycle_api_pool_every_two_minutes.sql
DO $$ BEGIN
  IF (SELECT m FROM before_body) <> (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.recycle_api_backends(interval)'::regprocedure) THEN
    RAISE EXCEPTION 'the function body changed; only its default should'; END IF;
  IF (SELECT schedule FROM cron.job WHERE jobid = 735) <> '* * * * *' THEN RAISE EXCEPTION 'not looked at every minute'; END IF;
  IF (SELECT schedule FROM cron.job WHERE jobid = 736) <> '4-59/5 * * * *' THEN RAISE EXCEPTION 'another job was rescheduled'; END IF;
  IF (SELECT max_runs_per_hour FROM public.job_registry WHERE jobname = 'recycle-api-backends') < 60 THEN
    RAISE EXCEPTION 'the governor would pause a job that runs 60 times an hour'; END IF;
END $$;
DO $$
DECLARE t timestamptz := clock_timestamp(); d text;
BEGIN
  IF public.recycle_api_backends() <> 0 THEN RAISE EXCEPTION 'closed something with no API pool present'; END IF;
  IF clock_timestamp() - t > interval '900 milliseconds' THEN RAISE EXCEPTION 'waited although nothing was old'; END IF;
  SELECT pg_get_function_arguments('public.recycle_api_backends(interval)'::regprocedure) INTO d;
  IF d !~ '00:01:30' THEN RAISE EXCEPTION 'default age must stay under two 1-minute looks, got %', d; END IF;
  IF has_function_privilege('anon', 'public.recycle_api_backends(interval)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.recycle_api_backends(interval)', 'EXECUTE')
     OR has_function_privilege('service_role', 'public.recycle_api_backends(interval)', 'EXECUTE') THEN
    RAISE EXCEPTION 'API roles must not be able to close connections';
  END IF;
END $$;
SELECT 'recycle_api_backends ok' AS result;
