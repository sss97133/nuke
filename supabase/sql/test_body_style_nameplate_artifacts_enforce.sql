-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_body_style_nameplate_artifacts_enforce.sql
-- Contract for 20261216123000_body_style_nameplate_artifacts_enforce.sql (20261216120000 is a no-op): the live-only body_style_nameplate_artifacts
-- table is codified without touching its rows, registered as an enforced world-fact reference table, refuses invalid
-- patterns / non-URL citations / blank reasons; pickup cabs recorded Convertible and Suzuki GSX / Honda CT70 recorded
-- Coupe read as NULL while genuine open trucks, cabriolets abbreviated "Cab" and real coupes keep their body; only the
-- covered vehicles are queued for recompute, in bounded batches, at the current generation; re-applying is a no-op; the rollback retires (not deletes) the rows.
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

\ir ../migrations/20261216120000_body_style_pickup_cab_motorcycle_artifacts.sql
\ir ../migrations/20261216123000_body_style_nameplate_artifacts_enforce.sql

SELECT pg_temp.ok('legacy row kept, three rows added', (SELECT count(*) = 4 AND count(*) FILTER (WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216') = 3 FROM public.body_style_nameplate_artifacts));
SELECT pg_temp.ok('legacy wikipedia row classified secondary', (SELECT source_kind = 'secondary' FROM public.body_style_nameplate_artifacts WHERE make_pattern = '^aston martin$'));
SELECT pg_temp.ok('registered enforced world_fact on source_url', (SELECT status = 'enforced' AND kind = 'world_fact' AND citation_column = 'source_url' FROM public.reference_table_registry WHERE table_name = 'body_style_nameplate_artifacts'));
SELECT pg_temp.ok('no registry violation', NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE table_name = 'body_style_nameplate_artifacts'));
SELECT pg_temp.ok('RLS on', (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.body_style_nameplate_artifacts'::regclass));

SELECT pg_temp.ok('crew cab Convertible reads NULL', public.recorded_body_style_effective('Ford', 'F-250 Crew Cab 4×4 4-Speed', 'Convertible') IS NULL);
SELECT pg_temp.ok('custom cab Convertible reads NULL', public.recorded_body_style_effective('Ford', 'F-100 Custom Cab', 'Convertible') IS NULL);
SELECT pg_temp.ok('cab plus Convertible reads NULL', public.recorded_body_style_effective('Mazda', 'B2200 Cab Plus 5-Speed', 'Convertible') IS NULL);
SELECT pg_temp.ok('Hilux SSR-X crew cab reads NULL (SSR trim is not an open body)', public.recorded_body_style_effective('Toyota', 'Hilux SSR-X Crew Cab 4×4', 'Convertible') IS NULL);
SELECT pg_temp.ok('GSX-R Coupe reads NULL', public.recorded_body_style_effective('Suzuki', 'GSX-R 750', 'Coupe') IS NULL);
SELECT pg_temp.ok('CT70 Coupe reads NULL', public.recorded_body_style_effective('Honda', 'CT70 Trail', 'Coupe') IS NULL);
SELECT pg_temp.ok('Chevrolet SSR keeps Convertible', public.recorded_body_style_effective('Chevrolet', 'SSR', 'Convertible') = 'Convertible');
SELECT pg_temp.ok('Roadster Pickup keeps Convertible', public.recorded_body_style_effective('Ford', 'Model A Roadster Pickup', 'Convertible') = 'Convertible');
SELECT pg_temp.ok('a crew cab model naming an open body keeps it', public.recorded_body_style_effective('Ford', 'F-250 Crew Cab Convertible conversion', 'Convertible') = 'Convertible');
SELECT pg_temp.ok('911 Carrera Cab (cabriolet) keeps Convertible', public.recorded_body_style_effective('Porsche', '911 Carrera Cab', 'Convertible') = 'Convertible');
SELECT pg_temp.ok('Honda Civic keeps Coupe', public.recorded_body_style_effective('Honda', 'Civic', 'Coupe') = 'Coupe');
SELECT pg_temp.ok('crew cab recorded Pickup is untouched', public.recorded_body_style_effective('Ford', 'F-250 Crew Cab', 'Pickup') = 'Pickup');
SELECT pg_temp.ok('legacy Vantage artifact still applies', public.recorded_body_style_effective('Aston Martin', 'Vantage', 'Van') IS NULL);

SELECT pg_temp.ok('exactly the 7 covered live vehicles are queued', (SELECT count(*) = 7 FROM public.vehicle_taxonomy_recompute_queue q JOIN public.vehicles v ON v.id = q.vehicle_id
  WHERE q.next_due_at IS NOT NULL AND v.model IN ('F-250 Crew Cab 4×4 4-Speed', 'F-100 Custom Cab', 'Type 2 Double Cab Transporter', 'B2200 Cab Plus 5-Speed', 'Hilux SSR-X Crew Cab 4×4', 'GSX-R 750', 'CT70 Trail')));
SELECT pg_temp.ok('nothing else is queued (genuine, real coupe, deleted)', (SELECT count(*) = 7 FROM public.vehicle_taxonomy_recompute_queue));
-- service_role holds only SELECT on the queue (20261007223203); the definer function must still enqueue for it.
REVOKE ALL ON public.vehicle_taxonomy_recompute_queue FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_taxonomy_recompute_queue TO service_role;
UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at = NULL;
SET ROLE service_role;
SELECT public.queue_body_style_artifact_recompute('body_style_pickup_cab_motorcycle_artifacts_v1_20261216');
RESET ROLE;
SELECT pg_temp.ok('service_role can queue through the definer function', (SELECT count(next_due_at) = 7 FROM public.vehicle_taxonomy_recompute_queue));
SET ROLE anon;
SELECT pg_temp.ok('anon cannot call it', pg_temp.fails($$SELECT public.queue_body_style_artifact_recompute('body_style_pickup_cab_motorcycle_artifacts_v1_20261216')$$, '42501'));
RESET ROLE;
SELECT pg_temp.ok('the done old-generation queue row is due again, reset and moved to the current generation', (SELECT next_due_at IS NOT NULL AND consecutive_failures = 0 AND last_error IS NULL AND generation = 3
  FROM public.vehicle_taxonomy_recompute_queue q JOIN public.vehicles v ON v.id = q.vehicle_id WHERE v.model = 'F-100 Custom Cab'));
SELECT pg_temp.ok('recorded body_style is not changed', (SELECT count(*) = 0 FROM public.vehicles WHERE body_style IS NULL));

SELECT pg_temp.ok('invalid regex refused', pg_temp.fails($$INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url) VALUES ('^van$', '.*', '(unclosed', 'r', 'https://example.org/a')$$, '2201B'));
SELECT pg_temp.ok('invalid genuine regex refused on update', pg_temp.fails($$UPDATE public.body_style_nameplate_artifacts SET genuine_pattern = '[z-a]' WHERE make_pattern = '^suzuki$'$$, '2201B'));
SELECT pg_temp.ok('non-URL citation refused', pg_temp.fails($$INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url) VALUES ('^van$', '.*', 'x', 'r', 'my notes')$$, '23514'));
SELECT pg_temp.ok('blank reason refused', pg_temp.fails($$INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url) VALUES ('^van$', '.*', 'x', '  ', 'https://example.org/a')$$, '23514'));
SELECT pg_temp.ok('missing citation refused', pg_temp.fails($$INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url) VALUES ('^van$', '.*', 'x', 'r', NULL)$$, '23502'));

-- Re-applying is a no-op.
UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at = NULL;
\ir ../migrations/20261216123000_body_style_nameplate_artifacts_enforce.sql
SELECT pg_temp.ok('re-apply adds no rows', (SELECT count(*) = 4 FROM public.body_style_nameplate_artifacts));
SELECT pg_temp.ok('re-apply queues the same 7 again, nothing new', (SELECT count(*) = 7 AND count(next_due_at) = 7 FROM public.vehicle_taxonomy_recompute_queue));

UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at = NULL;
\ir ../rollbacks/20261216123000_body_style_nameplate_artifacts_enforce_down.sql

SELECT pg_temp.ok('rollback retires, does not delete', (SELECT count(*) = 4 AND count(*) FILTER (WHERE retired_at IS NOT NULL) = 3 FROM public.body_style_nameplate_artifacts));
SELECT pg_temp.ok('rollback restores the recorded body', public.recorded_body_style_effective('Ford', 'F-100 Custom Cab', 'Convertible') = 'Convertible'
  AND public.recorded_body_style_effective('Suzuki', 'GSX-R 750', 'Coupe') = 'Coupe');
SELECT pg_temp.ok('rollback re-queues the 7', (SELECT count(next_due_at) = 7 FROM public.vehicle_taxonomy_recompute_queue));
SELECT pg_temp.ok('unknown run_id is refused', pg_temp.fails($$SELECT public.queue_body_style_artifact_recompute('nope')$$, 'P0002'));
INSERT INTO public.body_style_nameplate_artifacts (body_style_pattern, make_pattern, model_pattern, reason, source_url, run_id) VALUES ('^van$', '^x$', '.*', 'r', 'https://example.org/a', 'scan_all');
SELECT pg_temp.ok('a model_pattern matching any model is refused (no full scan)', pg_temp.fails($$SELECT public.queue_body_style_artifact_recompute('scan_all')$$, '22023'));
UPDATE public.body_style_nameplate_artifacts SET retired_at = now() WHERE run_id = 'scan_all';
SELECT pg_temp.ok('rollback drops trigger, checks, registry row, added columns', NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'body_style_nameplate_artifacts_validate')
  AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.body_style_nameplate_artifacts'::regclass AND contype = 'c')
  AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry WHERE table_name = 'body_style_nameplate_artifacts')
  AND NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.body_style_nameplate_artifacts'::regclass AND attname IN ('cited_on', 'source_kind') AND NOT attisdropped));
SELECT 'body style pickup cab / motorcycle artifacts contract: ok';
