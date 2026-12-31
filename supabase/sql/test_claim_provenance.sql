-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_claim_provenance.sql
-- Contract for 20261215201500_claim_provenance.sql (rule 2: the provenance chain on claims).
-- Every new claim gets a typed provenance_role, copies and inferences must say what they came from, every source_type has a
-- map row at write time without breaking unknown writers, independent confirmations count origins rather than rows, and the
-- batched backfill classifies old rows and then removes itself.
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

-- The world before the migration, with the live shapes of the tables it touches.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL);
INSERT INTO public.observation_sources (slug) VALUES ('bat'), ('nuke-vision'), ('nhtsa'), ('epsteingraph');
CREATE TABLE public.field_evidence_source_type_map (
  raw_source_type text PRIMARY KEY, observation_source_slug text REFERENCES public.observation_sources(slug) ON UPDATE CASCADE,
  publisher_name text, method text NOT NULL CHECK (method = ANY (ARRAY['listing_page','structured_feed','ai_extraction','rule_parse','decode','document_read','image_read','user_input','derived','system','test','unknown'])),
  artifact_kind text NOT NULL CHECK (artifact_kind = ANY (ARRAY['listing','auction_result','comment','social_post','article','document','receipt','image','video','registry_record','reference','user_entry','internal'])),
  copied_via text, basis text NOT NULL, mapped_by text NOT NULL DEFAULT 'field_evidence_source_type_map_v1_20261208', mapped_at timestamptz NOT NULL DEFAULT now(),
  CHECK (method <> 'listing_page' OR artifact_kind = ANY (ARRAY['listing','auction_result','comment','social_post','article'])));
INSERT INTO public.field_evidence_source_type_map (raw_source_type, observation_source_slug, method, artifact_kind, copied_via, basis) VALUES
  ('bat', 'bat', 'listing_page', 'listing', NULL, 'x'), ('bat_listing', 'bat', 'listing_page', 'listing', NULL, 'x'),
  ('ai_visual', 'nuke-vision', 'image_read', 'image', NULL, 'x'), ('nhtsa_vin_decode', 'nhtsa', 'decode', 'reference', NULL, 'x'),
  ('epstein_listing', 'epsteingraph', 'listing_page', 'listing', 'DOJ registry via epsteingraph.com', 'x'),
  ('system_update', NULL, 'system', 'internal', NULL, 'x');
CREATE TABLE public.field_evidence (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), field_name text NOT NULL, proposed_value text NOT NULL,
  source_type text NOT NULL, source_confidence int, extraction_context text, extracted_at timestamptz DEFAULT now(), supporting_signals jsonb,
  contradicting_signals jsonb, status text DEFAULT 'pending', assigned_at timestamptz, assigned_by text, raw_extraction_data jsonb,
  created_at timestamptz DEFAULT now(), document_id uuid, qb_transaction_id uuid, build_manifest_id uuid,
  UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE NOT NULL, config_value jsonb NOT NULL,
  description text, updated_at timestamptz DEFAULT now(), updated_by uuid);
CREATE FUNCTION public.field_evidence_unmapped_source_types() RETURNS TABLE(raw_source_type text) LANGUAGE sql STABLE AS $f$
  SELECT DISTINCT fe.source_type FROM public.field_evidence fe
   WHERE NOT EXISTS (SELECT 1 FROM public.field_evidence_source_type_map m WHERE m.raw_source_type = fe.source_type) $f$;

INSERT INTO public.vehicles (id) VALUES ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
-- Legacy rows written before rule 2 (the backfill classifies these).
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value, source_type, raw_extraction_data) VALUES
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'engine', '455', 'bat', NULL),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000b', 'year', '1973', 'nhtsa_vin_decode', NULL),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-00000000000b', 'color', 'red', 'ai_visual', '{"image_id":"img-L"}'),
  ('10000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-00000000000b', 'mileage', '1', 'system_update', NULL);

\ir ../migrations/20261215201500_claim_provenance.sql
\ir ../migrations/20261215201500_claim_provenance.sql

-- 1. The map carries a default role per source type.
SELECT pg_temp.ok('map roles follow method and copied_via',
  (SELECT jsonb_object_agg(raw_source_type, provenance_role) FROM public.field_evidence_source_type_map) =
  '{"bat":"asserted","bat_listing":"asserted","ai_visual":"observed","nhtsa_vin_decode":"inferred","epstein_listing":"copied","system_update":null}'::jsonb);
SELECT pg_temp.ok('legacy rows are untouched by the migration itself', (SELECT count(*) FROM public.field_evidence WHERE provenance_role IS NULL) = 4);

-- 2. New rows default their role from the map; copies and inferences need a derivable origin or stay unclassified.
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value, source_type, raw_extraction_data, document_id) VALUES
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'bat', NULL, NULL),
  ('20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'bat_listing', NULL, NULL),
  ('20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'ai_visual', '{"photo_id":"img-A"}', NULL),
  ('20000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-00000000000a', 'year', '1973', 'nhtsa_vin_decode', NULL, NULL),
  ('20000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-00000000000a', 'year', '1972', 'nhtsa_vin_decode', NULL, '30000000-0000-0000-0000-000000000001');
SELECT pg_temp.ok('a listing row is asserted', (SELECT provenance_role = 'asserted' AND derived_from_source IS NULL FROM public.field_evidence WHERE id = '20000000-0000-0000-0000-000000000001'));
SELECT pg_temp.ok('a vision row is observed', (SELECT provenance_role = 'observed' FROM public.field_evidence WHERE id = '20000000-0000-0000-0000-000000000003'));
SELECT pg_temp.ok('a decode with no origin is not guessed', (SELECT provenance_role IS NULL FROM public.field_evidence WHERE id = '20000000-0000-0000-0000-000000000004'));
SELECT pg_temp.ok('a decode from a document is inferred from it',
  (SELECT provenance_role = 'inferred' AND derived_from_source = 'vehicle_documents:30000000-0000-0000-0000-000000000001' FROM public.field_evidence WHERE id = '20000000-0000-0000-0000-000000000005'));

-- 3. An explicit copy or inference must name its origin, and a named origin claim must exist.
SELECT pg_temp.ok('a copied claim without an origin is rejected', pg_temp.fails(
  $$INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, provenance_role) VALUES ('00000000-0000-0000-0000-00000000000a', 'engine', '351', 'bat', 'copied')$$, '23514'));
SELECT pg_temp.ok('an inferred claim without an origin is rejected', pg_temp.fails(
  $$INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, provenance_role) VALUES ('00000000-0000-0000-0000-00000000000a', 'engine', '352', 'bat', 'inferred')$$, '23514'));
SELECT pg_temp.ok('derived_from must be an existing claim', pg_temp.fails(
  $$INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, provenance_role, derived_from) VALUES ('00000000-0000-0000-0000-00000000000a', 'engine', '353', 'bat', 'copied', gen_random_uuid())$$, '23503'));
INSERT INTO public.field_evidence_source_type_map (raw_source_type, method, artifact_kind, copied_via, basis) VALUES ('forum_repost', 'listing_page', 'social_post', 'forum quoting a listing', 'x');
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value, source_type, provenance_role, derived_from, derived_from_source, raw_extraction_data) VALUES
  ('20000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'epstein_listing', 'copied', '20000000-0000-0000-0000-000000000001', NULL, NULL),
  ('20000000-0000-0000-0000-000000000007', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'forum_repost', 'copied', NULL, 'bat', NULL);
INSERT INTO public.field_evidence_source_type_map (raw_source_type, method, artifact_kind, basis) VALUES ('ocr_reader', 'ai_extraction', 'image', 'x');
INSERT INTO public.field_evidence_source_type_map (raw_source_type, observation_source_slug, method, artifact_kind, basis) VALUES ('vision_v2', 'nuke-vision', 'image_read', 'image', 'x');
UPDATE public.field_evidence_source_type_map SET provenance_role = 'inferred' WHERE raw_source_type = 'ocr_reader';
UPDATE public.field_evidence_source_type_map SET provenance_role = 'observed' WHERE raw_source_type = 'vision_v2';
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value, source_type, raw_extraction_data, assigned_by) VALUES
  ('20000000-0000-0000-0000-000000000008', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'ocr_reader', '{"image_id":"img-A"}', 'run1'),
  ('20000000-0000-0000-0000-000000000009', '00000000-0000-0000-0000-00000000000a', 'engine', '350', 'vision_v2', '{"image_id":"img-B"}', NULL);
SELECT pg_temp.ok('a copy pointing at a claim is accepted', (SELECT provenance_role = 'copied' FROM public.field_evidence WHERE id = '20000000-0000-0000-0000-000000000006'));

-- 4. An unknown source type never fails its writer: it gets a provisional map row, and the hourly assay keeps reporting it.
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type) VALUES ('00000000-0000-0000-0000-00000000000a', 'engine', '350', 'brandnewsite_listing');
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type) VALUES ('00000000-0000-0000-0000-00000000000a', 'engine', '350', 'modification_detected');
SELECT pg_temp.ok('unknown types are registered provisionally', (SELECT count(*) FROM public.field_evidence_source_type_map
  WHERE mapped_by = 'field_evidence_provenance_guard' AND provenance_role IS NULL AND raw_source_type IN ('brandnewsite_listing', 'modification_detected')) = 2);
SELECT array_agg(raw_source_type ORDER BY 1) dbg FROM public.field_evidence_unmapped_source_types();
SELECT pg_temp.ok('provisional types still count as unmapped', (SELECT array_agg(raw_source_type ORDER BY raw_source_type COLLATE "C") FROM public.field_evidence_unmapped_source_types())
  = ARRAY['brandnewsite_listing', 'modification_detected']);
UPDATE public.field_evidence SET source_type = 'renamed_feed' WHERE source_type = 'modification_detected';
SELECT pg_temp.ok('a source_type update is registered too', EXISTS (SELECT 1 FROM public.field_evidence_source_type_map WHERE raw_source_type = 'renamed_feed'));

-- 5. Independent confirmations count origins, not rows.
-- engine=350: bat + bat_listing (publisher bat), a copy of the bat claim, a copy naming bat, an OCR inference from photo A,
-- the vision read of photo A, the vision read of photo B, and two provisional-type rows (their own source each).
SELECT pg_temp.ok('nine claims, five origins', (SELECT claim_rows = 9 AND independent_origins = 5 AND unknown_origin_rows = 0
    AND origins = ARRAY['source:bat', 'source:brandnewsite_listing', 'source:renamed_feed', 'vehicle_images:img-A', 'vehicle_images:img-B']
  FROM public.field_evidence_independent_confirmations('00000000-0000-0000-0000-00000000000a', 'engine') WHERE proposed_value = '350'));
SELECT pg_temp.ok('a decode without an origin is an assertion of its publisher, not a copy', (SELECT origins = ARRAY['source:nhtsa']
  FROM public.field_evidence_independent_confirmations('00000000-0000-0000-0000-00000000000a', 'year') WHERE proposed_value = '1973'));

-- 6. The backfill classifies legacy rows with the write-time rules, then deletes its cursor.
SELECT pg_temp.ok('the cursor exists', EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill'));
SELECT public.field_evidence_provenance_backfill_tick();
SELECT public.field_evidence_provenance_backfill_tick();
SELECT pg_temp.ok('legacy roles: bat asserted, vision observed, decode and system left unclassified',
  (SELECT jsonb_object_agg(id::text, provenance_role) FROM public.field_evidence WHERE id::text LIKE '10000000%') = jsonb_build_object(
    '10000000-0000-0000-0000-000000000001', 'asserted', '10000000-0000-0000-0000-000000000002', NULL,
    '10000000-0000-0000-0000-000000000003', 'observed', '10000000-0000-0000-0000-000000000004', NULL));
SELECT pg_temp.ok('the finished backfill removed its cursor', NOT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill'));
SELECT pg_temp.ok('a tick after completion is a no-op', public.field_evidence_provenance_backfill_tick() IS NULL);
SELECT pg_temp.ok('the trigger function is not callable by API roles', NOT has_function_privilege('anon', 'public.field_evidence_provenance()', 'EXECUTE'));
