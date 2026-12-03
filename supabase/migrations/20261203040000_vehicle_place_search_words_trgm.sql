-- Trigram index on vehicle_place_search.words for search_vehicles_region's word key (20261203040500). Built
-- CONCURRENTLY, outside a transaction: the fold takes trigger writes from every listing location row. Public rows only,
-- the only rows the reader reads. lock_timeout 90 s outlasts a walk batch (up to 60 s measured under load), which the
-- build must wait out.
-- Tables touched: vehicle_place_search (one index).
SET lock_timeout = '90s';
SET statement_timeout = '600s';
SET maintenance_work_mem = '256MB';
DO $drop_invalid$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.vehicle_place_search_words_trgm') AND NOT indisvalid) THEN
    DROP INDEX public.vehicle_place_search_words_trgm;
  END IF;
END
$drop_invalid$;
CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_place_search_words_trgm
  ON public.vehicle_place_search USING gin (words public.gin_trgm_ops)
  WHERE is_public;
