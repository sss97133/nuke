-- Contract for 20261201201000_junk_classifier_rows (empty disposable PG17; dependencies stubbed, fixtures synthetic).
-- Asserts: a failed classifier description is not landed; a real description still is; the producer dry run
-- writes nothing; apply backs rows up to superseded_rows, soft-retires them (no DELETE) and frees the unique
-- key so a later good landing can insert; revert restores exactly those rows; privacy-hold / empty_url /
-- 9cf5b7a4 photos are skipped; the migration is idempotent.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PG17 database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TYPE public.vision_gate_status AS ENUM ('approved','pending','rejected_misattributed','rejected_personal','review_needed');
CREATE TABLE public.vehicles(id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id),
  image_url text, is_sensitive boolean DEFAULT false, vision_gate_status public.vision_gate_status,
  ai_processing_status text, ai_scan_metadata jsonb);
CREATE TABLE public.capture_privacy_promote_exclude(image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id), reason text);
CREATE TABLE public.angle_taxonomy(angle_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_key text UNIQUE NOT NULL,
  domain text, display_label text, side_applicability text, deprecated_at timestamptz, created_at timestamptz DEFAULT now(),
  replaced_by_angle_id uuid);
INSERT INTO public.angle_taxonomy(canonical_key, domain) VALUES ('engine.bay', 'engine'), ('exterior.front.center', 'exterior');
CREATE TABLE public.image_descriptions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id),
  vehicle_id uuid REFERENCES public.vehicles(id), description text, description_type text, source text, source_version text, confidence numeric, evidence jsonb);
CREATE TABLE public.photo_extracted_fields(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id),
  field_name text, value text, quote text, confidence numeric, source text, prompt_version text, meta jsonb,
  UNIQUE (image_id, field_name, source));
CREATE TABLE public.photo_text_lines(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id),
  line_idx int, text text, region jsonb, confidence numeric, source text, prompt_version text, UNIQUE (image_id, line_idx, source));
CREATE TABLE public.field_evidence(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), field_name text, proposed_value text,
  source_type text, source_confidence int, extraction_context text, raw_extraction_data jsonb,
  UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.image_angle_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  angle_id uuid, confidence numeric, source text, source_version text, evidence jsonb, observed_at timestamptz DEFAULT now());
CREATE TABLE public.image_camera_position(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), vehicle_id uuid REFERENCES public.vehicles(id),
  subject_key text, azimuth_deg numeric, elevation_deg numeric, distance_mm numeric, confidence numeric, source text,
  source_version text, evidence jsonb, UNIQUE (image_id, subject_key, source, source_version));
CREATE TABLE public.photo_land_progress(image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id), landed_at timestamptz DEFAULT now(), result jsonb);
CREATE TABLE public.superseded_rows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_table text NOT NULL,
  row_id uuid NOT NULL,
  row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(),
  asserted_by text NOT NULL,
  source jsonb NOT NULL,
  reason text NOT NULL,
  restored_at timestamptz
);
CREATE FUNCTION public.photo_plate_code_kind(text) RETURNS TABLE(kind text, code text) LANGUAGE sql AS $f$ SELECT NULL::text, NULL::text WHERE false $f$;
CREATE FUNCTION public.photo_field_not_about_vehicle(text, text, text, text) RETURNS text LANGUAGE sql AS $f$ SELECT NULL::text $f$;

INSERT INTO vehicles VALUES ('11111111-0000-4000-8000-000000000001'), ('9cf5b7a4-0000-4000-8000-000000000003');

INSERT INTO vehicle_images (id, vehicle_id, image_url, is_sensitive, vision_gate_status, ai_processing_status, ai_scan_metadata) VALUES
  ('a0000000-0000-4000-8000-000000000001', '11111111-0000-4000-8000-000000000001', 'https://x/1.jpg', false, 'approved', 'completed',
   '{"classification": {"image_type": "vehicle", "confidence": 0.9, "description": "left side of the car", "v2": {"angle": {"value": "exterior_front"}}}}'),
  ('a0000000-0000-4000-8000-000000000002', '11111111-0000-4000-8000-000000000001', 'https://x/2.jpg', false, 'approved', 'completed',
   '{"classification": {"image_type": "vehicle", "confidence": 0.1, "description": "Classification failed: Gemini API error: 429 Too Many Requests"}}'),
  ('a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001', 'https://x/3.jpg', false, 'approved', 'completed', '{}'),
  ('a0000000-0000-4000-8000-000000000004', '11111111-0000-4000-8000-000000000001', '', false, 'approved', 'completed', '{}'),
  ('a0000000-0000-4000-8000-000000000005', '9cf5b7a4-0000-4000-8000-000000000003', 'https://x/5.jpg', false, 'approved', 'completed', '{}');

INSERT INTO image_descriptions (id, image_id, vehicle_id, description, description_type, source) VALUES
  ('d0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001',
   'Classification failed: Gemini API error: 429 Too Many Requests', 'classifier_v2', 'classifier_v2'),
  ('d0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', '11111111-0000-4000-8000-000000000001',
   'Classification failed: Gemini API error: 429 Too Many Requests', 'classifier_v2', 'classifier_v2'),
  ('d0000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000005', '9cf5b7a4-0000-4000-8000-000000000003',
   'Classification failed: timeout', 'classifier_v2', 'classifier_v2');
INSERT INTO photo_extracted_fields (id, image_id, vehicle_id, field_name, value, source) VALUES
  ('f0000000-0000-4000-8000-000000000031', 'a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001', 'core.image_type', 'vehicle', 'classifier_v2'),
  ('f0000000-0000-4000-8000-000000000032', 'a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001', 'core.angle', 'front', 'classifier_v2'),
  ('f0000000-0000-4000-8000-000000000033', 'a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001', 'paint.color', 'red', 'classifier_v2'),
  ('f0000000-0000-4000-8000-000000000041', 'a0000000-0000-4000-8000-000000000004', '11111111-0000-4000-8000-000000000001', 'core.image_type', 'vehicle', 'classifier_v2');

\ir ../migrations/20261122232000_land_child_vehicle_sync.sql
\ir ../migrations/20261201201000_junk_classifier_rows.sql
\ir ../migrations/20261201201000_junk_classifier_rows.sql

SELECT public.photo_land_classification('a0000000-0000-4000-8000-000000000001', true);
SELECT public.photo_land_classification('a0000000-0000-4000-8000-000000000002', true);

DO $$
DECLARE rec jsonb;
        n_good int;
        n_fail int;
BEGIN
  ASSERT public.photo_classifier_description_is_failed('Classification failed: Gemini API error: 429 Too Many Requests'),
    '429 payload is a failed description';
  ASSERT public.photo_classifier_description_is_failed('Gemini API error: 500'),
    'bare Gemini API error is a failed description';
  ASSERT NOT public.photo_classifier_description_is_failed('left side of the car'),
    'a real description is not failed';

  SELECT count(*) INTO n_good FROM public.image_descriptions
   WHERE image_id = 'a0000000-0000-4000-8000-000000000001' AND description_type = 'classifier_v2'
     AND description = 'left side of the car';
  ASSERT n_good = 1, 'good classification still lands';

  SELECT count(*) INTO n_fail FROM public.image_descriptions
   WHERE image_id = 'a0000000-0000-4000-8000-000000000002';
  ASSERT n_fail = 0, 'failed classification is not stored as a description';

  rec := public.junk_classifier_rows_produce_v1(true, 500, 'test-dry');
  ASSERT (rec->>'dry_run')::boolean AND (rec->>'eligible_descriptions')::int = 1,
    'dry run counts only the unprotected junk description';
  ASSERT (SELECT count(*) FROM public.image_descriptions WHERE is_superseded) = 0, 'dry run writes no retire flag';
  ASSERT (SELECT count(*) FROM public.superseded_rows) = 0, 'dry run writes no backup';

  rec := public.junk_classifier_rows_produce_v1(false, 500, 'test-apply');
  ASSERT (rec->>'descriptions_retired')::int = 1, 'one description retired';
  ASSERT (rec->>'fields_retired')::int = 2, 'only core.* fields on the retired description are retired; paint.color is left';

  ASSERT (SELECT is_superseded AND description_type = 'classifier_v2_retired'
            FROM public.image_descriptions WHERE id = 'd0000000-0000-4000-8000-000000000003'),
    'retired description is flagged and retargeted';
  ASSERT (SELECT count(*) FROM public.image_descriptions
            WHERE id IN ('d0000000-0000-4000-8000-000000000004','d0000000-0000-4000-8000-000000000005')
              AND description_type = 'classifier_v2' AND NOT is_superseded) = 2,
    'empty_url and 9cf5b7a4 rows are not retired';
  ASSERT (SELECT count(*) FROM public.image_descriptions) = 4,
    'no hard delete of descriptions (3 fixtures + 1 good landing)';
  ASSERT (SELECT count(*) FROM public.superseded_rows WHERE restored_at IS NULL) = 3,
    'backup has the description and two core fields';

  INSERT INTO public.photo_extracted_fields (image_id, vehicle_id, field_name, value, source)
  VALUES ('a0000000-0000-4000-8000-000000000003', '11111111-0000-4000-8000-000000000001', 'core.image_type', 'vehicle', 'classifier_v2');
  DELETE FROM public.photo_extracted_fields
   WHERE image_id = 'a0000000-0000-4000-8000-000000000003'
     AND field_name = 'core.image_type'
     AND source = 'classifier_v2'
     AND id <> 'f0000000-0000-4000-8000-000000000031';

  rec := public.junk_classifier_rows_revert_v1('test-apply');
  ASSERT (rec->>'descriptions_restored')::int = 1 AND (rec->>'fields_restored')::int = 2, 'revert restores the run';
  ASSERT (SELECT description_type = 'classifier_v2' AND NOT is_superseded
            FROM public.image_descriptions WHERE id = 'd0000000-0000-4000-8000-000000000003'),
    'reverted description is live again';
  ASSERT (SELECT source = 'classifier_v2' AND NOT is_superseded
            FROM public.photo_extracted_fields WHERE id = 'f0000000-0000-4000-8000-000000000031'),
    'reverted field is live again';
  ASSERT NOT has_function_privilege('anon', 'public.junk_classifier_rows_produce_v1(boolean,integer,text)', 'EXECUTE'),
    'anon cannot execute the producer';
END $$;
\echo junk_classifier_rows: ok
