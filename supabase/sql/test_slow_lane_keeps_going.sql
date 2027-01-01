-- Disposable PG17: scripts/ci/run-db-contracts.sh test_slow_lane_keeps_going.sql
-- Proves 20270101223907 by running the stored cron command against a stand-in lane: a run does many stages, each begin() and run() in its own
-- transaction, and it stops at an empty lane, after a caught error and when its time is up, never calling run() without a begin().
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF; END LOOP; END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text, command text);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  'UPDATE cron.job j SET schedule = coalesce($2, j.schedule), command = coalesce($3, j.command) WHERE jobid = $1';
INSERT INTO cron.job VALUES (1, 'model-fold-slow', '*/3 * * * *',
  'SET client_min_messages = error; SET statement_timeout = ''40s''; SET lock_timeout = ''5s''; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();');
CREATE TABLE public.budget (share numeric, runtime int);
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL)
  RETURNS void LANGUAGE sql AS 'INSERT INTO public.budget VALUES ($6, $2)';
-- The stand-in lane: so many stages wait; begin() marks one in flight, run() folds it, and the stage numbered bad raises the flag.
CREATE TABLE public.lane (waiting int, inflight boolean, bad int);
CREATE TABLE public.seen (n int GENERATED ALWAYS AS IDENTITY, step text, tx xid8);
CREATE FUNCTION public.model_fold_slow_begin() RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.seen (step, tx) VALUES ('begin', pg_current_xact_id());
  UPDATE public.lane SET inflight = true WHERE waiting > 0;
  RETURN CASE WHEN FOUND THEN '{"vehicle": "x"}' ELSE '{"idle": true}' END::jsonb;
END $$;
CREATE FUNCTION public.model_fold_slow_run() RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l public.lane;
BEGIN
  SELECT * INTO l FROM public.lane;
  ASSERT l.inflight, 'run() without a begin()';
  INSERT INTO public.seen (step, tx) VALUES ('run', pg_current_xact_id());
  IF l.waiting = l.bad THEN PERFORM set_config('gb15.fold_session_tainted', '1', false); END IF;
  UPDATE public.lane SET waiting = waiting - 1, inflight = false;
  RETURN '{}';
END $$;
\ir ../migrations/20270101223907_slow_lane_keeps_going.sql
\ir ../migrations/20270101223907_slow_lane_keeps_going.sql
DO $$ BEGIN ASSERT (SELECT array_agg(share) FROM public.budget) = '{0.14}', 'the budget is restated once'; END $$;
SELECT command FROM cron.job \gset

-- Nine stages: nine pairs, one begin() that finds nothing, and no two steps in one transaction.
INSERT INTO public.lane VALUES (9, false, NULL);
:command
DO $$ BEGIN ASSERT (SELECT waiting FROM public.lane) = 0 AND (SELECT count(*) FROM public.seen) = 19 AND (SELECT count(DISTINCT tx) FROM public.seen) = 19
  AND (SELECT bool_and(step = CASE WHEN n % 2 = 1 THEN 'begin' ELSE 'run' END) FROM public.seen), (SELECT string_agg(step, ',' ORDER BY n) FROM public.seen); END $$;

-- The third stage raises the flag: nothing is called after it in this session.
TRUNCATE public.seen RESTART IDENTITY; UPDATE public.lane SET waiting = 9, bad = 7;
:command
DO $$ BEGIN ASSERT (SELECT waiting FROM public.lane) = 6 AND (SELECT count(*) FROM public.seen) = 6, 'stops after a caught error'; END $$;

-- Time up, and a session that never started a run.
SELECT set_config('gb15.fold_session_tainted', '', false), set_config('nuke.slow_lane_go', '1', false), set_config('nuke.slow_lane_until', (extract(epoch FROM clock_timestamp()) - 1)::text, false);
DO $$ BEGIN ASSERT NOT public.model_fold_slow_may_go(), 'time is up'; END $$;
SELECT set_config('nuke.slow_lane_until', '', false);
DO $$ BEGIN ASSERT public.model_fold_slow_may_go() IS FALSE, 'no run was started'; END $$;

-- A command somebody else changed is left alone.
UPDATE cron.job SET command = 'SELECT 1';
\set ON_ERROR_STOP off
\ir ../migrations/20270101223907_slow_lane_keeps_going.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT (SELECT command FROM cron.job) = 'SELECT 1', 'left alone'; END $$;
\ir ../rollbacks/20270101223907_slow_lane_keeps_going_down.sql
DO $$ BEGIN ASSERT (SELECT command FROM cron.job) LIKE '%40s%begin(); COMMIT; SELECT public.model_fold_slow_run();' AND to_regprocedure('public.model_fold_slow_may_go()') IS NULL, 'the undo'; END $$;
