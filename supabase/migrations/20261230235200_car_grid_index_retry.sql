-- vehicles: build the car grid's index, which was never reached.
--
-- vehicles_by_filters (the iPhone's grid of a make's cars) sorts by house rank, then price. No index has that order, so a
-- make reads every one of its rows: 57014 at 15 s on every signed-out call (2026-12-30 15:50 UTC). 20261230230200 was to add
-- it, but stopped at its first index (deploy run 52793008180); see 20261230235100 for the wait that stopped it.
-- What: the reader's own ORDER BY after make, over the reader's own WHERE, so sixty cars are sixty entries. The expressions
-- must stay the same as in the function or the index stops applying; the contract checks it.
-- Build: plain, not CONCURRENTLY. A concurrent build waits for every open transaction, and the pg_net worker holds one until its slowest
--   request ends (88 s in deploy run 52808126383), so it passes only by luck. A plain build waits for writers of vehicles alone.
--   Reads continue. Writes to vehicles wait while it runs, so ship it by hand in a quiet hour, never while auctions close.
--   Each try waits 4 s for its lock, then steps aside for 2 s, so writers are never queued behind a build that cannot start.
-- Contract: supabase/sql/test_car_grid_index_retry.sql
-- Undo: supabase/rollbacks/20261230235200_car_grid_index_retry_down.sql
SET statement_timeout = '110s';
SET lock_timeout = '4s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_make_house_price') AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_public_make_house_price; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
  IF to_regclass('public.idx_vehicles_public_make_house_price') IS NOT NULL THEN RETURN; END IF;
  FOR i IN 1..4 LOOP
    BEGIN
      CREATE INDEX idx_vehicles_public_make_house_price
        ON public.vehicles (
          make,
          (CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END),
          (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) IS NULL),
          (COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))) DESC NULLS LAST)
        WHERE is_public AND deleted_at IS NULL AND primary_image_url IS NOT NULL AND primary_image_url <> '';
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 4 THEN RAISE; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_make_house_price IS
  'Public cars with a photo, by make, in the order vehicles_by_filters returns them. Serves the grid of a make''s cars.';
RESET lock_timeout;
RESET statement_timeout;
