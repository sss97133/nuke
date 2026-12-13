-- Build idx_vehicle_events_platform_listing, which has been INVALID since 20261209160030.
--
-- WHY. 20261209160030 scheduled a one-shot job (ops-build-vehicle-events-platform-listing-idx, 06:38 UTC) to build the
-- index plainly inside a DO block. It has failed every night since 2026-12-10 on its first statement, DROP INDEX of the
-- invalid leftover, which needs ACCESS EXCLUSIVE on vehicle_events under a 3 s lock_timeout. The index is still
-- indisvalid = false, 0 bytes, so every "source_platform = $1 AND source_listing_id = $2" lookup walks another index:
-- resolve_marketplace_listing_vehicle's listing-event lookup plans at cost 24,243 over idx_vehicle_events_dedup and is
-- the top cancel of resolve-marketplace-listing-vehicle (71 of 182 failed runs in 24 h), and the house extractors'
-- resolveVehicleForListing still has the 3 s lookup timeouts the first migration set out to end.
--
-- WHAT. Drop the invalid copy and build the same definition, both CONCURRENTLY (SHARE UPDATE EXCLUSIVE: no reader or
-- writer of vehicle_events waits), then retire the one-shot job. vehicle_events is 1.25M rows, 3.9 GB.
-- Autocommit is required for CONCURRENTLY: no BEGIN. Bounded timeouts, never 0 (as 20261209290100).
-- Not while a monitored lot is closing: the file stops if one ends within 30 minutes or is in soft close with its end
-- under an hour ago (the auction_close_yield rule's windows); dispatch it again after.
-- A failed build leaves an invalid index; a re-run drops it and starts over. A valid index makes the file a no-op.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_platform_listing;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout; jobs here hold 2-20 min ones (20261209220500)

DO $closing$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_events_platform_listing') AND indisvalid) THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: build idx_vehicle_events_platform_listing after it ends';
  END IF;
END
$closing$;

-- An invalid copy with no build running (a build in progress shows as invalid too) is removed first.
SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_vehicle_events_platform_listing') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_events'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_platform_listing
  ON public.vehicle_events (source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL;

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_events_platform_listing') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicle_events_platform_listing is not valid after the build';
  END IF;
  -- the one-shot job's work is done here; unscheduling it is what its own last statement would have done
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'ops-build-vehicle-events-platform-listing-idx';
END
$done$;

COMMENT ON INDEX public.idx_vehicle_events_platform_listing IS
  'A house lot key to its events: vehicle_events WHERE source_platform = $1 AND source_listing_id = $2 '
  '(_shared/resolveVehicleForListing.ts, resolve_marketplace_listing_vehicle). Built CONCURRENTLY by 20261213043700.';
