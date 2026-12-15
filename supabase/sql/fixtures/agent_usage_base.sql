-- Shared by test_agent_usage.sql and test_api_usage_per_call.sql: three people, the API roles, and the tables those two
-- migrations read, in an empty disposable PG17 database. Synthetic; never production.
SET statement_timeout = '60s';
SET lock_timeout = '3s';
SET client_min_messages = warning;

CREATE SCHEMA auth;
CREATE SCHEMA cron;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.auth_uid', true), '')::uuid $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','dm_contract_deployer'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA auth, cron, public TO anon, authenticated, service_role, dm_contract_deployer;
GRANT CREATE ON SCHEMA public, cron TO dm_contract_deployer;
GRANT SELECT, REFERENCES ON auth.users TO dm_contract_deployer;
-- 1: an administrator whose Mac reads photos on their own Claude plan. 2: a person. 3: a person with nothing.
INSERT INTO auth.users (id) SELECT ('20000000-0000-4000-8000-00000000000' || n)::uuid FROM generate_series(1, 3) n;

-- Production's deploy role owns the tables and is not a superuser; Supabase grants the API roles everything by default.
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
SET ROLE dm_contract_deployer;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;
CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- Only the columns the migration reads, with production's types (pg_attribute, 2026-12-15).
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(job text, sched text, cmd text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES (job, sched, cmd)
     ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command RETURNING jobid $$;  -- as pg_cron does
CREATE FUNCTION cron.unschedule(p_name text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = p_name RETURNING true $$;
CREATE TABLE public.admin_users (id uuid DEFAULT gen_random_uuid(), user_id uuid NOT NULL, is_active boolean);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, deleted_at timestamptz, user_id uuid,
  merged_into_vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.vehicle_live_metrics (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), updated_at timestamptz);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE RESTRICT, is_sensitive boolean, ai_scan_metadata jsonb);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), agent_model text,
  submitted_by_user_id uuid REFERENCES auth.users (id), extraction_method text, is_superseded boolean, observer_raw jsonb,
  structured_data jsonb, source_observation_id uuid REFERENCES public.vehicle_observations (id), ingested_at timestamptz DEFAULT now());
CREATE TABLE public.image_pipeline_stages (stage text PRIMARY KEY);
INSERT INTO public.image_pipeline_stages VALUES ('classifier'), ('deep_reading'), ('keyed_values'), ('exif');
CREATE TABLE public.image_stage_receipts (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  image_id uuid NOT NULL REFERENCES public.vehicle_images (id) ON DELETE CASCADE, stage text NOT NULL REFERENCES public.image_pipeline_stages,
  outcome text NOT NULL, error_class text, observed_at timestamptz NOT NULL DEFAULT now(), detail jsonb NOT NULL DEFAULT '{}');
CREATE TABLE public.agent_registrations (id text PRIMARY KEY, name text NOT NULL, status text NOT NULL, last_seen_at timestamptz);
CREATE TABLE public.api_keys (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid REFERENCES auth.users (id) ON DELETE CASCADE,
  name text NOT NULL, key_hash text, key_prefix text NOT NULL, scopes text[], is_active boolean DEFAULT true, last_used_at timestamptz,
  expires_at timestamptz, created_at timestamptz DEFAULT now(), agent_registration_id text);
CREATE TABLE public.api_usage_logs (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE, api_key_id uuid REFERENCES public.api_keys (id) ON DELETE SET NULL,
  resource text NOT NULL, action text NOT NULL, resource_id text, response_status integer, response_time_ms integer, "timestamp" timestamptz DEFAULT now());
CREATE TABLE public.oauth_clients (client_id text PRIMARY KEY, client_name text NOT NULL);
CREATE TABLE public.oauth_login_sessions (session_id text PRIMARY KEY, client_id text NOT NULL, redirect_uri text NOT NULL, scope text,
  completed_at timestamptz, user_id uuid, access_key_id uuid REFERENCES public.api_keys (id), refresh_token_hash text,
  refresh_expires_at timestamptz, revoked_at timestamptz, prev_refresh_token_hash text, prev_refresh_rotated_at timestamptz);
CREATE TABLE public.user_external_profiles (user_id uuid NOT NULL, platform text NOT NULL, username text, verified boolean, created_at timestamptz);
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, name text);
CREATE TABLE public.organization_contributors (organization_id uuid NOT NULL, user_id uuid, role text NOT NULL, status text, created_at timestamptz);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE, user_id uuid NOT NULL, role text NOT NULL, is_active boolean,
  created_at timestamptz, granted_at timestamptz, expires_at timestamptz, revoked_at timestamptz);
CREATE TABLE public.user_sites (id uuid PRIMARY KEY, user_id uuid NOT NULL, name text, lat double precision NOT NULL, lon double precision NOT NULL,
  radius_m integer NOT NULL, confirmed_at timestamptz, created_at timestamptz);
CREATE TABLE public.platform_credentials (id uuid PRIMARY KEY, user_id uuid NOT NULL, platform text NOT NULL, session_expires_at timestamptz,
  status text, validation_error text, created_at timestamptz);
ALTER TABLE public.api_keys ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.api_keys FOR SELECT USING ((SELECT auth.uid()) = user_id);
ALTER TABLE public.api_usage_logs ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.api_usage_logs FOR SELECT USING (auth.uid() = user_id);
ALTER TABLE public.oauth_login_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.oauth_clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_external_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_registrations ENABLE ROW LEVEL SECURITY;
\ir ../../migrations/20260611211000_v_user_connections.sql
SELECT pg_temp.ok('the fixture builds the view production runs: ' || md5(pg_get_viewdef('public.v_user_connections'::regclass)),
  md5(pg_get_viewdef('public.v_user_connections'::regclass)) = 'd7cc43c7b1349a81c2d6c670462e09a2');
