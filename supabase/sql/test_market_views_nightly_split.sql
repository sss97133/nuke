-- Contract for 20261230235500_market_views_nightly_split in a fresh dm_refinement_* database: three views refresh one
-- transaction each, mv_market_pulse has its own job at the same 120 s, and its second run of the night refreshes only when the
-- first did not succeed. The scheduled commands themselves are run here.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regnamespace('cron') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;

-- The four views over one counter, so a view shows which refresh it last had.
CREATE TABLE public.tick (n integer);
INSERT INTO public.tick VALUES (0);
CREATE MATERIALIZED VIEW public.marketplace_metro_pulse AS SELECT 1 AS id, n FROM public.tick;
CREATE MATERIALIZED VIEW public.marketplace_velocity AS SELECT 1 AS id, n FROM public.tick;
CREATE MATERIALIZED VIEW public.mv_market_position AS SELECT 1 AS id, n FROM public.tick;
CREATE MATERIALIZED VIEW public.mv_market_pulse AS SELECT 1 AS id, n FROM public.tick;
CREATE UNIQUE INDEX ON public.marketplace_metro_pulse (id);
CREATE UNIQUE INDEX ON public.marketplace_velocity (id);
CREATE UNIQUE INDEX ON public.mv_market_position (id);
CREATE UNIQUE INDEX ON public.mv_market_pulse (id);

-- pg_cron and the job registry, the parts the migration and the command touch.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint GENERATED ALWAYS AS IDENTITY, jobname text UNIQUE, schedule text, command text);
CREATE TABLE cron.job_run_details (jobid bigint, runid bigint GENERATED ALWAYS AS IDENTITY, status text, start_time timestamptz);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, database text DEFAULT NULL, username text DEFAULT NULL,
  command text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ UPDATE cron.job j SET command = coalesce($5, j.command), schedule = coalesce($2, j.schedule) WHERE j.jobid = $1 $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer, max_runs_per_hour integer, max_failure_rate numeric);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.job_registry VALUES ($1, $4, $5, $6) $$;
SELECT cron.schedule('refresh-market-views-nightly', '13 3 * * *', $c$SET statement_timeout = '120s';
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_metro_pulse;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_velocity;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_pulse;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_position;$c$);
SELECT command AS cmd0 FROM cron.job \gset

\ir ../migrations/20261230235500_market_views_nightly_split.sql
SELECT string_agg(jobname || schedule || command, '|' ORDER BY jobname) AS jobs1 FROM cron.job \gset
\ir ../migrations/20261230235500_market_views_nightly_split.sql
SELECT pg_temp.ok('a second apply changes no job', string_agg(jobname || schedule || command, '|' ORDER BY jobname) = :'jobs1') FROM cron.job;
SELECT pg_temp.ok('no statement gets more than 120 s', bool_and(command LIKE 'SET statement_timeout = ''120s'';%'
  AND length(command) - length(replace(command, 'statement_timeout', '')) = length('statement_timeout'))) FROM cron.job;
SELECT pg_temp.ok('the pulse job has two runs a night and a budget that covers one', j.schedule = '18 3,4 * * *'
    AND r.max_runtime_ms BETWEEN 120000 AND 140000 AND r.max_runs_per_hour >= 1 AND r.max_failure_rate = 0.5)
  FROM cron.job j JOIN public.job_registry r USING (jobname) WHERE j.jobname = 'refresh-market-pulse-nightly';

SELECT command AS nightly FROM cron.job WHERE jobname = 'refresh-market-views-nightly' \gset
SELECT command AS pulse, jobid AS pulse_id FROM cron.job WHERE jobname = 'refresh-market-pulse-nightly' \gset

-- The nightly job: three views, and a failure in the last keeps the two before it.
UPDATE public.tick SET n = 1;
SELECT :'nightly' \gexec
SELECT pg_temp.ok('three views, not the fourth', (SELECT n FROM public.marketplace_metro_pulse) = 1
  AND (SELECT n FROM public.mv_market_position) = 1 AND (SELECT n FROM public.marketplace_velocity) = 1
  AND (SELECT n FROM public.mv_market_pulse) = 0);
UPDATE public.tick SET n = 2;
ALTER MATERIALIZED VIEW public.marketplace_velocity RENAME TO velocity_away;
\set ON_ERROR_STOP off
SELECT :'nightly' \gexec
\set ON_ERROR_STOP on
ALTER MATERIALIZED VIEW public.velocity_away RENAME TO marketplace_velocity;
SELECT pg_temp.ok('a failed view leaves the finished ones finished', (SELECT n FROM public.marketplace_metro_pulse) = 2
  AND (SELECT n FROM public.mv_market_position) = 2 AND (SELECT n FROM public.marketplace_velocity) = 1);

-- The pulse job. Yesterday's success does not count, nor does a failure tonight, nor this run itself.
INSERT INTO cron.job_run_details (jobid, status, start_time) VALUES
  (:pulse_id, 'succeeded', now() - interval '25 hours'), (:pulse_id, 'failed', now()), (:pulse_id, 'running', now());
SELECT :'pulse' \gexec
SELECT pg_temp.ok('after a failed first run the second one refreshes', (SELECT n FROM public.mv_market_pulse) = 2);
UPDATE public.tick SET n = 3;
INSERT INTO cron.job_run_details (jobid, status, start_time) VALUES (:pulse_id, 'succeeded', now());
SELECT :'pulse' \gexec
SELECT pg_temp.ok('after a good first run the second one does nothing', (SELECT n FROM public.mv_market_pulse) = 2);

RESET statement_timeout;
RESET lock_timeout;
\ir ../rollbacks/20261230235500_market_views_nightly_split_down.sql
\ir ../rollbacks/20261230235500_market_views_nightly_split_down.sql
SELECT pg_temp.ok('the rollback leaves the one job there was', count(*) = 1 AND bool_and(command = :'cmd0' AND schedule = '13 3 * * *')) FROM cron.job;
