-- Shared by test_library_place_names.sql and test_library_career_map_days.sql: the tables the career map reads, the real map
-- migration, and the career view, in an empty disposable PG17 database. The caller makes the API roles and pg_temp.k(). No people, no photos.
-- Live shapes (prod, 2026-12-30), the columns the map and the names touch. Supabase grants new tables to every role by default.
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.uid', true), '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb, description text);
CREATE TABLE public.library_inventory (user_id uuid NOT NULL, asset_local_id text DEFAULT gen_random_uuid()::text, creation_date timestamptz,
  is_screenshot boolean NOT NULL DEFAULT false, has_location boolean NOT NULL DEFAULT true, loc_lat_coarse numeric, loc_lon_coarse numeric,
  inventory_run_id uuid, last_seen_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (user_id, asset_local_id));
CREATE TABLE public.organizations (id uuid PRIMARY KEY, name text, latitude numeric, longitude numeric);
CREATE TABLE public.organization_contributors (organization_id uuid, user_id uuid, role text, start_date date, status text);
CREATE TABLE public.organization_locations (id uuid PRIMARY KEY, organization_id uuid, latitude numeric, longitude numeric);
CREATE TABLE public.known_places (id uuid PRIMARY KEY, name text, place_type text, latitude double precision, longitude double precision, metadata jsonb);
CREATE TABLE public.user_sites (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, name text, lat double precision, lon double precision, created_at timestamptz DEFAULT now());
CREATE TABLE public.city_geocode_lookup (city text, state text, latitude numeric, longitude numeric, sample_size integer);
CREATE TABLE public.pipeline_registry (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text,
  owned_by text NOT NULL, description text NOT NULL, valid_values text[], do_not_write_directly boolean, write_via text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), UNIQUE (table_name, column_name));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
-- As pg_cron 1.6: a name that is scheduled already takes the new schedule and command and keeps its id.
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
-- As live: a job is registered once and its row stays. Registering it again is an error; what changes is its budget, and only on a registered job.
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text NOT NULL, purpose text NOT NULL, max_runtime_ms integer NOT NULL, max_runs_per_hour integer NOT NULL,
  max_failure_rate numeric NOT NULL, failure_window interval NOT NULL, max_daily_db_share numeric NOT NULL, budget_basis text NOT NULL, budget_set_by text NOT NULL,
  failure_is_signal boolean NOT NULL, min_runs_for_rate integer NOT NULL, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS public.job_registry LANGUAGE sql AS $$
  INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour, p_max_failure_rate, p_failure_window,
    p_max_daily_db_share, p_budget_basis, p_actor, p_failure_is_signal, p_min_runs_for_rate, p_defined_in) RETURNING * $$;
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL,
  p_min_runs_for_rate integer DEFAULT NULL) RETURNS public.job_registry LANGUAGE plpgsql AS $$
DECLARE v_row public.job_registry;
BEGIN
  UPDATE public.job_registry g SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour, max_failure_rate = p_max_failure_rate,
    failure_window = p_failure_window, max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis, budget_set_by = p_actor,
    failure_is_signal = coalesce(p_failure_is_signal, g.failure_is_signal), min_runs_for_rate = coalesce(p_min_runs_for_rate, g.min_runs_for_rate)
   WHERE g.jobname = p_jobname RETURNING * INTO v_row;
  IF v_row.jobname IS NULL THEN RAISE EXCEPTION 'job % is not registered', p_jobname USING ERRCODE = 'P0002'; END IF;
  RETURN v_row;
END $$;
ALTER TABLE public.library_inventory ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.library_inventory FOR SELECT TO authenticated USING (user_id = auth.uid());

\ir ../../migrations/20261222040000_library_career_map_v1.sql

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
INSERT INTO public.vehicles VALUES (pg_temp.k(100));
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id),
  session_date date NOT NULL, evidence jsonb DEFAULT '{}'::jsonb, place_id uuid REFERENCES public.library_places (place_id) ON DELETE SET NULL);
ALTER TABLE public.work_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.work_sessions FOR SELECT USING (auth.uid() = user_id);
\ir ../../migrations/20261230030000_library_career_work_own_rows.sql
REVOKE ALL ON public.v_library_career_work FROM PUBLIC, anon;
