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
\ir cron_job_register.sql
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
