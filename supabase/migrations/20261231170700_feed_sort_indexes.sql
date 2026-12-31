-- The feed's Heat and mileage sorts have no index on vehicle_valuation_feed, so each read of a page walks the whole view:
-- 105,000 blocks, 1.5 to 5.2 s (EXPLAIN ANALYZE, 2026-12-31 07:27 to 07:48 UTC); a visitor's Heat sort took 2.1 to 7.3 s.
-- Both lists open on vehicles with no value and end after one page. feed-query's keyset.ts repairs that order for price, which
-- has an index (30 ms a read); the repair needs a second read to fill a page, so Heat and mileage wait for these two.
-- Partial: only rows with a value are read in this order, about 344,000 of 1.28 million for heat_score. The rows without one
-- are read by vehicle_id, which has its index.
--
-- No BEGIN: CREATE INDEX CONCURRENTLY cannot run in a transaction block. It blocks neither readers nor the writer of the view.
-- It and REFRESH MATERIALIZED VIEW CONCURRENTLY (refresh-feed-mv) exclude each other, so lock_timeout bounds the wait.
-- A cancelled build leaves an invalid index, which IF NOT EXISTS would then skip: the last statement fails the run if one is there.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vvf_heat_vid; the same for idx_vvf_mileage_vid.
SET statement_timeout = '120s';
SET lock_timeout = '60s';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vvf_heat_vid
  ON public.vehicle_valuation_feed USING btree (heat_score DESC, vehicle_id) WHERE heat_score IS NOT NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vvf_mileage_vid
  ON public.vehicle_valuation_feed USING btree (mileage, vehicle_id) WHERE mileage IS NOT NULL;

DO $$
BEGIN
  IF (SELECT count(*) FROM pg_index WHERE indrelid = 'public.vehicle_valuation_feed'::regclass AND indisvalid
        AND indexrelid::regclass::text IN ('idx_vvf_heat_vid', 'idx_vvf_mileage_vid')) <> 2 THEN
    RAISE EXCEPTION 'a feed sort index is missing or invalid; drop it concurrently and run this again';
  END IF;
END $$;

RESET lock_timeout;
RESET statement_timeout;
