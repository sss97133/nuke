-- builder_rebuild lot class: a builder named only in the listing URL counts too.
--
-- Cause (2026-12-21, after 20261221173000_lot_class_builder_rebuild.sql classed 71 Singer builds): four Singer lots stayed
-- 'car' and kept a $1.5M sale in plain 1990 Porsche 911 comps (get_comps_scored_ungated, hammer, +/-2 years). Their
-- stored model is "911" and their description is empty; the builder is in the auction house's lot URL only, e.g.
-- mecum.com/lots/1168738/1990-porsche-911-by-singer/ (vehicles dbb842e6-f13a-47ce-ad80-7acaa36e733d,
-- 7e49d9ca-a896-4c3f-b2d2-8ed8f57681b8, 393387a3-ef74-4408-a8ea-a927d712b266, 60395e41-87e6-428c-a36b-4d6e9d46e9bc).
--
-- Change: vehicle_lot_class.basis gains 'listing_url'; lot_class_builder_rule gains url_pattern (a pattern over the URL
-- slug); stage_builder_lot_class also reads vehicles.listing_url, after the title and the description, and cites the
-- slug phrase it matched. One run for the rows held; vehicles already classed are skipped, as before.
-- Tables: lot_class_builder_rule (new column, one row updated), vehicle_lot_class (check constraint; new rows). Reads vehicles.
SET statement_timeout = '60s';
SET lock_timeout = '10s';

ALTER TABLE public.vehicle_lot_class DROP CONSTRAINT IF EXISTS vehicle_lot_class_basis_check;
ALTER TABLE public.vehicle_lot_class ADD CONSTRAINT vehicle_lot_class_basis_check
  CHECK (basis = ANY (ARRAY['typed_category'::text, 'title'::text, 'description'::text, 'listing_url'::text]));

ALTER TABLE public.lot_class_builder_rule ADD COLUMN IF NOT EXISTS url_pattern text;
UPDATE public.lot_class_builder_rule SET url_pattern = '(by-singer|singer-dls|porsche-singer|singer-vehicle-design)'
WHERE builder = 'Singer' AND url_pattern IS NULL;

CREATE OR REPLACE FUNCTION public.stage_builder_lot_class(p_run_id text) RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $f$
DECLARE n integer;
BEGIN
  WITH cand AS (
    SELECT DISTINCT ON (v.id) v.id, v.listing_url, x.t, x.f, v.description, r.title_pattern, r.description_pattern, r.url_pattern
    FROM public.lot_class_builder_rule r
    JOIN public.vehicles v ON lower(v.make) = r.make
      AND (v.search_vector @@ plainto_tsquery('english', r.candidate_word)
           OR (r.url_pattern IS NOT NULL AND v.listing_url ~* r.url_pattern))
    CROSS JOIN LATERAL (SELECT
        coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, '') AS t,
        CASE WHEN v.listing_title IS NOT NULL THEN 'vehicles.listing_title' WHEN v.bat_listing_title IS NOT NULL THEN 'vehicles.bat_listing_title'
             WHEN v.title IS NOT NULL THEN 'vehicles.title' ELSE 'vehicles.model' END AS f) x
    ORDER BY v.id, r.builder
  ), hit AS (
    SELECT c.id, c.listing_url,
      CASE WHEN c.t ~* c.title_pattern THEN 'title'
           WHEN coalesce(c.description, '') ~* c.description_pattern THEN 'description'
           WHEN c.url_pattern IS NOT NULL AND coalesce(c.listing_url, '') ~* c.url_pattern THEN 'listing_url' END AS basis,
      CASE WHEN c.t ~* c.title_pattern THEN substring(c.t FROM '(?i)' || c.title_pattern)
           WHEN coalesce(c.description, '') ~* c.description_pattern THEN substring(c.description FROM '(?i)' || c.description_pattern)
           WHEN c.url_pattern IS NOT NULL THEN substring(coalesce(c.listing_url, '') FROM '(?i)' || c.url_pattern) END AS phrase,
      CASE WHEN c.t ~* c.title_pattern THEN c.f
           WHEN coalesce(c.description, '') ~* c.description_pattern THEN 'vehicles.description'
           ELSE 'vehicles.listing_url' END AS fld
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
  'Writes a cited builder_rebuild vehicle_lot_class row for each vehicle a lot_class_builder_rule matches (title, then description, then listing URL slug). Skips vehicles with an active lot class; idempotent per run.';

SELECT public.stage_builder_lot_class('lot_class_builder_url_v1_20261221');
