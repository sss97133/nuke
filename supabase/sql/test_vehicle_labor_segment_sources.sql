-- Disposable PG17: vehicle_labor_segment_sources (labor_sources_v1). Builds on the labor reader fixture. Checks: the
-- classifier names receipt lines, photos and other ids; a receipt line is openable only for a tied viewer and only
-- through an active linked receipt link with a page date (retired, unlinked, undated, superseded and duplicate receipts
-- are counted, never returned); an untied viewer gets kinds and counts with no ids; the public function returns one
-- entry per evidence id of the segment (count = the appraisal's evidence_count) and nothing for an unknown segment;
-- anon cannot call the classifier. Synthetic rows only.
\set ON_ERROR_STOP on
\ir test_vehicle_labor_appraisal_names.sql
RESET ROLE;
-- Inputs the reader reads, as stubs (the labor reader fixture has none). Foreign keys as production has them:
-- receipt_items.receipt_id and receipt_vehicle_links.receipt_id -> receipts, receipt_vehicle_links.vehicle_id -> vehicles.
-- guardrail-allow(center-key-fk): receipts.vehicle_id: no foreign key in production (pg_constraint 2026-11-25)
CREATE TABLE IF NOT EXISTS public.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  is_superseded boolean DEFAULT false, duplicate_of uuid);
CREATE TABLE IF NOT EXISTS public.receipt_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_id uuid REFERENCES public.receipts(id) ON DELETE CASCADE, line_number integer);
CREATE TABLE IF NOT EXISTS public.receipt_vehicle_links (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_id uuid REFERENCES public.receipts(id) ON DELETE CASCADE,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE SET NULL, status text, retired_at timestamptz, page_date date);
-- guardrail-allow(center-key-fk): vehicle_images.id: the table's own primary key, not a reference (fixture stub)
CREATE TABLE IF NOT EXISTS public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
\ir ../migrations/20261202024000_labor_segment_sources.sql
\ir ../migrations/20261202024000_labor_segment_sources.sql

DO $$
DECLARE
  car uuid := '10000000-0000-0000-0000-000000000001';
  r_ok uuid := gen_random_uuid(); r_retired uuid := gen_random_uuid(); r_unlinked uuid := gen_random_uuid();
  r_undated uuid := gen_random_uuid(); r_super uuid := gen_random_uuid(); r_dup uuid := gen_random_uuid();
  i_ok uuid := gen_random_uuid(); i_retired uuid := gen_random_uuid(); i_unlinked uuid := gen_random_uuid();
  i_undated uuid := gen_random_uuid(); i_super uuid := gen_random_uuid(); i_dup uuid := gen_random_uuid();
  img uuid := gen_random_uuid(); other uuid := gen_random_uuid();
  ids uuid[]; j jsonb;
BEGIN
  INSERT INTO public.receipts (id, vehicle_id, is_superseded, duplicate_of) VALUES
    (r_ok, car, false, NULL), (r_retired, car, false, NULL), (r_unlinked, car, false, NULL),
    (r_undated, car, false, NULL), (r_super, car, true, NULL), (r_dup, car, false, r_ok);
  INSERT INTO public.receipt_items (id, receipt_id, line_number) VALUES
    (i_ok, r_ok, 3), (i_retired, r_retired, 1), (i_unlinked, r_unlinked, 1),
    (i_undated, r_undated, 1), (i_super, r_super, 1), (i_dup, r_dup, 1);
  INSERT INTO public.receipt_vehicle_links (receipt_id, vehicle_id, status, retired_at, page_date) VALUES
    (r_ok, car, 'linked', NULL, '2025-01-29'),
    (r_retired, car, 'linked', now(), '2025-01-29'),
    (r_unlinked, car, 'proposed', NULL, '2025-01-29'),
    (r_undated, car, 'linked', NULL, NULL),
    (r_super, car, 'linked', NULL, '2025-01-29'),
    (r_dup, car, 'linked', NULL, '2025-01-29');
  INSERT INTO public.vehicle_images (id) VALUES (img);
  ids := ARRAY[i_ok, i_retired, i_unlinked, i_undated, i_super, i_dup, img, other];

  j := public.labor_source_classify(car, ids, true);
  PERFORM public.assert(jsonb_array_length(j -> 'sources') = 8, 'one entry per id');
  PERFORM public.assert((j ->> 'openable_count')::int = 1 AND (j ->> 'unopenable_count')::int = 7, 'only the active linked receipt line opens');
  PERFORM public.assert((j #>> '{sources,0,receipt_id}')::uuid = r_ok AND (j #>> '{sources,0,line_number}')::int = 3
                        AND j #>> '{sources,0,page_date}' = '2025-01-29' AND (j #>> '{sources,0,id}')::uuid = i_ok, 'open entry carries its receipt, line and date');
  PERFORM public.assert(j #>> '{sources,6,kind}' = 'photo' AND j #>> '{sources,7,kind}' = 'other', 'photo and other kinds named');
  PERFORM public.assert(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j -> 'sources') s WHERE s ->> 'openable' = 'false' AND (s ? 'id' OR s ? 'receipt_id')),
                        'a source that does not open returns no id');

  j := public.labor_source_classify(car, ids, false);
  PERFORM public.assert((j ->> 'openable_count')::int = 0 AND (j ->> 'unopenable_count')::int = 8
                        AND NOT (j::text ~ r_ok::text), 'an untied viewer gets counts, never a receipt id');
  PERFORM public.assert((public.labor_source_classify(car, NULL, true) ->> 'unopenable_count')::int = 0, 'no ids, no sources');
END $$;

-- The public function: one entry per evidence id of the segment, per car, for anon.
SET test.auth_role = 'anon';
DO $$
DECLARE r record; a jsonb; s jsonb; n int := 0; j jsonb;
BEGIN
  FOR r IN SELECT id FROM public.vehicles WHERE is_public IS TRUE LOOP
    a := public.vehicle_labor_appraisal(r.id);
    CONTINUE WHEN a IS NULL;
    FOR s IN SELECT x FROM jsonb_array_elements(coalesce(a -> 'segments', '[]'::jsonb)) x LOOP
      j := public.vehicle_labor_segment_sources(r.id, s ->> 'segment');
      PERFORM public.assert(j IS NOT NULL AND j ->> 'tied' = 'false', 'anon is untied: ' || (s ->> 'segment'));
      PERFORM public.assert(jsonb_array_length(j -> 'sources') = jsonb_array_length(coalesce(s -> 'evidence_ids', '[]'::jsonb)), 'one entry per evidence id: ' || (s ->> 'segment'));
      PERFORM public.assert((j ->> 'openable_count')::int = 0, 'anon opens nothing');
      n := n + 1;
    END LOOP;
    PERFORM public.assert(public.vehicle_labor_segment_sources(r.id, 'no_such_segment') IS NULL, 'unknown segment is null');
  END LOOP;
  PERFORM public.assert(n > 0, 'fixture has segments');
  PERFORM public.assert(public.vehicle_labor_segment_sources(gen_random_uuid(), 'engine') IS NULL, 'unknown car is null');
  PERFORM public.assert(has_function_privilege('anon', 'public.vehicle_labor_segment_sources(uuid, text)', 'EXECUTE'), 'anon reads sources');
  PERFORM public.assert(NOT has_function_privilege('anon', 'public.labor_source_classify(uuid, uuid[], boolean)', 'EXECUTE'), 'anon cannot classify');
  PERFORM public.assert(NOT has_function_privilege('authenticated', 'public.labor_source_classify(uuid, uuid[], boolean)', 'EXECUTE'), 'authenticated cannot classify');
END $$;
RESET ROLE;
\echo labor_segment_sources: ok
