-- house-sales-fx-usd: find the foreign-currency priced events of a platform by an index of just those rows.
--
-- WHY. house-sales-fx-usd failed 26 of 96 runs in 24 h to 2026-12-13 04:00Z at its 45 s statement_timeout (the 70
-- that finished averaged 27 s); 25 were cancelled in fx_settle_house_sales' second read of vehicle_events, after the
-- first read of the same rows had used most of the time. Both reads ask for the same thing: events of three
-- platforms with final_price > 0 and a non-USD currency_code, updated in the last 3 days. EXPLAIN on prod
-- 2026-12-13: BitmapAnd of idx_vehicle_events_platform (49,291 rows) and idx_vehicle_events_final_price (621,369
-- entries), then the heap of a 1.7 GB table for the 48,471 platform rows; 1,840 of them still need a USD rate.
-- WHAT. A partial index on the rows both reads keep: (source_platform, updated_at) WHERE final_price > 0 AND
-- currency_code IS NOT NULL AND upper(currency_code) <> 'USD'. 20,637 of 1.25M rows. The function is not changed;
-- its predicates are the index's, word for word.
-- CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts, never 0. Not while a monitored lot is closing (the
-- auction_close_yield windows): the file stops and is dispatched again after. A failed build leaves an invalid
-- index; a re-run drops it and starts over. A valid index makes the file a no-op.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_foreign_priced;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

DO $closing$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_events_foreign_priced') AND indisvalid) THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: build idx_vehicle_events_foreign_priced after it ends';
  END IF;
END
$closing$;

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_vehicle_events_foreign_priced') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_events'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_foreign_priced
  ON public.vehicle_events (source_platform, updated_at)
  WHERE final_price > 0 AND currency_code IS NOT NULL AND upper(currency_code) <> 'USD';

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_events_foreign_priced') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicle_events_foreign_priced is not valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.idx_vehicle_events_foreign_priced IS
  'Priced events in a currency other than USD, by platform and updated_at: both reads of fx_settle_house_sales. 20261213057100.';
