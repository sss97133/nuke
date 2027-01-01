-- Disposable PG17: scripts/ci/run-db-contracts.sh test_odometer_ids_first.sql
-- Proves 20270101205127: a visitor gets the same claim as before, the policies still hide a row, a car one may not open gives no ids, and the
-- policies run on the car's matching listings, not on all its observations.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF; END LOOP; END $$;
CREATE SCHEMA IF NOT EXISTS auth; GRANT USAGE ON SCHEMA auth, public TO anon, authenticated;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE TYPE public.observation_kind AS ENUM ('listing', 'condition');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), kind public.observation_kind, is_superseded boolean,
  structured_data jsonb, observed_at timestamptz, source_url text, source_id uuid, extraction_method text, confidence_score numeric, hidden boolean DEFAULT false);
CREATE INDEX ON public.vehicle_observations (vehicle_id, kind);
CREATE FUNCTION public.vehicle_user_has_access(uuid, uuid) RETURNS boolean LANGUAGE sql AS 'SELECT false';
CREATE FUNCTION public.vehicle_profile_kind_trust(text) RETURNS numeric LANGUAGE sql AS 'SELECT 0.6';
CREATE FUNCTION public.observation_source_label(uuid) RETURNS jsonb LANGUAGE sql AS 'SELECT NULL::jsonb';
CREATE SEQUENCE public.judged; GRANT USAGE ON SEQUENCE public.judged TO anon, authenticated;
CREATE FUNCTION public.may_see(boolean) RETURNS boolean LANGUAGE sql VOLATILE AS $$ SELECT nextval('public.judged') > 0 AND NOT $1 $$;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
CREATE POLICY seen ON public.vehicle_observations FOR SELECT TO anon, authenticated USING (public.may_see(hidden));
GRANT SELECT ON public.vehicle_observations, public.vehicles TO anon, authenticated;
\ir ../migrations/20270101205127_odometer_reads_only_its_listings.sql
\ir ../migrations/20270101205127_odometer_reads_only_its_listings.sql

CREATE FUNCTION pg_temp.id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, is_public, user_id) VALUES (pg_temp.id(1), true, NULL), (pg_temp.id(2), false, pg_temp.id(9)), (pg_temp.id(3), true, NULL);
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data) SELECT pg_temp.id(1), 'condition', '{"mileage": 500}' FROM generate_series(1, 400);
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data, observed_at, source_url, hidden) VALUES
  (pg_temp.id(1), 'listing', '{"mileage": 500}', '2026-01-01', 'shown', false), (pg_temp.id(1), 'listing', '{"mileage": 500}', '2026-02-01', 'hidden', true),
  (pg_temp.id(1), 'listing', '{"mileage": 501}', '2026-03-01', 'other', false), (pg_temp.id(2), 'listing', '{"mileage": 500}', '2026-01-01', 'private', false);

-- The live table is far too large to be read whole; this one is not, so that road is closed.
ANALYZE public.vehicle_observations; SET enable_seqscan = off;
SET ROLE anon; SET request.jwt.claims = '{"role": "anon"}';
SELECT public.vehicle_listing_mileage_claim('00000000-0000-0000-0000-000000000001', 500) #>> '{source,url}' AS shown, nextval('public.judged') AS n,
       public.vehicle_listing_mileage_claim('00000000-0000-0000-0000-000000000003', 500) IS NULL AS none, public.vehicle_listing_mileage_ids('00000000-0000-0000-0000-000000000002', 500) AS private_ids \gset
RESET ROLE;
SELECT set_config('t.v', concat_ws('|', :'shown', :'n'::int < 10, :'none', :'private_ids'), false);
DO $$ BEGIN ASSERT current_setting('t.v') = 'shown|true|t|{}' OR current_setting('t.v') = 'shown|t|t|{}', current_setting('t.v'); END $$;
SET ROLE authenticated; SET request.jwt.claims = '{"role": "authenticated", "sub": "00000000-0000-0000-0000-000000000009"}';
DO $$ BEGIN ASSERT cardinality(public.vehicle_listing_mileage_ids('00000000-0000-0000-0000-000000000002', 500)) = 1, 'its owner opens it'; END $$;
RESET ROLE; SET request.jwt.claims = '';
DO $$ BEGIN ASSERT cardinality(public.vehicle_listing_mileage_ids(pg_temp.id(2), 500)) = 1, 'a call from inside the database'; END $$;
\ir ../rollbacks/20270101205127_odometer_reads_only_its_listings_down.sql
DO $$ BEGIN ASSERT to_regprocedure('public.vehicle_listing_mileage_ids(uuid,integer)') IS NULL AND public.vehicle_listing_mileage_claim(pg_temp.id(1), 500) IS NOT NULL, 'the undo'; END $$;
