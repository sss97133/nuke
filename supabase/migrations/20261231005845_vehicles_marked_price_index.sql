-- vehicles: a small index of the rows that are not vehicles and carry a price.
--
-- Why: price_histogram (the iPhone's price curve) still counts pedal tractors and signs. It is answered from
-- idx_vehicles_public_price_cohort alone, which does not carry listing_kind; testing the mark there would read every row
-- of the make. Finding the marked rows through idx_vehicles_public_cohort_probe walks the make's 220,791 entries: on
-- Chevrolet 9.7 s against 1.6 s on the first run, 0.30 s against 0.17 s warm (production, 2026-12-31).
--
-- What: the same keys, columns and price range as idx_vehicles_public_price_cohort, holding only the marked rows. The next
-- change takes them off the curve from here. No function changes in this file, so nothing reads it until then.
--
-- Build: CONCURRENTLY; reads and writes continue. It reads the whole table (362,665 pages) to keep at most 18,000 rows; the
-- last indexes on vehicles took 52 s and 87 s. A concurrent build also waits for the transactions open when each of its
-- passes ends, and the pg_net worker holds one until its slowest request ends (scheduled jobs allow up to 150 s). Two builds
-- failed on shorter limits (deploy runs 52793008180 and 52808126383), so this waits up to 3 minutes for a lock and has 15 in
-- all. An interrupted build leaves an INVALID index, named by the check below.
-- Contract: supabase/sql/test_vehicles_marked_price_index.sql
-- Undo: supabase/rollbacks/20261231005845_vehicles_marked_price_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_price_not_a_vehicle
  ON public.vehicles (make, model, year)
  INCLUDE (sale_price, sold_price, canonical_sold_price, canonical_outcome)
  WHERE is_public AND deleted_at IS NULL AND listing_kind = 'non_vehicle_item'
    AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500
    AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_price_not_a_vehicle'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_public_price_not_a_vehicle; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_price_not_a_vehicle IS
  'Public rows marked non_vehicle_item with a price in range, by make, model, year, carrying the price columns: what price_histogram takes off its counts.';

RESET lock_timeout;
RESET statement_timeout;
