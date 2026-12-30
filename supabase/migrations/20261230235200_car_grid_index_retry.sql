-- vehicles: build the car grid's index, which was never reached.
--
-- vehicles_by_filters (the iPhone's grid of a make's cars) sorts by house rank, then price. No index has that order, so a
-- make reads every one of its rows: 57014 at 15 s on every signed-out call (2026-12-30 15:50 UTC). 20261230230200 was to add
-- it, but stopped at its first index (deploy run 52793008180); see 20261230235100 for the wait that stopped it.
-- What: the reader's own ORDER BY after make, over the reader's own WHERE, so sixty cars are sixty entries. The expressions
-- must stay the same as in the function or the index stops applying; the contract checks it.
-- Build: CONCURRENTLY; reads and writes continue. The last two indexes on vehicles took 52 s and 87 s (deploy runs
-- 51743100067 and 51749079549, 2026-12-25), inside this statement's 110 s; ship it outside the auction close window.
-- Contract: supabase/sql/test_car_grid_index_retry.sql
-- Undo: supabase/rollbacks/20261230235200_car_grid_index_retry_down.sql
SET statement_timeout = '110s';
SET lock_timeout = '100s';

DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_make_house_price;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_make_house_price
  ON public.vehicles (
    make,
    (CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END),
    (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) IS NULL),
    (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))) DESC NULLS LAST)
  WHERE is_public AND deleted_at IS NULL AND primary_image_url IS NOT NULL AND primary_image_url <> '';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_make_house_price'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_public_make_house_price; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_make_house_price IS
  'Public cars with a photo, by make, in the order vehicles_by_filters returns them. Serves the grid of a make''s cars.';
RESET lock_timeout;
RESET statement_timeout;
