-- Every house extractor resolves a lot to its vehicle with
--   vehicle_events WHERE source_platform = $1 AND source_listing_id = $2   (_shared/resolveVehicleForListing.ts)
-- under a 3 s client abort. No index leads with (source_platform, source_listing_id): idx_vehicle_events_dedup leads
-- with vehicle_id, so the planner walks idx_vehicle_events_platform and filters every row of the house (5,375 buffers
-- for one Gooding key; all of BaT's rows for a BaT miss). Under IO pressure that passes 3 s, which is why about half of
-- each Gooding re-read batch (job 885) failed "vehicle lookup failed: TimeoutError: Signal timed out".
--
-- CREATE INDEX CONCURRENTLY cannot be used from pg_cron or the management API here (the postgres role's 10 s
-- statement_timeout cancels it and a SET makes the string a transaction block), so a one-shot job builds it plainly
-- at 06:38 UTC (02:38 AST), the quietest window, with lock_timeout 3 s so it never queues behind a long transaction.
-- Writers to vehicle_events wait during the build (tens of seconds). The job drops a leftover INVALID copy first and
-- disables itself once the index is valid.
-- Revert: DROP INDEX IF EXISTS public.idx_vehicle_events_platform_listing; SELECT cron.unschedule('ops-build-vehicle-events-platform-listing-idx');
SELECT cron.schedule('ops-build-vehicle-events-platform-listing-idx', '38 6 * * *', $cmd$
SET client_min_messages = error; SET statement_timeout = '240s'; SET lock_timeout = '3s';
DO $b$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
              WHERE c.relname = 'idx_vehicle_events_platform_listing' AND NOT i.indisvalid) THEN
    DROP INDEX public.idx_vehicle_events_platform_listing;
  END IF;
  CREATE INDEX IF NOT EXISTS idx_vehicle_events_platform_listing
    ON public.vehicle_events (source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL;
  PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'ops-build-vehicle-events-platform-listing-idx'), active := false);
END $b$;
$cmd$);
