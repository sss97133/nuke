-- stage_builder_lot_class: plan each rule's candidate reads with its patterns as literals, so the run fits its budget.
--
-- Cause (2026-12-21): 20261221190500_lot_class_builder_listing_url.sql applied every statement but its last, the run,
-- which hit the migration's 60 s statement_timeout (supabase-deploy run 50878224559). Its writer joined vehicles to the
-- rule table on "search_vector @@ word OR listing_url ~* pattern"; with the OR and the pattern read from a column, the
-- text-search index was not used. Measured on production the same day with literal values: the text-search candidates
-- (lower(make) = 'porsche' AND search_vector @@ 'singer') take 2.0 s (122 rows), the URL candidates (lower(make) =
-- 'porsche' AND listing_url ~* pattern) take 7.5 s (43 rows); the same reads through a lateral join on the rule columns
-- passed 10 s.
--
-- Change: the writer loops over the rules and runs two INSERTs per rule through EXECUTE format(), the make, word and
-- patterns as literals: first the text-search candidates (title, then description, then URL slug), then URL-only
-- candidates. Same rows, same citations, same skip of vehicles with an active lot class. Then the run 190500 missed.
-- Tables: vehicle_lot_class (new rows, about 4). Reads lot_class_builder_rule, vehicles.
SET statement_timeout = '60s';
SET lock_timeout = '10s';

CREATE OR REPLACE FUNCTION public.stage_builder_lot_class(p_run_id text) RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $f$
DECLARE
  r public.lot_class_builder_rule%ROWTYPE;
  n integer := 0;
  k integer;
  v_filter text;
  v_tpl constant text := $q$
    WITH cand AS (
      SELECT v.id, v.listing_url, v.description,
        coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, '') AS t,
        CASE WHEN v.listing_title IS NOT NULL THEN 'vehicles.listing_title' WHEN v.bat_listing_title IS NOT NULL THEN 'vehicles.bat_listing_title'
             WHEN v.title IS NOT NULL THEN 'vehicles.title' ELSE 'vehicles.model' END AS f
      FROM public.vehicles v
      WHERE lower(v.make) = %1$L AND %2$s
    ), hit AS (
      SELECT c.id, c.listing_url,
        CASE WHEN c.t ~* %3$L THEN 'title'
             WHEN coalesce(c.description, '') ~* %4$L THEN 'description'
             WHEN %5$L IS NOT NULL AND coalesce(c.listing_url, '') ~* %5$L THEN 'listing_url' END AS basis,
        CASE WHEN c.t ~* %3$L THEN substring(c.t FROM '(?i)' || %3$L)
             WHEN coalesce(c.description, '') ~* %4$L THEN substring(c.description FROM '(?i)' || %4$L)
             WHEN %5$L IS NOT NULL THEN substring(coalesce(c.listing_url, '') FROM '(?i)' || %5$L) END AS phrase,
        CASE WHEN c.t ~* %3$L THEN c.f
             WHEN coalesce(c.description, '') ~* %4$L THEN 'vehicles.description'
             ELSE 'vehicles.listing_url' END AS fld
      FROM cand c
    )
    INSERT INTO public.vehicle_lot_class (vehicle_id, run_id, lot_class, basis, cited_phrase, source_field, source_url)
    SELECT h.id, %6$L, 'builder_rebuild', h.basis, h.phrase, h.fld, h.listing_url
    FROM hit h
    WHERE h.basis IS NOT NULL AND h.phrase IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class o WHERE o.vehicle_id = h.id AND o.retired_at IS NULL)
    ON CONFLICT DO NOTHING $q$;
BEGIN
  FOR r IN SELECT * FROM public.lot_class_builder_rule ORDER BY builder LOOP
    FOREACH v_filter IN ARRAY ARRAY[
        format('v.search_vector @@ plainto_tsquery(%L, %L)', 'english', r.candidate_word),
        CASE WHEN r.url_pattern IS NOT NULL THEN format('v.listing_url ~* %L', r.url_pattern) END] LOOP
      CONTINUE WHEN v_filter IS NULL;
      EXECUTE format(v_tpl, r.make, v_filter, r.title_pattern, r.description_pattern, r.url_pattern, p_run_id);
      GET DIAGNOSTICS k = ROW_COUNT;
      n := n + k;
    END LOOP;
  END LOOP;
  RETURN n;
END $f$;
REVOKE ALL ON FUNCTION public.stage_builder_lot_class(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage_builder_lot_class(text) TO service_role;
COMMENT ON FUNCTION public.stage_builder_lot_class(text) IS
  'Writes a cited builder_rebuild vehicle_lot_class row for each vehicle a lot_class_builder_rule matches (title, then description, then listing URL slug). Each rule''s two candidate reads run with literal patterns. Skips vehicles with an active lot class; idempotent per run.';

SELECT public.stage_builder_lot_class('lot_class_builder_url_v1_20261221');
