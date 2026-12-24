-- Disposable PG17: cited body_style_vehicle_type_compat and body-style reconciliation in apply_category_type_basis
-- (20261218121000), and its rollback.
-- Covers: the 6 cited seed rows, RLS on with a read-only policy for anon/authenticated, FK and relation CHECKs;
-- under the previous body (v3) a motorcycle category overrides TRUCK -> MOTORCYCLE but keeps the scraped PICKUP body;
-- under v4 that body becomes MOTORCYCLE with body_basis category_evidence and superseded_body PICKUP in the receipt;
-- ATV and UTV subtypes likewise; a cited compatible pair (WAGON+SUV) keeps WAGON; retiring that cited pair makes
-- WAGON incompatible; a body from vin_factory_reference is kept; rows the function does not supersede are returned
-- unchanged; the migration is idempotent; the rollback restores the v3 body exactly and drops the table.
-- Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;
-- Supabase default privileges grant anon/authenticated table access on new public tables; mirror that here.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;

CREATE TABLE public.canonical_vehicle_types (canonical_name text PRIMARY KEY, display_name text NOT NULL, is_active boolean DEFAULT true);
INSERT INTO public.canonical_vehicle_types (canonical_name, display_name) VALUES
  ('CAR','Car'), ('TRUCK','Truck'), ('SUV','SUV'), ('VAN','Van'), ('MINIVAN','Minivan'), ('MOTORCYCLE','Motorcycle'),
  ('ATV','ATV'), ('UTV','UTV'), ('BOAT','Boat'), ('TRAILER','Trailer'), ('RV','RV'), ('SNOWMOBILE','Snowmobile');
CREATE TABLE public.canonical_body_styles (canonical_name text PRIMARY KEY, display_name text NOT NULL, vehicle_type text NOT NULL,
  aliases text[], is_active boolean DEFAULT true);
INSERT INTO public.canonical_body_styles (canonical_name, display_name, vehicle_type) VALUES
  ('COUPE','Coupe','CAR'), ('WAGON','Wagon','CAR'), ('CONVERTIBLE','Convertible','CAR'), ('ROADSTER','Roadster','CAR'),
  ('PICKUP','Pickup','TRUCK'), ('VAN','Van','VAN'), ('SUV','SUV','SUV'), ('MOTORCYCLE','Motorcycle','MOTORCYCLE'),
  ('ATV','ATV','ATV'), ('UTV','UTV','UTV'), ('BOAT','Boat','BOAT');

-- guardrail-allow(center-key-fk): vehicle_identity_evidence.vehicle_id and vehicle_vin_mismatch.vehicle_id: synthetic stub of the live table in a disposable test database
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, vin text);
CREATE TABLE public.vehicle_identity_evidence (id bigint PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), category text, body_subtype text,
  confidence integer NOT NULL DEFAULT 90, run_id text NOT NULL DEFAULT 'fixture', created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz);
CREATE TABLE public.vehicle_vin_mismatch (id bigint PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), vin text, rule text, decoded_category text,
  title_category text, confidence numeric, retired_at timestamptz);
CREATE TABLE public.vehicle_type_category_compat (category text, canonical_vehicle_type text, is_default boolean NOT NULL DEFAULT false,
  retired_at timestamptz);
INSERT INTO public.vehicle_type_category_compat (category, canonical_vehicle_type, is_default) VALUES
  ('motorcycle','MOTORCYCLE',true), ('boat','BOAT',true), ('car','CAR',true),
  ('cart_utility','ATV',false), ('cart_utility','UTV',false),
  ('truck_utility','SUV',false), ('truck_utility','TRUCK',false);
CREATE TABLE public.body_subtype_vehicle_type (body_subtype text, canonical_vehicle_type text);
INSERT INTO public.body_subtype_vehicle_type VALUES ('atv','ATV'), ('utv','UTV'), ('suv','SUV'), ('pickup','TRUCK');
CREATE TABLE public.vehicle_type_refinements (from_type text, to_type text, retired_at timestamptz);
CREATE TABLE public.body_subtype_nameplate_exclusions (body_subtype text, make_pattern text, model_pattern text, retired_at timestamptz);
CREATE FUNCTION public.normalize_body_style(p_raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT upper(nullif(btrim(p_raw), '')) $$;

-- Previous prod body (v3), verbatim.
\i supabase/rollbacks/20261218121000_body_style_vehicle_type_compat_down.sql
CREATE TEMP TABLE v3_def AS SELECT md5(pg_get_functiondef('public.apply_category_type_basis(uuid,jsonb)'::regprocedure)) AS h;

-- Fixtures: vehicles and their category evidence.
INSERT INTO public.vehicles (id, make, model) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Honda', 'CRF450R'),      -- motorcycle evidence, PICKUP body
  ('00000000-0000-0000-0000-000000000002', 'Honda', 'TRX70'),       -- cart_utility/atv evidence, COUPE body
  ('00000000-0000-0000-0000-000000000003', 'Polaris', 'Ranger'),    -- cart_utility/utv evidence, PICKUP body
  ('00000000-0000-0000-0000-000000000004', 'Ford', 'Bronco'),       -- truck_utility/suv evidence, WAGON body
  ('00000000-0000-0000-0000-000000000005', 'Honda', 'Shadow'),      -- motorcycle evidence, factory body
  ('00000000-0000-0000-0000-000000000006', 'Suzuki', 'DR');        -- motorcycle evidence, already MOTORCYCLE
INSERT INTO public.vehicle_identity_evidence (id, vehicle_id, category, body_subtype) VALUES
  (1, '00000000-0000-0000-0000-000000000001', 'motorcycle', NULL),
  (2, '00000000-0000-0000-0000-000000000002', 'cart_utility', 'atv'),
  (3, '00000000-0000-0000-0000-000000000003', 'cart_utility', 'utv'),
  (4, '00000000-0000-0000-0000-000000000004', 'truck_utility', 'suv'),
  (5, '00000000-0000-0000-0000-000000000005', 'motorcycle', NULL),
  (6, '00000000-0000-0000-0000-000000000006', 'motorcycle', NULL);

CREATE FUNCTION public.fx(p_body text, p_type text, p_body_basis text DEFAULT 'recorded_body_style',
  p_type_basis text DEFAULT 'recorded_body_style') RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_build_object('input', jsonb_build_object('vin', NULL, 'recorded_body_style', p_body),
    'canonical_body_style', p_body, 'body_basis', p_body_basis,
    'canonical_vehicle_type', p_type, 'type_basis', p_type_basis) $$;
CREATE FUNCTION public.run(p_id uuid, p_r jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT public.apply_category_type_basis(p_id, p_r) $$;

-- v3: type superseded, body kept (the bug).
SELECT public.assert_true(public.run('00000000-0000-0000-0000-000000000001', public.fx('PICKUP','TRUCK'))->>'canonical_vehicle_type' = 'MOTORCYCLE'
  AND public.run('00000000-0000-0000-0000-000000000001', public.fx('PICKUP','TRUCK'))->>'canonical_body_style' = 'PICKUP',
  'v3 supersedes TRUCK -> MOTORCYCLE and keeps PICKUP');

\i supabase/migrations/20261218121000_body_style_vehicle_type_compat.sql
\i supabase/migrations/20261218121000_body_style_vehicle_type_compat.sql

-- Cited table
SELECT public.assert_true((SELECT count(*) FROM public.body_style_vehicle_type_compat) = 6, 'six cited seed rows');
SELECT public.assert_true((SELECT count(*) FROM public.body_style_vehicle_type_compat WHERE relation = 'narrow_exception') = 2,
  'two narrow exceptions');
SELECT public.assert_true((SELECT bool_and(source_url <> '' AND cited_rule <> '' AND run_id = 'body_style_vtype_compat_v1_20261217')
  FROM public.body_style_vehicle_type_compat), 'every seed row is cited');
SELECT public.assert_true((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.body_style_vehicle_type_compat'::regclass), 'RLS enabled');
SELECT public.assert_true((SELECT count(*) FROM pg_policies WHERE tablename = 'body_style_vehicle_type_compat' AND cmd = 'SELECT') = 1
  AND (SELECT count(*) FROM pg_policies WHERE tablename = 'body_style_vehicle_type_compat') = 1, 'one SELECT policy');
SELECT public.assert_true(has_table_privilege('anon', 'public.body_style_vehicle_type_compat', 'SELECT'), 'anon can read cited rows');
DO $$ BEGIN
  BEGIN
    INSERT INTO public.body_style_vehicle_type_compat VALUES ('SEDAN','SUV','compatible','u','r','x',now(),NULL);
    RAISE EXCEPTION 'FAIL: unknown body style accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.body_style_vehicle_type_compat VALUES ('COUPE','SUV','maybe','u','r','x',now(),NULL);
    RAISE EXCEPTION 'FAIL: unknown relation accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- v4 reconciliation
CREATE TEMP TABLE res AS
SELECT 'moto' k, public.run('00000000-0000-0000-0000-000000000001', public.fx('PICKUP','TRUCK')) r
UNION ALL SELECT 'atv', public.run('00000000-0000-0000-0000-000000000002', public.fx('COUPE','CAR'))
UNION ALL SELECT 'utv', public.run('00000000-0000-0000-0000-000000000003', public.fx('PICKUP','TRUCK','source_listing_bucket','source_listing_bucket'))
UNION ALL SELECT 'wagon_suv', public.run('00000000-0000-0000-0000-000000000004', public.fx('WAGON','CAR'))
UNION ALL SELECT 'factory', public.run('00000000-0000-0000-0000-000000000005', public.fx('WAGON','TRUCK','vin_factory_reference','recorded_body_style'))
UNION ALL SELECT 'same_type', public.run('00000000-0000-0000-0000-000000000006', public.fx('COUPE','MOTORCYCLE'))
UNION ALL SELECT 'no_evidence', public.run('00000000-0000-0000-0000-0000000000aa', public.fx('COUPE','CAR'));

SELECT public.assert_true((SELECT r->>'canonical_vehicle_type' = 'MOTORCYCLE' AND r->>'canonical_body_style' = 'MOTORCYCLE'
  AND r->>'body_basis' = 'category_evidence' AND r#>>'{category_basis,superseded_body}' = 'PICKUP'
  AND r#>>'{category_basis,superseded_body_basis}' = 'recorded_body_style'
  AND r#>>'{category_basis,rule}' = 'apply_category_type_basis_v4_20261217' FROM res WHERE k = 'moto'),
  'v4 motorcycle: PICKUP body becomes MOTORCYCLE, superseded body cited: ' || (SELECT r::text FROM res WHERE k = 'moto'));
SELECT public.assert_true((SELECT r->>'canonical_vehicle_type' = 'ATV' AND r->>'canonical_body_style' = 'ATV'
  AND r#>>'{category_basis,superseded_body}' = 'COUPE' FROM res WHERE k = 'atv'),
  'v4 ATV: COUPE body becomes ATV: ' || (SELECT r::text FROM res WHERE k = 'atv'));
SELECT public.assert_true((SELECT r->>'canonical_vehicle_type' = 'UTV' AND r->>'canonical_body_style' = 'UTV'
  AND r#>>'{category_basis,superseded_body}' = 'PICKUP' FROM res WHERE k = 'utv'),
  'v4 UTV: PICKUP body becomes UTV: ' || (SELECT r::text FROM res WHERE k = 'utv'));
SELECT public.assert_true((SELECT r->>'canonical_vehicle_type' = 'SUV' AND r->>'canonical_body_style' = 'WAGON'
  AND r->>'body_basis' = 'recorded_body_style' AND r#>>'{category_basis,superseded_body}' IS NULL FROM res WHERE k = 'wagon_suv'),
  'v4 cited WAGON+SUV stays WAGON: ' || (SELECT r::text FROM res WHERE k = 'wagon_suv'));
SELECT public.assert_true((SELECT r->>'canonical_vehicle_type' = 'MOTORCYCLE' AND r->>'canonical_body_style' = 'WAGON'
  AND r->>'body_basis' = 'vin_factory_reference' FROM res WHERE k = 'factory'),
  'v4 keeps a vin_factory_reference body: ' || (SELECT r::text FROM res WHERE k = 'factory'));
SELECT public.assert_true((SELECT r = public.fx('COUPE','MOTORCYCLE') FROM res WHERE k = 'same_type'),
  'v4 returns unchanged when the type is not superseded');
SELECT public.assert_true((SELECT r = public.fx('COUPE','CAR') FROM res WHERE k = 'no_evidence'),
  'v4 returns unchanged without category evidence');

-- Retiring the cited WAGON+SUV pair makes that body incompatible.
UPDATE public.body_style_vehicle_type_compat SET retired_at = now() WHERE canonical_body_style = 'WAGON' AND canonical_vehicle_type = 'SUV';
SELECT public.assert_true(public.run('00000000-0000-0000-0000-000000000004', public.fx('WAGON','CAR'))->>'canonical_body_style' = 'SUV',
  'retired cited pair no longer keeps WAGON');
UPDATE public.body_style_vehicle_type_compat SET retired_at = NULL WHERE canonical_body_style = 'WAGON' AND canonical_vehicle_type = 'SUV';

-- Rollback restores v3 exactly and drops the table.
\i supabase/rollbacks/20261218121000_body_style_vehicle_type_compat_down.sql
SELECT public.assert_true((SELECT md5(pg_get_functiondef('public.apply_category_type_basis(uuid,jsonb)'::regprocedure)) FROM v3_def)
  = (SELECT h FROM v3_def), 'rollback restores the v3 body exactly');
SELECT public.assert_true(to_regclass('public.body_style_vehicle_type_compat') IS NULL, 'rollback drops the cited table');
SELECT public.assert_true(public.run('00000000-0000-0000-0000-000000000001', public.fx('PICKUP','TRUCK'))->>'canonical_body_style' = 'PICKUP',
  'after rollback the body is kept again');
SELECT 'test_body_style_vehicle_type_compat: ok' AS result;
