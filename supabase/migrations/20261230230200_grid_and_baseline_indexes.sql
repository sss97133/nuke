-- vehicles, auction_events: one index each for two readers that always time out signed out.
--
-- Why: vehicles_by_filters (the iPhone's grid of a make's cars) sorts by house rank, then price. No index has that order,
-- so a make read every one of its rows: 57014 at 15 s on every call, cold and warm (anon, 2026-12-30 15:50 UTC).
-- bat_market_baseline (the market line on a seller's page) reads a year of Bring a Trailer results from the table:
-- 57014 at its own 10 s limit on every call, same run.
--
-- What: the first index is the reader's own ORDER BY after make, over the reader's own WHERE, so sixty cars are sixty
-- entries. The second carries the four columns the baseline reads, so the table is not read. The expressions must stay
-- the same as in the functions or the indexes stop applying; the contract checks both. No function changes.
--
-- Build: CONCURRENTLY; reads and writes continue. Each build has 110 s, inside the deploy's 120 s: the last two indexes on
-- vehicles took 52 s and 87 s (deploy runs 51743100067 and 51749079549, 2026-12-25). An interrupted build leaves an INVALID index, named by the check below.
-- Contract: supabase/sql/test_grid_and_baseline_indexes.sql
-- Undo: supabase/rollbacks/20261230230200_grid_and_baseline_indexes_down.sql
SET statement_timeout = '110s';
SET lock_timeout = '60s';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_bat_baseline_cov
  ON public.auction_events (auction_end_date)
  INCLUDE (outcome, winning_bid, high_bid)
  WHERE source = 'bat' AND duplicate_of IS NULL;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_make_house_price
  ON public.vehicles (
    make,
    (CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END),
    (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) IS NULL),
    (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))) DESC NULLS LAST)
  WHERE is_public AND deleted_at IS NULL AND primary_image_url IS NOT NULL AND primary_image_url <> '';

DO $$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(indexrelid::regclass::text, ', ') INTO v_bad FROM pg_index
  WHERE indexrelid IN ('public.idx_vehicles_public_make_house_price'::regclass, 'public.idx_auction_events_bat_baseline_cov'::regclass)
    AND NOT (indisvalid AND indisready);
  IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'INVALID index %; DROP INDEX CONCURRENTLY it and re-run', v_bad; END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_make_house_price IS
  'Public cars with a photo, by make, in the order vehicles_by_filters returns them. Serves the grid of a make''s cars.';
COMMENT ON INDEX public.idx_auction_events_bat_baseline_cov IS
  'Bring a Trailer results by close date with outcome and price. Serves bat_market_baseline without reading the table.';
RESET lock_timeout;
RESET statement_timeout;
