-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_agent_submissions_staging.sql
-- Contract for 20261217163000_agent_submissions_staging_server_trust.sql: an outside submission stages with the server's
-- source and confidence whatever the writer sent, keeps the caller's values only as its claim, is capped per submitter
-- per day from the rule row, never changes after it lands, and is readable by its own submitter only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
SET client_min_messages = warning;

CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.auth_uid', true), '')::uuid $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','dm_contract_deployer'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role, dm_contract_deployer;
GRANT CREATE ON SCHEMA public TO dm_contract_deployer;
GRANT SELECT, REFERENCES ON auth.users TO dm_contract_deployer;
INSERT INTO auth.users (id) SELECT ('20000000-0000-4000-8000-00000000000' || n)::uuid FROM generate_series(1, 3) n;
-- Supabase grants the API roles everything by default; the migration must take that back itself.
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

-- Only the columns the migration reads, with production's types (information_schema, 2026-12-17).
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text NOT NULL UNIQUE, display_name text NOT NULL,
  category text NOT NULL, base_trust_score numeric);
CREATE TABLE public.api_keys (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid REFERENCES auth.users (id), name text NOT NULL,
  key_hash text NOT NULL, key_prefix text NOT NULL, scopes text[], is_active boolean DEFAULT true);
CREATE TABLE public.edge_function_caller_caps (function_name text PRIMARY KEY, calls_per_user_per_day integer NOT NULL CHECK (calls_per_user_per_day > 0),
  basis text NOT NULL CHECK (length(basis) > 20), measured_from timestamptz NOT NULL, measured_to timestamptz NOT NULL, set_at timestamptz NOT NULL DEFAULT now(),
  CHECK (measured_to > measured_from));
INSERT INTO public.vehicles VALUES (pg_temp.u(100), true, NULL);
INSERT INTO public.observation_sources (id, slug, display_name, category, base_trust_score) VALUES
  (pg_temp.u(200), 'user-input', 'User input', 'owner', 0.50),
  (pg_temp.u(201), 'bat', 'Bring a Trailer', 'auction', 0.95);
INSERT INTO public.api_keys (id, user_id, name, key_hash, key_prefix, scopes) VALUES
  (pg_temp.u(300), NULL, 'a self-registered agent', 'h300', 'abcd1234', '{read,stage_write}');

\ir ../migrations/20261217163000_agent_submissions_staging_server_trust.sql
SELECT pg_temp.ok('the cap rule row is there', (SELECT calls_per_user_per_day = 200 FROM public.edge_function_caller_caps WHERE function_name = 'api-v1-observations'));

-- 1. The API's service role stages a person's submission that claims BaT trust at 0.99: the server's source and trust win.
RESET ROLE; SET ROLE service_role;
INSERT INTO public.agent_submissions_staging (vehicle_id, source_id, kind, structured_data, confidence_score, submitted_by_user_id,
  review_status, reviewed_by, promoted_observation_id)
VALUES (pg_temp.u(100), pg_temp.u(201), 'specification', '{"engine":"3.6"}', 0.99, pg_temp.u(1), 'accepted', 'me', pg_temp.u(9));
SELECT pg_temp.ok('the server sets source and confidence; the caller''s are its claim; it starts pending',
  (SELECT source_id = pg_temp.u(200) AND confidence_score = 0.50 AND claimed_source_id = pg_temp.u(201) AND claimed_confidence = 0.99
      AND trust_basis = 'observation_sources.base_trust_score:user-input' AND review_status = 'pending' AND reviewed_by IS NULL
      AND promoted_observation_id IS NULL
     FROM public.agent_submissions_staging WHERE submitted_by_user_id = pg_temp.u(1)));

-- 2. A key with no user stages too, under the key's own identity.
INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, api_key_id, vehicle_hints)
VALUES (pg_temp.u(201), 'sighting', '{"seen":"Las Vegas"}', 1, pg_temp.u(300), '{"vin":"WP0ZZZ99ZTS392124"}');
SELECT pg_temp.ok('a key-only submission is the server''s trust as well',
  (SELECT confidence_score = 0.50 AND claimed_confidence = 1 FROM public.agent_submissions_staging WHERE api_key_id = pg_temp.u(300)));

-- 3. Negative: no submitter, empty data, a bad status, an unknown vehicle.
SELECT pg_temp.ok('no submitter is refused', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score)
  VALUES ('20000000-0000-4000-8000-000000000201', 'comment', '{"a":1}', 0.5)$q$, '23514'));
SELECT pg_temp.ok('empty structured_data is refused', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
  VALUES ('20000000-0000-4000-8000-000000000201', 'comment', '{}', 0.5, '20000000-0000-4000-8000-000000000002')$q$, '23514'));
SELECT pg_temp.ok('an unknown vehicle is refused', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (vehicle_id, source_id, kind, structured_data, confidence_score, submitted_by_user_id)
  VALUES ('20000000-0000-4000-8000-000000000999', '20000000-0000-4000-8000-000000000201', 'comment', '{"a":1}', 0.5, '20000000-0000-4000-8000-000000000002')$q$, '23503'));

-- 4. Immutable: trust and content never change; review columns do.
SELECT pg_temp.ok('raising confidence after the fact is refused', pg_temp.fails($q$UPDATE public.agent_submissions_staging SET confidence_score = 0.99
  WHERE submitted_by_user_id = '20000000-0000-4000-8000-000000000001'$q$, 'P0001'));
SELECT pg_temp.ok('swapping the source after the fact is refused', pg_temp.fails($q$UPDATE public.agent_submissions_staging SET source_id = '20000000-0000-4000-8000-000000000201'
  WHERE submitted_by_user_id = '20000000-0000-4000-8000-000000000001'$q$, 'P0001'));
SELECT pg_temp.ok('editing the content after the fact is refused', pg_temp.fails($q$UPDATE public.agent_submissions_staging SET structured_data = '{"engine":"4.0"}'
  WHERE submitted_by_user_id = '20000000-0000-4000-8000-000000000001'$q$, 'P0001'));
UPDATE public.agent_submissions_staging SET review_status = 'rejected', reviewed_by = 'reviewer', review_reason = 'not corroborated'
 WHERE submitted_by_user_id = pg_temp.u(1);
SELECT pg_temp.ok('a reviewer''s decision lands', (SELECT review_status = 'rejected' FROM public.agent_submissions_staging WHERE submitted_by_user_id = pg_temp.u(1)));

-- 5. Over the daily cap: the 3rd submission of person 2 under a cap of 2 is refused; person 3 is not affected.
UPDATE public.edge_function_caller_caps SET calls_per_user_per_day = 2 WHERE function_name = 'api-v1-observations';
INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
SELECT pg_temp.u(201), 'comment', jsonb_build_object('n', n), 0.5, pg_temp.u(2) FROM generate_series(1, 2) n;
SELECT pg_temp.ok('over the cap is refused', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
  VALUES ('20000000-0000-4000-8000-000000000201', 'comment', '{"n":3}', 0.5, '20000000-0000-4000-8000-000000000002')$q$, 'P0001'));
INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
VALUES (pg_temp.u(201), 'comment', '{"n":1}', 0.5, pg_temp.u(3));
SELECT pg_temp.ok('another person keeps their own cap', (SELECT count(*) = 1 FROM public.agent_submissions_staging WHERE submitted_by_user_id = pg_temp.u(3)));
DELETE FROM public.edge_function_caller_caps WHERE function_name = 'api-v1-observations';
SELECT pg_temp.ok('without the rule row it fails closed', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
  VALUES ('20000000-0000-4000-8000-000000000201', 'comment', '{"n":9}', 0.5, '20000000-0000-4000-8000-000000000003')$q$, 'P0001'));

-- 6. Reads: a person sees their own submissions only; signed out sees nothing; neither can write.
RESET ROLE; SET ROLE authenticated;
SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('a person reads their own submissions', (SELECT count(*) = 2 FROM public.agent_submissions_staging));
SELECT pg_temp.ok('and not another person''s', NOT EXISTS (SELECT 1 FROM public.agent_submissions_staging WHERE submitted_by_user_id <> pg_temp.u(2)));
SELECT pg_temp.ok('a person cannot write a submission directly', pg_temp.fails($q$INSERT INTO public.agent_submissions_staging (source_id, kind, structured_data, confidence_score, submitted_by_user_id)
  VALUES ('20000000-0000-4000-8000-000000000201', 'comment', '{"n":4}', 0.5, '20000000-0000-4000-8000-000000000002')$q$, '42501'));
SELECT pg_temp.ok('a person cannot review their own submission', pg_temp.fails($q$UPDATE public.agent_submissions_staging SET review_status = 'accepted'$q$, '42501'));
RESET ROLE; SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out reads nothing', pg_temp.fails('SELECT count(*) FROM public.agent_submissions_staging', '42501'));
RESET ROLE;
RESET ROLE;
DELETE FROM public.api_keys WHERE id = pg_temp.u(300);
SELECT pg_temp.ok('deleting a key keeps its submissions, with the key link cleared',
  (SELECT count(*) > 0 FROM public.agent_submissions_staging WHERE api_key_id IS NULL AND submitted_by_user_id IS NULL));
