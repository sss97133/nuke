-- vehicles: make and status of public rows, by id.
--
-- Why: map_zip_counts looks up each located vehicle's make and status. On a cold disk those lookups were most of the
-- call: 20,943 of them at 1.3 ms each for Maricopa (EXPLAIN ANALYZE, 2026-12-25), because each one opened a page of a
-- 345,342-page table. With make and status in the index the table is not read, apart from pages changed since the last
-- vacuum (99% of pages are all-visible).
--
-- What: same key and same rule as idx_vehicles_id_public_active_price_cov, and it carries asking_price too, so it can
-- replace that index later. This migration drops nothing.
--
-- Build: CONCURRENTLY, on a table of about 1.69M rows; reads and writes continue. If it is interrupted, the check below
-- names the INVALID index; drop it CONCURRENTLY and re-run.
-- Contract: supabase/sql/test_map_zip_counts_covering_indexes.sql
-- Undo: supabase/rollbacks/20261225100500_vehicles_public_id_make_status_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_id_public_active_make_status_cov
  ON public.vehicles (id)
  INCLUDE (make, status, asking_price)
  WHERE is_public = true AND deleted_at IS NULL;

-- An interrupted concurrent build leaves an INVALID index that IF NOT EXISTS would then skip.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vehicles_id_public_active_make_status_cov'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_id_public_active_make_status_cov; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_id_public_active_make_status_cov IS
  'Public vehicles by id, carrying make, status and asking price. Serves map_zip_counts without reading the table.';

RESET lock_timeout;
RESET statement_timeout;
