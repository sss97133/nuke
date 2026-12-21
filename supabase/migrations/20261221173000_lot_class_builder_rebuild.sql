-- lot class builder_rebuild: a car rebuilt by a named builder whose work sells as its own market (Singer) is compared
-- only with that market, never as the donor model.
--
-- Cause (2026-12-21): comps for a plain 1990 Porsche 911 (get_comps_scored_ungated, hammer, +/-2 years, 60 rows) held
-- 7 sales of $500k and more, up to $1.5M, Singer builds among them; the median of those 60 was $103,500. The $2.8M Singer
-- DLS (vehicle 1aa8abfc-4fa1-4e75-9b41-98a557e300c1) is stored as a "1989 PORSCHE 911 Carrera": the record is right, the
-- builder is named only in its description. On 2026-12-21, 71 Porsches match the rule below (67 public, none with a
-- lot class), every sold one at $857,500 or more; the 51 left only mention Singer in passing: Norbert Singer, Porsche's
-- race engineer (924 GTP, 911 GT1, Carrera RS), a Gemballa, "in the style of".
--
-- Change, through the existing like-with-like gate (20261028120000_lot_class_gate.sql: comps share the subject's
-- lot class, and a car with no active vehicle_lot_class row is 'car'):
--   1. lot_class_t gains 'builder_rebuild'; vehicle_lot_class.basis gains 'description' (the cited field is named).
--   2. lot_class_builder_rule: one rule row per builder (make, the word that finds candidates in search_vector, a title
--      pattern and a description pattern, and the evidence for the rule).
--   3. stage_builder_lot_class(run_id): writes a cited vehicle_lot_class row for each matching vehicle, the title before
--      the description; never touches a vehicle with an active row from another run; a second run adds nothing.
--   4. One run here, for the rows already held.
-- Not covered: no job reruns it, as for the other lot classes (their runs are dated 2026-10-25 and 2026-11-15); a Singer
-- listed after this run is a 'car' until stage_builder_lot_class runs again.
--
-- Tables: lot_class_builder_rule (new; registered in reference_table_registry), vehicle_lot_class (check constraint; new rows). Reads vehicles.
-- Each statement commits on its own (supabase-deploy applies files without -1), so the new enum value is usable below.
SET statement_timeout = '60s';
SET lock_timeout = '10s';

ALTER TYPE public.lot_class_t ADD VALUE IF NOT EXISTS 'builder_rebuild';

ALTER TABLE public.vehicle_lot_class DROP CONSTRAINT IF EXISTS vehicle_lot_class_basis_check;
ALTER TABLE public.vehicle_lot_class ADD CONSTRAINT vehicle_lot_class_basis_check
  CHECK (basis = ANY (ARRAY['typed_category'::text, 'title'::text, 'description'::text]));

CREATE TABLE IF NOT EXISTS public.lot_class_builder_rule (
  builder text PRIMARY KEY,
  make text NOT NULL,
  candidate_word text NOT NULL,
  title_pattern text NOT NULL,
  description_pattern text NOT NULL,
  evidence text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.lot_class_builder_rule ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lot_class_builder_rule FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.lot_class_builder_rule TO service_role;
-- A rule table cites its evidence (20261215204500_reference_citations.sql): enforced, so a rule row needs non-blank evidence.
DO $r$ BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('lot_class_builder_rule', 'enforced', 'policy', 'evidence');
  END IF;
END $r$;
COMMENT ON TABLE public.lot_class_builder_rule IS
  'Builders whose rebuilds sell as their own market. stage_builder_lot_class gives a matching vehicle (same make, title or description pattern) the builder_rebuild lot class, so comps compare it only with other rebuilds.';

INSERT INTO public.lot_class_builder_rule (builder, make, candidate_word, title_pattern, description_pattern, evidence) VALUES
  ('Singer', 'porsche', 'singer',
   '\m(reimagined( by)? singer|singer reimagined|by singer|singer dls|singer vehicle design)\M',
   '(modified by singer vehicle design|by singer vehicle design|reimagined by singer|singer reimagined|singer dynamics and lightweight|rebuilt by singer|study"? by singer)',
   '2026-12-21: 71 Porsches match, every sold one at $857,500 to $3,085,000, against a $103,500 median for 1990 911 comps')
ON CONFLICT (builder) DO NOTHING;

CREATE OR REPLACE FUNCTION public.stage_builder_lot_class(p_run_id text) RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $f$
DECLARE n integer;
BEGIN
  WITH cand AS (
    SELECT DISTINCT ON (v.id) v.id, v.listing_url, x.t, x.f, v.description, r.title_pattern, r.description_pattern
    FROM public.lot_class_builder_rule r
    JOIN public.vehicles v ON lower(v.make) = r.make AND v.search_vector @@ plainto_tsquery('english', r.candidate_word)
    CROSS JOIN LATERAL (SELECT
        coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, '') AS t,
        CASE WHEN v.listing_title IS NOT NULL THEN 'vehicles.listing_title' WHEN v.bat_listing_title IS NOT NULL THEN 'vehicles.bat_listing_title'
             WHEN v.title IS NOT NULL THEN 'vehicles.title' ELSE 'vehicles.model' END AS f) x
    ORDER BY v.id, r.builder
  ), hit AS (
    SELECT c.id, c.listing_url,
      CASE WHEN c.t ~* c.title_pattern THEN 'title' WHEN coalesce(c.description, '') ~* c.description_pattern THEN 'description' END AS basis,
      CASE WHEN c.t ~* c.title_pattern THEN substring(c.t FROM '(?i)' || c.title_pattern)
           ELSE substring(coalesce(c.description, '') FROM '(?i)' || c.description_pattern) END AS phrase,
      CASE WHEN c.t ~* c.title_pattern THEN c.f ELSE 'vehicles.description' END AS fld
    FROM cand c
  )
  INSERT INTO public.vehicle_lot_class (vehicle_id, run_id, lot_class, basis, cited_phrase, source_field, source_url)
  SELECT h.id, p_run_id, 'builder_rebuild', h.basis, h.phrase, h.fld, h.listing_url
  FROM hit h
  WHERE h.basis IS NOT NULL AND h.phrase IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class o WHERE o.vehicle_id = h.id AND o.retired_at IS NULL)
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $f$;
REVOKE ALL ON FUNCTION public.stage_builder_lot_class(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage_builder_lot_class(text) TO service_role;
COMMENT ON FUNCTION public.stage_builder_lot_class(text) IS
  'Writes a cited builder_rebuild vehicle_lot_class row for each vehicle a lot_class_builder_rule matches (title first, then description). Skips vehicles with an active lot class; idempotent per run.';

SELECT public.stage_builder_lot_class('lot_class_builder_v1_20261221');
