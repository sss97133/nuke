-- idx_vehicle_events_listing_updated: the change stream of listing events, keyed (updated_at, id).
--
-- WHY. classified_asks_live (20261203051500) is a fold of the asks that are live now, one row per vehicle. Its job walks
-- listing events in (updated_at, id) order from a cursor, so a new listing (updated_at defaults to now()), a re-read
-- (eBay revisit, Craigslist re-check and the Marketplace lander all stamp updated_at) and an ending reach the fold within a
-- minute. vehicle_events has no index on updated_at; without one each run would scan the ~400K listing rows of a 4.4 GB heap.
--
-- WHAT. A partial btree on (updated_at, id) WHERE event_type = 'listing': about 400K of 1.15M rows (2026-12-03). No source
-- list in the predicate: which platforms count as asks is the rule table classified_ask_sources, read by the job.
--
-- BUILD. Autocommit on purpose (as 20261201125000): CREATE INDEX CONCURRENTLY cannot run in a transaction and blocks no
-- writer. Two scans of the vehicle_events heap. A failed build leaves an INVALID index; a re-run drops it first.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_listing_updated;
SET lock_timeout = '8s';
SET statement_timeout = '20min';

SELECT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_vehicle_events_listing_updated')
                AND NOT i.indisvalid) AS listing_updated_idx_invalid \gset
\if :listing_updated_idx_invalid
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_listing_updated;
\endif

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_listing_updated
  ON public.vehicle_events (updated_at, id)
  WHERE event_type = 'listing';

COMMENT ON INDEX public.idx_vehicle_events_listing_updated IS
'Listing events in change order (20261203051300): the classified_asks_live fold job walks (updated_at, id) from its cursor.';

RESET statement_timeout;
RESET lock_timeout;
