-- vehicles: public priced rows by make, model, year, carrying the four price columns.
--
-- Why: price_histogram counts a cohort's prices. The existing (make, model) index finds the rows but every price is a
-- separate page of the table: 5,762 disk pages and 2.9 s for one 6,000-row model on a cold disk; 9.4 s, then 7.0 s,
-- for the largest model (EXPLAIN ANALYZE, 2026-12-25). With the price columns in the index the table is not read,
-- apart from pages changed since the last vacuum (99% of pages are all-visible).
--
-- What: partial on the reader's own rule (public, not deleted, a price over 500 and under 10,000,000). The predicate must
-- stay the same expression as in price_histogram or the index stops applying; the contract checks that.
--
-- Build: CONCURRENTLY, on a table of about 1.69M rows; reads and writes continue. If it is interrupted, the check below
-- names the INVALID index; drop it CONCURRENTLY and re-run.
-- Undo: supabase/rollbacks/20261225091000_vehicles_public_price_cohort_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_price_cohort
  ON public.vehicles (make, model, year)
  INCLUDE (sale_price, sold_price, canonical_sold_price, canonical_outcome)
  WHERE is_public AND deleted_at IS NULL
    AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500
    AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000;

-- An interrupted concurrent build leaves an INVALID index that IF NOT EXISTS would then skip.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_price_cohort'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_public_price_cohort; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_price_cohort IS
  'Public rows with a price in range, by make, model, year, carrying the price columns. Serves price_histogram without reading the table.';

RESET lock_timeout;
RESET statement_timeout;
