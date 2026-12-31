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
-- Who reads or refreshes the view (cron.job and pg_proc, 2026-12-31 10:17 UTC). A new index can change their plan, so look at
-- their next runs in cron.job_run_details after the deploy:
--   refresh-feed-mv (447, 20 */6 * * *): refreshes it; 12 runs in 3 days, none failed, 147 s on average. Do not deploy across it.
--   refresh-vehicle-search-feed (1003, 40 */6 * * *): reads it for mv_vehicle_search_feed.
--   sale-price-trust-drain (988, */2 * * * *): reads it in sale_price_trust_drain, 55 s limit.
-- Functions: feed_public_page_read, hero_deals, hero_finds, nuke_estimate_current, popup_make_intel, popup_model_intel,
-- popup_vehicle_intel. Views: feed_event_items, vehicle_feed_estimates, vehicle_search_feed. Edge function: feed-query.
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
