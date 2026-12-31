\set ON_ERROR_STOP on
-- Contract for 20261231120000_mecum_results_job: the job is scheduled and registered once, its undo takes it away, and the count of lots held as
-- two cars tells a corrected lot from one the house gave to another car.
DO $$ BEGIN IF current_database() !~ '^(dm_refinement_|dm_ci_)' THEN RAISE EXCEPTION 'disposable database required'; END IF; END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint GENERATED ALWAYS AS IDENTITY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(j bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = j RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text, purpose text, max_runtime_ms integer, max_runs_per_hour integer);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour) $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3, closed_at timestamptz, closed_reason text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.import_queue (listing_url text UNIQUE, extractor_version text, vehicle_id uuid REFERENCES public.vehicles(id));

\ir ../migrations/20261231120000_mecum_results_job.sql
\ir ../migrations/20261231120000_mecum_results_job.sql

DO $$
DECLARE c text; n bigint; o bigint;
BEGIN
  SELECT command INTO STRICT c FROM cron.job WHERE jobname = 'mecum-results' AND schedule = '1-59/15 * * * *';
  IF c NOT LIKE '%"action": "queue_results", "days": 3%' OR c NOT LIKE '%/functions/v1/extract-mecum%' THEN RAISE EXCEPTION 'the job does not ask for results: %', c; END IF;
  IF (SELECT max_runs_per_hour FROM public.job_registry WHERE jobname = 'mecum-results') < 4 THEN RAISE EXCEPTION 'the budget is under the schedule'; END IF;

  INSERT INTO public.vehicles VALUES ('00000000-0000-0000-0000-000000000001', 'Ford'), ('00000000-0000-0000-0000-000000000002', 'ford'), ('00000000-0000-0000-0000-000000000003', 'Jet'),
    ('00000000-0000-0000-0000-000000000004', 'Cadillac'), ('00000000-0000-0000-0000-000000000005', 'Honda');
  INSERT INTO public.vehicles VALUES ('00000000-0000-0000-0000-000000000006', 'Honda', now(), NULL), ('00000000-0000-0000-0000-000000000007', 'Honda', NULL, '00000000-0000-0000-0000-000000000005');
  INSERT INTO public.import_queue VALUES
    ('https://www.mecum.com/lots/1/1977-ford/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000001'), ('https://www.mecum.com/lots/1/1974-ford/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000002'), -- corrected
    ('https://www.mecum.com/lots/2/jet/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000003'), ('https://www.mecum.com/lots/2/escalade/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000004'), -- another car
    ('https://www.mecum.com/lots/3/honda/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000005'), ('https://www.mecum.com/lots/3/honda-z50/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000005'), -- one car, two addresses
    ('https://www.mecum.com/lots/3/deleted/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000006'), ('https://www.mecum.com/lots/3/merged/', 'mecum-upcoming:1', '00000000-0000-0000-0000-000000000007'),
    ('https://www.mecum.com/lots/4/no-car/', 'mecum-upcoming:1', NULL), ('https://www.mecum.com/lots/1/other-list/', 'mecum-targets:1', '00000000-0000-0000-0000-000000000005');
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'one-mecum-lot-is-one-car') INTO n, o;
  IF (n, o) IS DISTINCT FROM (1::bigint, 4::bigint) THEN RAISE EXCEPTION 'lots held as two cars: % of %', n, o; END IF;
END $$;

\ir ../rollbacks/20261231120000_mecum_results_job_down.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM cron.job) OR EXISTS (SELECT 1 FROM public.job_registry) OR EXISTS (SELECT 1 FROM public.done_checks WHERE closed_at IS NULL) THEN RAISE EXCEPTION 'the undo left something'; END IF;
END $$;
SELECT 'ok: mecum results job' AS contract;
