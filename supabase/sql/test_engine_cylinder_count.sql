-- Contract for 20261222214500_engine_cylinder_count.sql: a stated cylinder count is kept as a count in
-- vehicle_facet_items (engine.current.family), never as a layout and never as a second witness for one.
-- Run on an empty database named dm_refinement_*: psql -v ON_ERROR_STOP=1 -f supabase/sql/test_engine_cylinder_count.sql
\ir test_vehicle_facet_items.sql
CREATE TABLE IF NOT EXISTS public.canonical_body_styles (canonical_name text PRIMARY KEY, aliases text[], is_active boolean DEFAULT true);
GRANT SELECT ON public.canonical_body_styles TO anon;
\ir ../migrations/20261124194500_facet_key_formats.sql
\ir ../migrations/20261124194900_facet_containment_and_vocabulary.sql
\ir ../migrations/20261124195100_facet_containment_chain.sql
\ir ../migrations/20261124195300_facet_containment_map.sql

INSERT INTO public.vehicles (id, year, make, model, engine_type, engine_size, bore_mm, stroke_mm) VALUES
 ('10000000-0000-0000-0000-0000000000c1', 1970, 'Synthetic', 'Count only', '8-Cylinder', NULL, 101.6, 76.2),
 ('10000000-0000-0000-0000-0000000000c2', 1970, 'Synthetic', 'Repeated', '8 Cylinder', '8 Cylinder', NULL, NULL),
 ('10000000-0000-0000-0000-0000000000c3', 1970, 'Synthetic', 'Layout', '8-Cylinder V8', NULL, NULL, NULL),
 ('10000000-0000-0000-0000-0000000000c4', 1970, 'Synthetic', 'Unstated', 'Unspecified - 0 cylinders', NULL, NULL, NULL);
CREATE TABLE public.t_cyl_before AS SELECT v.id, public.vehicle_facet_items(v.id, NULL) AS doc FROM public.vehicles v;
GRANT SELECT ON public.t_cyl_before TO anon;

\ir ../migrations/20261222214500_engine_cylinder_count.sql
\ir ../migrations/20261222214500_engine_cylinder_count.sql

SET ROLE anon;
DO $$
DECLARE r record; i jsonb;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('8-Cylinder', 8), ('350 8-cylinder', 8), ('3.6L 6-cyl', 6), ('1CYL, 449 CC', 1), ('Twelve cylinder', 12),
    ('inline six-cylinder', 6), ('8 Cylinder 8 Cylinder', 8), ('4 cyl. turbo', 4),
    ('0 cylinders', NULL), ('7 cylinder', NULL), ('350 cylinder', NULL), ('4 or 6 cylinder', NULL), ('4/6-cylinder', NULL), ('289/8-cylinder', 8), ('4 cyl / 6 cyl', NULL),
    ('new 8 cylinder heads', NULL), ('2-cylinder head', NULL), ('V8', NULL), ('5.8 cylinder', NULL), ('', NULL), (NULL, NULL)
  ) x(t, n) LOOP
    PERFORM public.t_assert(public.vehicle_facet_cylinder_count(r.t) IS NOT DISTINCT FROM r.n,
      format('count of %L is %s, expected %s', r.t, public.vehicle_facet_cylinder_count(r.t), r.n));
  END LOOP;

  i := public.t_item('10000000-0000-0000-0000-0000000000c1', 'engine', 'engine.current.family');
  PERFORM public.t_assert(i->>'value' = '8-cylinder' AND i->>'stated' = '8-Cylinder' AND i->>'status' = 'claim', 'a bare count is a claim: ' || i::text);
  i := public.t_item('10000000-0000-0000-0000-0000000000c2', 'engine', 'engine.current.family');
  PERFORM public.t_assert(i->>'value' = '8-cylinder' AND i->>'status' = 'claim', 'a repeated count is one claim: ' || i::text);
  i := public.t_item('10000000-0000-0000-0000-0000000000c3', 'engine', 'engine.current.family');
  PERFORM public.t_assert(i->>'value' NOT LIKE '%-cylinder' AND i->>'status' = 'claim', 'a stated layout wins inside one text: ' || i::text);
  i := public.t_item('10000000-0000-0000-0000-0000000000c4', 'engine', 'engine.current.family');
  PERFORM public.t_assert(i->>'status' = 'missing', 'zero cylinders is not a value: ' || i::text);
  -- Bore, stroke and a count are enough for displacement: pi/4 * 101.6^2 * 76.2 * 8 = 4.94 L.
  PERFORM public.t_assert(EXISTS (SELECT 1 FROM jsonb_array_elements(public.vehicle_facet_items('10000000-0000-0000-0000-0000000000c1', 'engine')) x
    WHERE x->>'facet' = 'derived' AND x->>'status' = 'claim' AND x#>>'{equation,cylinders}' = '8'), 'displacement derived from the count');
  -- Everything the count does not touch reads byte for byte as before.
  PERFORM public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_cyl_before b
    WHERE b.id NOT IN ('10000000-0000-0000-0000-0000000000c1', '10000000-0000-0000-0000-0000000000c2')
      AND public.vehicle_facet_items(b.id, NULL) IS DISTINCT FROM b.doc), 'other vehicles are unchanged');
END $$;
RESET ROLE;

-- Vehicle 1 holds a photo reading of a V8. Beside it a written "8-cylinder" adds nothing, and "6-Cylinder" disagrees.
BEGIN;
UPDATE public.vehicles SET engine_type = NULL WHERE id = '10000000-0000-0000-0000-000000000001';
CREATE TEMP TABLE t_photo_only AS SELECT public.t_item('10000000-0000-0000-0000-000000000001', 'engine', 'engine.current.family') AS i;
UPDATE public.vehicles SET engine_type = '455 8-cylinder' WHERE id = '10000000-0000-0000-0000-000000000001';
SELECT public.t_assert(public.t_item('10000000-0000-0000-0000-000000000001', 'engine', 'engine.current.family') = i,
  'a count is no witness for a layout: ' || public.t_item('10000000-0000-0000-0000-000000000001', 'engine', 'engine.current.family')::text) FROM t_photo_only;
UPDATE public.vehicles SET engine_type = '6 Cylinder 6 Cylinder' WHERE id = '10000000-0000-0000-0000-000000000001';
SELECT public.t_assert(i->>'status' = 'conflict' AND i->>'value' = 'Pontiac V8'
  AND (SELECT array_agg(s->>'value' ORDER BY s->>'value') @> ARRAY['6-cylinder'] FROM jsonb_array_elements(i->'sides') s),
  'a different count is a conflict side: ' || i::text)
FROM (SELECT public.t_item('10000000-0000-0000-0000-000000000001', 'engine', 'engine.current.family') AS i) x;
ROLLBACK;
SELECT 'PASS engine cylinder count' AS result;
