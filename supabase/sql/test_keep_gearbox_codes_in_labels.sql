-- Fresh disposable PG17 only. Exercise the real aggregate, under the
-- anonymous role, and compare the entire strip with just this label masked.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
\ir test_vehicle_facet_items.sql
UPDATE public.vehicles SET transmission='7-Speed M-DCT Dual-Clutch'
WHERE id='10000000-0000-0000-0000-000000000002';
CREATE VIEW public.fixture_strip WITH (security_invoker=true) AS
 SELECT seq, f->>'dimension' AS dimension, f->>'label' AS label, f-'label' AS other
 FROM jsonb_array_elements(public.vehicle_profile_read('10000000-0000-0000-0000-000000000002')->'sections') s,
      jsonb_array_elements(s->'facets') WITH ORDINALITY AS parts(f,seq)
 WHERE s->>'kind'='strip';
GRANT SELECT ON public.fixture_strip TO anon;
SET ROLE anon;
CREATE TEMP TABLE pre_label AS SELECT * FROM public.fixture_strip;
SELECT public.t_assert((SELECT label='7-speed M-dct Dual-clutch' FROM pre_label WHERE dimension='transmission'),
   'fixture exposes a broken compound code before repair');
RESET ROLE;
\ir ../migrations/20261222051215_keep_gearbox_codes_in_labels.sql
\ir ../migrations/20261222051215_keep_gearbox_codes_in_labels.sql
SET ROLE anon;
SELECT public.t_assert((SELECT label='7-speed M-DCT Dual-clutch' FROM public.fixture_strip WHERE dimension='transmission'),
  'retain M-DCT with existing title case around it');
SELECT public.t_assert(NOT EXISTS (
  SELECT FROM pre_label p FULL JOIN public.fixture_strip f USING(dimension)
  WHERE p.seq IS DISTINCT FROM f.seq OR p.other IS DISTINCT FROM f.other
    OR (p.dimension <> 'transmission' AND p.label IS DISTINCT FROM f.label)),
  'same members, same item order and other labels');
SELECT public.t_assert(public.vehicle_profile_read('10000000-0000-0000-0000-000000000004') IS NULL,
  'private profile stays private');
RESET ROLE;
UPDATE public.vehicles SET transmission='4L60E 10L80 700R4 TH350 G50/52 PDK w/OD 6-SPEED MANUAL'
WHERE id='10000000-0000-0000-0000-000000000002';
SET ROLE anon;
SELECT public.t_assert((SELECT label='4L60E 10L80 700R4 TH350 G50/52 PDK w/OD 6-speed Manual'
  FROM public.fixture_strip WHERE dimension='transmission'), 'keep source codes while formatting ordinary words');
RESET ROLE;
