-- Made-up cars, callers, readings and photos plus production's two provenance readers, for the disposable contracts that compare them.
SET client_min_messages = warning;
\ir ../test_retained_capture_groups.sql
SET client_min_messages = warning;

-- What production has and that fixture lacks: every kind of reading, the redactor, the two readers as they run today.
SELECT format('ALTER TYPE public.observation_kind ADD VALUE IF NOT EXISTS %L', k) FROM unnest(ARRAY['listing','sale_result','comment',
  'bid','sighting','work_record','ownership','specification','provenance','valuation','condition','media','social_mention',
  'expert_opinion','splice','activity','offer','contributor_answer']) k \gexec
SET check_function_bodies = off;
\ir contact_redactor_live_20261223.sql
\ir field_provenance_reader_live_20261224.sql
\ir specs_claims_reader_live_20261224.sql
RESET check_function_bodies;
\ir ../../migrations/20261225005200_specs_claims_redact_contact.sql
GRANT EXECUTE ON FUNCTION public.get_vehicle_specs(uuid[],boolean,jsonb) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.get_vehicle_specs(uuid[],boolean,jsonb) IS 'kept';
COMMENT ON FUNCTION public.get_field_provenance(uuid,text) IS 'kept too';
-- No saved verdicts: the reader falls through to its own checks of a retained reading.
CREATE FUNCTION public.retained_projection_verdicts_for(p_ids uuid[]) RETURNS TABLE(projection_id uuid, admitted boolean)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, NULL::boolean WHERE false $$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean DEFAULT false) RETURNS SETOF jsonb
  LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('vehicle_id', p_vehicle_ids[1], 'model_scope', '{}'::jsonb) $$;

-- Columns and the winner view get_vehicle_specs reads and that fixture has no use for.
ALTER TABLE public.observation_properties ADD COLUMN label text, ADD COLUMN unit text, ADD COLUMN ratified_at timestamptz DEFAULT now();
ALTER TABLE public.vehicle_images ADD COLUMN doc_flag boolean;
SELECT format('CREATE OR REPLACE VIEW public.vehicle_observations AS SELECT q.*, NULL::uuid AS superseded_by FROM (%s) q',
  rtrim(pg_get_viewdef('public.vehicle_observations'::regclass), '; ')) \gexec
ALTER VIEW public.observation_sources RENAME TO capture_source_rows;
CREATE VIEW public.observation_sources AS SELECT s.*, 'fixture'::text AS species, false AS requires_auth FROM public.capture_source_rows s;
-- Every current reading, not one winner per property, so get_vehicle_specs is asked about all of them.
CREATE VIEW public.vehicle_canonical AS SELECT vehicle_id, property_id, id AS observation_id, structured_data
  FROM public.vehicle_observations WHERE property_id IS NOT NULL AND is_superseded IS NOT TRUE;

-- Car 2222: one photo, 1,001 readings of one photo property (over the limit) and three of another, which disagree.
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database
INSERT INTO public.vehicle_images (id, vehicle_id, image_url, source) VALUES
  ('88888888-8888-4888-8888-000000000001', '22222222-2222-2222-2222-222222222222', 'https://fixture.test/2222.jpg', 'user_upload');
INSERT INTO public.fp_base_rows (id, vehicle_id, kind, structured_data, is_superseded, observed_at, confidence_score, property_id, source_id)
SELECT ('88888888-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, '22222222-2222-2222-2222-222222222222', 'condition',
  jsonb_build_object('image_id', '88888888-8888-4888-8888-000000000001', r.property_key,
    CASE WHEN n > 3 THEN 'surface' WHEN n = 3 THEN 'primer' ELSE 'base' END), false,
  '2026-01-01'::timestamptz + n * interval '1 minute', 0.5, r.id, (SELECT id FROM public.observation_sources ORDER BY id LIMIT 1)
FROM generate_series(1, 1004) n
JOIN public.observation_properties r ON r.property_key = CASE WHEN n > 3 THEN 'image_visible_rust_severity' ELSE 'image_visible_paint_stage' END;
-- Car 1111: a comment that says a colour and an amount. 'color' leaves comments out, 'amount' reads them.
INSERT INTO public.fp_base_rows (id, vehicle_id, kind, structured_data, is_superseded, observed_at, confidence_score, source_id)
VALUES ('88888888-0000-4000-8000-000000009999', '11111111-1111-1111-1111-111111111111', 'comment', '{"color": "comment red", "amount": 5}', false,
  '2026-01-01', 0.5, (SELECT id FROM public.observation_sources ORDER BY id LIMIT 1));
INSERT INTO public.wc_fields SELECT 'amount' WHERE NOT EXISTS (SELECT FROM public.wc_fields WHERE field = 'amount');

-- Car 1111: photos a visitor may not see, each cited by a paint reading: sensitive, superseded, duplicate, wrong car, a document.
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database
INSERT INTO public.vehicle_images (id, vehicle_id, image_url, source, is_sensitive, is_superseded, is_duplicate, image_vehicle_match_status, is_document)
SELECT ('88888888-1111-4111-8111-00000000000' || n)::uuid, '11111111-1111-1111-1111-111111111111', 'https://fixture.test/hidden' || n || '.jpg', 'user_upload',
  n = 1, n = 2, n = 3, CASE WHEN n = 4 THEN 'mismatch' END, n = 5 FROM generate_series(1, 5) n;
INSERT INTO public.fp_base_rows (id, vehicle_id, kind, structured_data, is_superseded, observed_at, confidence_score, property_id, source_id)
SELECT ('88888888-1111-4000-8000-00000000000' || n)::uuid, '11111111-1111-1111-1111-111111111111', 'condition',
  jsonb_build_object('image_id', '88888888-1111-4111-8111-00000000000' || n, r.property_key, 'base'), false, '2026-01-02', 0.5, r.id,
  (SELECT id FROM public.observation_sources ORDER BY id LIMIT 1)
FROM generate_series(1, 5) n JOIN public.observation_properties r ON r.property_key = 'image_visible_paint_stage';
