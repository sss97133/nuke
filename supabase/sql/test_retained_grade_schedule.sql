-- Contract for 20261231005854_retained_grade_every_2_min (empty disposable PG17, dm_refinement_* only). No vehicle data.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.job_registry') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  'INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid';
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS 'DELETE FROM cron.job WHERE jobname = $1 RETURNING true';
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
  'UPDATE cron.job SET schedule = coalesce($2, cron.job.schedule) WHERE jobid = $1';
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text, max_runtime_ms int, max_runs_per_hour int, max_failure_rate numeric,
  failure_window interval, max_daily_db_share numeric, failure_is_signal boolean, min_runs_for_rate int);
CREATE FUNCTION public.job_registry_set_budget(text, integer, integer, numeric, interval, numeric, text, text, boolean, integer)
  RETURNS public.job_registry LANGUAGE sql AS
  'UPDATE public.job_registry SET max_runtime_ms = $2, max_runs_per_hour = $3, max_daily_db_share = $6 WHERE jobname = $1 RETURNING *';
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
  RETURNS public.job_registry LANGUAGE sql AS
  'INSERT INTO public.job_registry VALUES ($1, $2, $4, $5, $6, $7, $8, $11, $12) RETURNING *';
INSERT INTO cron.job (jobname, schedule, command) VALUES
  ('retained-projection-grade', '*/6 * * * *', 'CALL public.retained_projection_grade_tick()'), ('another-job', '*/6 * * * *', 'SELECT 1');
INSERT INTO public.job_registry VALUES ('retained-projection-grade', 'owner', 12000, 15, 0.06, '6 hours', 0.03, false, 3);

\ir ../migrations/20261231005854_retained_grade_every_2_min.sql
DO $$
-- both jobs, their budgets, and nothing else
BEGIN
  IF (SELECT schedule FROM cron.job WHERE jobname = 'retained-projection-grade') <> '*/2 0-17,23 * * *'
     OR (SELECT schedule FROM cron.job WHERE jobname = 'retained-projection-grade-evening') <> '*/6 18-22 * * *'
     OR (SELECT count(DISTINCT command) FROM cron.job WHERE jobname LIKE 'retained-projection-grade%') <> 1
     OR (SELECT schedule FROM cron.job WHERE jobname = 'another-job') <> '*/6 * * * *' THEN RAISE EXCEPTION 'FAIL schedule'; END IF;
  IF EXISTS (SELECT 1 FROM cron.job j LEFT JOIN public.job_registry g USING (jobname)
              WHERE j.jobname LIKE 'retained-projection-grade%' AND g.max_runs_per_hour IS DISTINCT FROM
                    CASE j.jobname WHEN 'retained-projection-grade' THEN 45 ELSE 15 END) THEN RAISE EXCEPTION 'FAIL budgets'; END IF;
  RAISE NOTICE 'PASS every 2 minutes 23:00 to 18:00 UTC, every 6 in the evening, one command, both registered';
END $$;

\ir ../rollbacks/20261231005854_retained_grade_every_2_min_down.sql
DO $$ BEGIN
  IF (SELECT string_agg(jobname || ' ' || schedule, ',' ORDER BY jobname) FROM cron.job) <> 'another-job */6 * * * *,retained-projection-grade */6 * * * *'
     OR (SELECT max_runs_per_hour FROM public.job_registry WHERE jobname = 'retained-projection-grade') <> 15 THEN RAISE EXCEPTION 'FAIL undo'; END IF;
  RAISE NOTICE 'PASS the undo restores one job every 6 minutes';
END $$;
