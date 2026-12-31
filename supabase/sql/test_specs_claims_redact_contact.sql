-- Contract for 20261225005200_specs_claims_redact_contact and its undo. Run by scripts/ci/run-db-contracts.sh.
-- Production's get_vehicle_specs(uuid[], boolean, jsonb) and production's redactor, over made-up rows.
-- Checked: a phone number and an email leave every quoted field; an ordinary sentence, a ten-digit VIN, a year and a
-- mileage stay as they are; the listing history shows no ad text; everything else in the answer, paging included, is
-- the same before and after; a rule table with nothing enabled withholds; replay, refusal and undo.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;

CREATE TYPE public.observation_kind AS ENUM ('listing', 'specification', 'condition');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id),
  status text, listing_kind text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), is_sensitive boolean, is_document boolean, doc_flag boolean);
-- Property IDs appear in the answer checked for the synthetic contact fragment
-- below. A random UUID can contain 555 even when every word was withheld.
CREATE TEMP SEQUENCE fixture_property_id;
CREATE TABLE public.observation_properties (
  id uuid PRIMARY KEY DEFAULT ('20000000-0000-4000-8000-' || lpad(nextval('fixture_property_id')::text, 12, '0'))::uuid,
  namespace text DEFAULT 'core',
  property_key text, label text, data_type text, unit text, discriminator_key text,
  applies_to_kinds public.observation_kind[] DEFAULT '{specification,condition}', ratified_at timestamptz DEFAULT now(), deprecated_at timestamptz);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text, species text, requires_auth boolean,
  supported_observations public.observation_kind[]);
CREATE TABLE public.listing_page_snapshots (id uuid PRIMARY KEY, platform text, listing_url text, success boolean, http_status int,
  html_sha256 text, metadata jsonb, fetched_at timestamptz, created_at timestamptz);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_id uuid, source_url text, source_observation_id uuid REFERENCES public.vehicle_observations(id),
  property_id uuid, kind public.observation_kind DEFAULT 'specification', structured_data jsonb, extraction_method text, agent_model text,
  confidence_score numeric DEFAULT 0.7, observed_at timestamptz DEFAULT '2026-01-02', ingested_at timestamptz DEFAULT '2026-01-03',
  is_superseded boolean DEFAULT false, superseded_by uuid, subject_type text DEFAULT 'vehicle', subject_id uuid,
  submitted_by_user_id uuid, raw_source_ref text, extraction_metadata jsonb, content_text text);
-- Production's view also picks one winner per property. Here every reading but the marked second one is a winner.
CREATE VIEW public.vehicle_canonical AS SELECT vehicle_id, property_id, id AS observation_id, structured_data
  FROM public.vehicle_observations WHERE property_id IS NOT NULL AND NOT structured_data ? 'second';
CREATE FUNCTION public.observation_is_public(public.observation_kind, jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;
CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('image_observations', jsonb_agg(jsonb_build_object('observation_id', o.id, 'image_id', o.structured_data->>'image_id') ORDER BY o.id))
  FROM public.vehicle_observations o JOIN public.observation_properties r ON r.id = o.property_id
  WHERE o.vehicle_id = p_vehicle_id AND r.property_key = p_field $$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean DEFAULT false) RETURNS SETOF jsonb
  LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('vehicle_id', p_vehicle_ids[1], 'model_scope', '{}'::jsonb) $$;

-- The redactor and its rules as production has them. Its other two functions read tables this fixture does not have.
SET check_function_bodies = off;
\ir helpers/contact_redactor_live_20261223.sql
RESET check_function_bodies;
\ir helpers/specs_claims_reader_live_20261224.sql
GRANT EXECUTE ON FUNCTION public.get_vehicle_specs(uuid[],boolean,jsonb) TO anon;
COMMENT ON FUNCTION public.get_vehicle_specs(uuid[],boolean,jsonb) IS 'kept';

INSERT INTO public.vehicles (id, is_public) VALUES ('10000000-0000-4000-8000-000000000001', true);
INSERT INTO public.vehicle_images (id, vehicle_id) VALUES ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001');
INSERT INTO public.observation_properties (property_key, data_type, discriminator_key) VALUES
  ('model', 'string', NULL), ('make', 'string', NULL), ('vin', 'string', NULL), ('year', 'integer', NULL), ('trim', 'string', NULL),
  ('mileage_miles', 'integer', NULL), ('body_style', 'string', NULL), ('transmission_type', 'enum', NULL),
  ('image_visible_badge_text', 'string', 'image_id'), ('image_spid_rpo_codes', 'jsonb', 'image_id');
INSERT INTO public.observation_sources VALUES
  ('50000000-0000-4000-8000-000000000001', 'example', 'example', false, NULL),
  ('892f9062-8d05-4281-8119-9a197135d593', 'collecting-cars', 'timed_auction', false, '{listing}');
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database
INSERT INTO public.vehicle_observations (id, vehicle_id, source_id, property_id, structured_data)
SELECT ('30000000-0000-4000-8000-0000000000' || n)::uuid, '10000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001',
  (SELECT id FROM public.observation_properties WHERE property_key = k), d::jsonb
FROM (VALUES
  ('01', 'model', '{"model": "Coupe", "source_value": "Coupe, call (202) 555-0143 today", "claim_role": "source_claim"}'),
  ('02', 'make', '{"make": "Example", "source_value": "Example, write seller@example.com", "limitation": "Seller 202-555-0143 says so"}'),
  ('03', 'vin', '{"vin": "1234567890", "source_value": "1234567890"}'),
  ('14', 'vin', '{"vin": "1234567899", "source_value": "1234567899", "second": true}'),
  ('04', 'year', '{"year": 1971, "source_value": 71, "normalization_version": "example_v1"}'),
  ('05', 'body_style', '{"body_style": "Coupe", "source_value": "This 1971 Example coupe shows 45,000 miles", "limitation": "Read from the ad."}'),
  ('06', 'trim', '{"trim": "Sport 202.555.0143", "source_value": "Sport 202.555.0143"}'),
  ('07', 'mileage_miles', '{"mileage_miles": 45000, "source_value": {"text": "45,000 miles, 2025550143"}}'),
  ('08', 'transmission_type', '{"transmission_type": "manual", "source_value": "https://example.com/listing/2025550143"}'),
  ('11', 'image_visible_badge_text', '{"image_visible_badge_text": "Dealer 202-555-0143", "image_id": "40000000-0000-4000-8000-000000000001"}'),
  ('12', 'image_visible_badge_text', '{"image_visible_badge_text": "Dealer (202) 555-0144", "image_id": "40000000-0000-4000-8000-000000000001", "second": true}'),
  ('13', 'image_spid_rpo_codes', '{"image_spid_rpo_codes": ["L82", "Z49"], "image_id": "40000000-0000-4000-8000-000000000001"}')
) x(n, k, d);
-- One listing capture with contact details in every field the history could take words from.
INSERT INTO public.listing_page_snapshots VALUES ('60000000-0000-4000-8000-000000000001', 'collectingcars',
  'https://collectingcars.com/for-sale/example', true, 200, repeat('a', 64), '{}', '2026-01-02', '2026-01-02');
INSERT INTO public.vehicle_observations (id, vehicle_id, source_id, source_url, kind, structured_data, extraction_method, raw_source_ref,
  extraction_metadata, content_text) VALUES ('30000000-0000-4000-8000-000000000021', '10000000-0000-4000-8000-000000000001',
  '892f9062-8d05-4281-8119-9a197135d593', 'https://collectingcars.com/for-sale/example', 'listing',
  '{"url": "https://collectingcars.com/for-sale/example", "listing_url": "https://collectingcars.com/for-sale/example", "listing_id": "77",
    "lot_type": "car", "source_claims_only": true, "capture_kind": "listing_page", "stage": "sold", "sale_outcome": "sold", "price_kind": "sold",
    "price_amount": 100, "currency": "seller@example.com", "mileage_raw": "100 miles, call 202-555-0143", "mileage_unit": "mi",
    "sold_at": "call 202-555-0143", "bid_count": 3, "title": "call 202-555-0143"}', 'cc_native_listing_v1',
  'listing_page_snapshots:60000000-0000-4000-8000-000000000001',
  jsonb_build_object('source_capture', jsonb_build_object('snapshot_id', '60000000-0000-4000-8000-000000000001', 'sha256', repeat('a', 64),
    'source_url', 'https://collectingcars.com/for-sale/example', 'source_read_at', '2026-01-02')), 'call 202-555-0143');

CREATE FUNCTION pg_temp.ok(label text, passed boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE INFO 'PASS %', label; END $$;
CREATE FUNCTION pg_temp.specs(cur jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT r FROM public.get_vehicle_specs('{10000000-0000-4000-8000-000000000001}'::uuid[], true, cur) r $$;
CREATE FUNCTION pg_temp.claim(r jsonb, k text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT c FROM jsonb_array_elements(r->'typed_claims') c WHERE c->>'property_key' = k $$;
-- The answer without the words that may change.
CREATE FUNCTION pg_temp.rest(r jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_set(r, '{typed_claims}', (SELECT jsonb_agg((c - 'value' - 'alternative_readings') #- '{qualifiers,source_value}' #- '{qualifiers,limitation}' ORDER BY n)
    FROM jsonb_array_elements(r->'typed_claims') WITH ORDINALITY x(c, n))) $$;
CREATE FUNCTION pg_temp.meta() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', proconfig::text, proacl::text, proowner, prosecdef, provolatile, obj_description(oid)) FROM pg_proc
  WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure $$;

CREATE TEMP TABLE before AS SELECT pg_temp.specs() r, pg_temp.specs('{"limit":3}') p, pg_temp.meta() m;
SELECT pg_temp.ok('before: phone numbers and an email show', r::text ~ '555\D{0,2}01\d\d' AND r::text ~ 'seller@') FROM before;
SELECT pg_temp.ok('the fixture has ten claims and one listing', jsonb_array_length(r->'typed_claims') = 10
  AND jsonb_array_length(r#>'{native_listing_history,entries}') = 1) FROM before;

\ir ../migrations/20261225005200_specs_claims_redact_contact.sql
CREATE TEMP TABLE after AS SELECT pg_temp.specs() r, pg_temp.specs('{"limit":3}') p, pg_temp.meta() m;
SELECT pg_temp.ok('a phone number leaves the quote and the words around it stay',
  pg_temp.claim(r, 'model')#>>'{qualifiers,source_value}' = 'Coupe, call [contact through Nuke] today') FROM after;
SELECT pg_temp.ok('an email leaves the quote', pg_temp.claim(r, 'make')#>>'{qualifiers,source_value}' = 'Example, write [contact through Nuke]') FROM after;
SELECT pg_temp.ok('a phone number leaves the limitation', pg_temp.claim(r, 'make')#>>'{qualifiers,limitation}' = 'Seller [contact through Nuke] says so') FROM after;
SELECT pg_temp.ok('a phone number leaves a text value and the quote equal to it', pg_temp.claim(r, 'trim')->>'value' = 'Sport [contact through Nuke]'
  AND pg_temp.claim(r, 'trim')#>>'{qualifiers,source_value}' = 'Sport [contact through Nuke]') FROM after;
SELECT pg_temp.ok('a phone number leaves badge text and its other reading, which stay disputed',
  pg_temp.claim(r, 'image_visible_badge_text')->>'value' = 'Dealer [contact through Nuke]' AND pg_temp.claim(r, 'image_visible_badge_text')->>'evidence_state' = 'disputed'
  AND pg_temp.claim(r, 'image_visible_badge_text')#>>'{alternative_readings,0,value}' = 'Dealer [contact through Nuke]') FROM after;
SELECT pg_temp.ok('a phone number inside a structured quote leaves', pg_temp.claim(r, 'mileage_miles')#>>'{qualifiers,source_value,text}' = '45,000 miles, [contact through Nuke]') FROM after;
SELECT pg_temp.ok('a ten-digit VIN stays, and so does the quote equal to it', pg_temp.claim(r, 'vin')->>'value' = '1234567890'
  AND pg_temp.claim(r, 'vin')#>>'{qualifiers,source_value}' = '1234567890') FROM after;
-- Other readings are listed for photo properties only, so their redaction needs no VIN exception.
SELECT pg_temp.ok('a second VIN reading is not listed, before or after', pg_temp.claim(a.r, 'vin')->'alternative_readings' = '[]'
  AND pg_temp.claim(b.r, 'vin')->'alternative_readings' = '[]') FROM after a, before b;
SET ROLE anon;
SELECT r AS anon_answer FROM public.get_vehicle_specs('{10000000-0000-4000-8000-000000000001}'::uuid[], true, '{}') r \gset
RESET ROLE;
SELECT pg_temp.ok('a signed-out visitor gets the same redacted answer', :'anon_answer'::jsonb = r) FROM after;
-- The whole number, not 555 alone: a random id or a clock can hold those three digits.
SELECT pg_temp.ok('no contact detail is left outside the listing link', regexp_replace(r::text, 'https?://[^"]+', '', 'g') !~ '555\D{0,2}01\d\d|seller@') FROM after;
SELECT pg_temp.ok('ordinary words, a year, a mileage, a link, option codes and the listing history are untouched',
  (SELECT bool_and(pg_temp.claim(a.r, k) = pg_temp.claim(b.r, k)) FROM unnest(ARRAY['vin', 'year', 'body_style', 'transmission_type', 'image_spid_rpo_codes']) k)
  AND a.r->'native_listing_history' = b.r->'native_listing_history' AND pg_temp.claim(a.r, 'mileage_miles')->'value' = '45000') FROM after a, before b;
SELECT pg_temp.ok('everything else is the same, a page included', pg_temp.rest(a.r) = pg_temp.rest(b.r) AND pg_temp.rest(a.p) = pg_temp.rest(b.p)
  AND a.p#>>'{claim_page,next_after}' IS NOT NULL) FROM after a, before b;
SELECT pg_temp.ok('settings, grants, owner and comment stay', a.m = b.m) FROM after a, before b;

BEGIN;
UPDATE public.contact_redaction_rules SET enabled = false;
SELECT pg_temp.ok('with no rule enabled the words are withheld, never shown raw', regexp_replace(pg_temp.specs()::text, 'https?://[^"]+', '', 'g') !~ '555|seller@');
ROLLBACK;

CREATE TEMP TABLE row_version AS SELECT xmin::text x FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure;
DROP FUNCTION pg_temp.swap_once(text, text, text);
\ir ../migrations/20261225005200_specs_claims_redact_contact.sql
SELECT pg_temp.ok('a replay writes nothing', x = (SELECT xmin::text FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure)) FROM row_version;

DROP FUNCTION pg_temp.swap_once(text, text, text);
\ir ../rollbacks/20261225005200_specs_claims_redact_contact_down.sql
SELECT pg_temp.ok('the undo restores the definition and its answers', pg_temp.specs() = r AND pg_temp.meta() = m
  AND (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure) = '326797cee778d682867f79cfc6551da7') FROM before;

DO $$ DECLARE d text := pg_get_functiondef('public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure);
BEGIN EXECUTE replace(d, 'BETWEEN 1 AND 200', 'BETWEEN 1 AND 199'); END $$;
DROP FUNCTION pg_temp.swap_once(text, text, text);
\set ON_ERROR_STOP off
\ir ../migrations/20261225005200_specs_claims_redact_contact.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a changed function is refused and left alone', prosrc LIKE '%BETWEEN 1 AND 199%' AND prosrc NOT LIKE '%specs_claims_contact_v1%')
FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure;
SELECT 'specs claims redact contact: all passed';
