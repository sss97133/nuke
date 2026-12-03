-- Trigram index on vehicle_place_search.words for search_vehicles_region's word key (20261203040500). Built
-- CONCURRENTLY, outside a transaction: the fold takes trigger writes from every listing location row. Public rows only,
-- the only rows the reader reads.
-- Lock wait: a concurrent build waits, one transaction at a time, for every transaction in the database holding an older
-- snapshot, not only writers on this table. The first apply (run 47031932305, 2026-12-03 04:05Z) hit a 90 s
-- lock_timeout while other jobs ran their 55-240 s statement budgets under IO load. 300 s outlasts the longest budget
-- measured (pricing-v2-score, 240 s). The build holds only SHARE UPDATE EXCLUSIVE, so reads and writes continue.
-- Tables touched: vehicle_place_search (one index).
SET lock_timeout = '300s';
SET statement_timeout = '900s';
SET maintenance_work_mem = '256MB';
-- The failed first apply left an INVALID index of this name. Drop it concurrently (a plain DROP would queue an
-- ACCESS EXCLUSIVE lock in front of readers). The index was never valid, so nothing reads it.
DROP INDEX CONCURRENTLY IF EXISTS public.vehicle_place_search_words_trgm;
CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_place_search_words_trgm
  ON public.vehicle_place_search USING gin (words public.gin_trgm_ops)
  WHERE is_public;
