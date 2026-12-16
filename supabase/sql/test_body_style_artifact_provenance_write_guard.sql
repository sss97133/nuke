-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_body_style_artifact_provenance_write_guard.sql
-- Contract for 20261216130000 and its retry 20261216133000_body_style_artifact_provenance_write_guard_retry.sql: the cab artifact reason names the extractor
-- rule that wrote Convertible; every artifact row has a typed provenance (legacy rows live_migration, the 20261216123000
-- rows repo_definition, later cited rows source_document); a new or changed vehicle cannot record a body_style that this
-- run's live artifact rows identify as an artifact, while genuine convertibles, "Cab" cabriolets, real coupes and legacy
-- artifacts' values are stored as written; existing rows are not rewritten; re-applying is a no-op; the rollback removes
-- the guard and provenance and restores the previous reason.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

\ir ../migrations/20261215204500_reference_citations.sql

-- The live shape before this migration: the artifacts table with one legacy row, vehicles, the taxonomy recompute queue.
CREATE TABLE public.body_style_nameplate_artifacts (
  id bigserial PRIMARY KEY, body_style_pattern text NOT NULL, make_pattern text NOT NULL, model_pattern text NOT NULL,
  genuine_pattern text, reason text NOT NULL, source_url text NOT NULL,
  run_id text NOT NULL DEFAULT 'recorded_body_style_nameplate_artifacts_v1_20261113',
  created_at timestamptz NOT NULL DEFAULT now(), retired_at timestamptz);
INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, genuine_pattern, reason, source_url)
VALUES ('^van$', '^aston martin$', 'vantage|vanquish', '\y(van|vans|minivan)\y', 'Vantage/Vanquish are Aston Martin sports-car nameplates', 'https://en.wikipedia.org/wiki/Aston_Martin_Vantage');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, model text, body_style text,
  deleted_at timestamptz, status text);
CREATE TABLE public.vehicle_taxonomy_replay_state (id boolean PRIMARY KEY DEFAULT true, generation integer NOT NULL);
INSERT INTO public.vehicle_taxonomy_replay_state VALUES (true, 3);
CREATE TABLE public.vehicle_taxonomy_recompute_queue (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), queued_at timestamptz NOT NULL DEFAULT now(),
  next_due_at timestamptz DEFAULT now(), generation integer NOT NULL, consecutive_failures integer NOT NULL DEFAULT 0, last_error text);
INSERT INTO public.vehicles (make, model, body_style, deleted_at) VALUES
  ('Ford', 'F-250 Crew Cab 4×4 4-Speed', 'Convertible', NULL),
  ('Ford', 'F-100 Custom Cab', 'Convertible', NULL),
  ('Volkswagen', 'Type 2 Double Cab Transporter', 'Convertible', NULL),
  ('Mazda', 'B2200 Cab Plus 5-Speed', 'Convertible', NULL),
  ('Toyota', 'Hilux SSR-X Crew Cab 4×4', 'Convertible', NULL),
  ('Suzuki', 'GSX-R 750', 'Coupe', NULL),
  ('Honda', 'CT70 Trail', 'Coupe', NULL),
  ('Chevrolet', 'SSR', 'Convertible', NULL),
  ('Ford', 'Model A Roadster Pickup', 'Convertible', NULL),
  ('Porsche', '911 Carrera Cab', 'Convertible', NULL),
  ('Honda', 'Civic', 'Coupe', NULL),
  ('Ford', 'F-350 Crew Cab', 'Convertible', now());
-- A done queue row of an older generation for a covered vehicle is made due again at the current generation.
INSERT INTO public.vehicle_taxonomy_recompute_queue (vehicle_id, generation, next_due_at, consecutive_failures, last_error)
SELECT id, 2, NULL, 2, 'old' FROM public.vehicles WHERE model = 'F-100 Custom Cab';

\ir ../migrations/20261216061000_vocabulary_provenance_kind.sql
\ir ../migrations/20261216120000_body_style_pickup_cab_motorcycle_artifacts.sql
\ir ../migrations/20261216123000_body_style_nameplate_artifacts_enforce.sql

-- Existing covered rows before the guard: recorded values stay as written.
SELECT pg_temp.ok('before: covered rows keep recorded Convertible/Coupe', (SELECT count(*) = 7 FROM public.vehicles
  WHERE deleted_at IS NULL AND body_style IN ('Convertible', 'Coupe') AND model IN ('F-250 Crew Cab 4×4 4-Speed', 'F-100 Custom Cab', 'Type 2 Double Cab Transporter', 'B2200 Cab Plus 5-Speed', 'Hilux SSR-X Crew Cab 4×4', 'GSX-R 750', 'CT70 Trail')));

\ir ../migrations/20261216130000_body_style_artifact_provenance_write_guard.sql
\ir ../migrations/20261216133000_body_style_artifact_provenance_write_guard_retry.sql

SELECT pg_temp.ok('existing covered rows are not rewritten by the migration', (SELECT count(*) = 7 FROM public.vehicles
  WHERE deleted_at IS NULL AND body_style IN ('Convertible', 'Coupe') AND model IN ('F-250 Crew Cab 4×4 4-Speed', 'F-100 Custom Cab', 'Type 2 Double Cab Transporter', 'B2200 Cab Plus 5-Speed', 'Hilux SSR-X Crew Cab 4×4', 'GSX-R 750', 'CT70 Trail')));
SELECT pg_temp.ok('cab reason names the extractor rule and commits', (SELECT reason LIKE '%inferBodyStyleFromTitle%' AND reason LIKE '%644bd0760%' AND reason LIKE '%516a24c53%'
  FROM public.body_style_nameplate_artifacts WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND body_style_pattern = '^convertible$'));
SELECT pg_temp.ok('every row has provenance', (SELECT count(*) = count(provenance_kind) FROM public.body_style_nameplate_artifacts));
SELECT pg_temp.ok('provenance_kind is NOT NULL', (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.body_style_nameplate_artifacts'::regclass AND attname = 'provenance_kind'));
SELECT pg_temp.ok('legacy row is live_migration', (SELECT provenance_kind = 'live_migration' FROM public.body_style_nameplate_artifacts WHERE make_pattern = '^aston martin$'));
SELECT pg_temp.ok('the three new rows are repo_definition', (SELECT count(*) = 3 FROM public.body_style_nameplate_artifacts
  WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND provenance_kind = 'repo_definition' AND provenance_ref LIKE 'supabase/migrations/20261216123000%'));
INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url, run_id)
VALUES ('^van$', '^later$', 'x', 'later cited row', 'https://example.org/later', 'later');
SELECT pg_temp.ok('a later cited row gets source_document', (SELECT provenance_kind = 'source_document' FROM public.body_style_nameplate_artifacts WHERE run_id = 'later'));
SELECT pg_temp.ok('unknown provenance kind refused', pg_temp.fails($$UPDATE public.body_style_nameplate_artifacts SET provenance_kind = 'guess' WHERE run_id = 'later'$$, '23514'));

-- Write guard.
INSERT INTO public.vehicles (make, model, body_style) VALUES
  ('Ford', 'F-150 Super Cab', 'Convertible'),
  ('Toyota', 'Hilux SSR-X Crew Cab', 'Convertible'),
  ('Suzuki', 'GSX-R 600', 'Coupe'),
  ('Honda', 'CT 70', 'Coupe'),
  ('Chevrolet', 'SSR', 'Convertible'),
  ('Ford', 'Model T Roadster Pickup', 'Convertible'),
  ('Porsche', '911 Carrera Cab', 'Convertible'),
  ('Buick', 'GSX Stage 1', 'Coupe'),
  ('Aston Martin', 'Vantage', 'Van');
SELECT pg_temp.ok('insert: cab pickup Convertible stored as NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'F-150 Super Cab'));
SELECT pg_temp.ok('insert: Hilux SSR-X Crew Cab Convertible stored as NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'Hilux SSR-X Crew Cab'));
SELECT pg_temp.ok('insert: Suzuki GSX-R Coupe stored as NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'GSX-R 600'));
SELECT pg_temp.ok('insert: Honda CT 70 Coupe stored as NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'CT 70'));
SELECT pg_temp.ok('insert: Chevrolet SSR keeps Convertible', (SELECT bool_and(body_style = 'Convertible') FROM public.vehicles WHERE model = 'SSR'));
SELECT pg_temp.ok('insert: Model T Roadster Pickup keeps Convertible', (SELECT body_style = 'Convertible' FROM public.vehicles WHERE model = 'Model T Roadster Pickup'));
SELECT pg_temp.ok('insert: 911 Carrera Cab keeps Convertible', (SELECT count(*) > 0 AND bool_and(body_style = 'Convertible') FROM public.vehicles WHERE model = '911 Carrera Cab'));
SELECT pg_temp.ok('insert: Buick GSX keeps Coupe', (SELECT body_style = 'Coupe' FROM public.vehicles WHERE model = 'GSX Stage 1'));
SELECT pg_temp.ok('insert: legacy artifact value (Vantage Van) stored as written', (SELECT body_style = 'Van' FROM public.vehicles WHERE model = 'Vantage'));

UPDATE public.vehicles SET body_style = 'Convertible' WHERE model = 'F-150 Super Cab';
SELECT pg_temp.ok('update of body_style to the artifact is stored as NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'F-150 Super Cab'));
INSERT INTO public.vehicles (make, model, body_style) VALUES ('Ford', 'F-250', 'Convertible');
UPDATE public.vehicles SET model = 'F-250 Crew Cab' WHERE model = 'F-250' AND body_style = 'Convertible';
SELECT pg_temp.ok('update of model that makes the body an artifact stores NULL', (SELECT body_style IS NULL FROM public.vehicles WHERE model = 'F-250 Crew Cab'));
UPDATE public.vehicles SET body_style = 'Pickup' WHERE model = 'F-250 Crew Cab';
SELECT pg_temp.ok('a cab pickup recorded Pickup is stored as written', (SELECT body_style = 'Pickup' FROM public.vehicles WHERE model = 'F-250 Crew Cab'));

-- Re-apply is a no-op.
\ir ../migrations/20261216130000_body_style_artifact_provenance_write_guard.sql
SELECT pg_temp.ok('re-apply keeps provenance', (SELECT count(*) = count(provenance_kind) FROM public.body_style_nameplate_artifacts));

\ir ../rollbacks/20261216133000_body_style_artifact_provenance_write_guard_retry_down.sql
SELECT pg_temp.ok('rollback drops guard and provenance', NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_vehicles_body_style_artifact_guard')
  AND NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.body_style_nameplate_artifacts'::regclass AND attname = 'provenance_kind' AND NOT attisdropped));
SELECT pg_temp.ok('rollback restores previous cab reason', (SELECT reason LIKE '%site navigation%' FROM public.body_style_nameplate_artifacts
  WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND body_style_pattern = '^convertible$'));
INSERT INTO public.vehicles (make, model, body_style) VALUES ('Ford', 'F-350 Crew Cab Dually', 'Convertible');
SELECT pg_temp.ok('after rollback the artifact value is stored again', (SELECT body_style = 'Convertible' FROM public.vehicles WHERE model = 'F-350 Crew Cab Dually'));
SELECT pg_temp.ok('123000 artifacts still apply after this rollback', public.recorded_body_style_effective('Ford', 'F-350 Crew Cab Dually', 'Convertible') IS NULL);

SELECT 'body style artifact provenance / write guard contract: ok';

