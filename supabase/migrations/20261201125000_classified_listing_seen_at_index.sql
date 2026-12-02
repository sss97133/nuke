-- classified_listing_seen_at + idx_vehicle_events_classified_open_seen: an indexable seen-at key for classified asks.
--
-- WHY. 20261201114507 windowed lander rows (land_marketplace_listing_event) on
--   coalesce(metadata->>'source_observed_at', extracted_at, created_at)
-- inline in classified_ask_board. That expression is not indexable (text->timestamptz is STABLE), so every call read all
-- ~140K open craigslist/facebook_marketplace/ksl listing events through a BitmapAnd of three single-column indexes and
-- filtered them in the heap: 70,849 heap blocks, 139,400 rows removed by filter, 9.9 s of a 12.3 s call at 72h
-- (2026-12-01 04:39 PST). The 106.8K-row facebook_marketplace backfill (all created_at = 2026-12-01) put those rows inside
-- every window's created_at range, so the older created_at-window body is no faster.
--
-- WHAT.
--   fn  classified_listing_seen_at(extraction_method, metadata, extracted_at, created_at) -> timestamptz
--       The same CASE the board used, wrapped IMMUTABLE. It is honestly immutable: TimeZone and DateStyle are pinned by
--       SET (the only session inputs to text->timestamptz), and the regex requires an ISO date. pg_input_is_valid guards
--       the cast so a malformed source_observed_at falls back to extracted_at/created_at instead of failing an INSERT
--       (the inline cast would have raised; 0 such rows on 2026-12-01).
--   idx partial btree on (seen_at DESC, id) WHERE the board's own predicates: craigslist/facebook_marketplace/ksl,
--       event_type 'listing', ended_at IS NULL, event_status not ended/sold/removed. No vehicle_id IS NOT NULL: the
--       column is NOT NULL, PG17 drops that clause from the query, and an index predicate carrying it is never proven
--       (the first build on 2026-12-01 04:45 PST was ignored by the planner for that reason and dropped).
--
-- BUILD. Autocommit on purpose (as 20261125150000): CREATE INDEX CONCURRENTLY cannot run in a transaction and blocks
-- no writer. Two scans of the ~1.45 GB vehicle_events heap. A failed build leaves an INVALID index; a re-run drops it.
-- Applied by hand on 2026-12-01 (see 20261201125100); re-running this file is a no-op.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_classified_open_seen;
--         (then, after 20261201125100 is reverted) DROP FUNCTION public.classified_listing_seen_at(text, jsonb, timestamptz, timestamptz);
SET lock_timeout = '8s';
SET statement_timeout = '20min';

CREATE OR REPLACE FUNCTION public.classified_listing_seen_at(
  p_extraction_method text, p_metadata jsonb, p_extracted_at timestamptz, p_created_at timestamptz)
RETURNS timestamptz
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = pg_catalog, pg_temp
SET "TimeZone" = 'UTC'
SET "DateStyle" = 'ISO, MDY'
AS $fn$
  SELECT CASE
    WHEN p_extraction_method = 'land_marketplace_listing_event'
      OR coalesce(p_metadata->>'source', '') = 'marketplace_listings'
    THEN coalesce(
      CASE WHEN p_metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
            AND pg_input_is_valid(p_metadata->>'source_observed_at', 'timestamptz')
           THEN (p_metadata->>'source_observed_at')::timestamptz END,
      p_extracted_at, p_created_at)
    ELSE p_created_at
  END
$fn$;

COMMENT ON FUNCTION public.classified_listing_seen_at(text, jsonb, timestamptz, timestamptz) IS
'Seen-at clock of a classified listing event (20261201125000): lander rows (land_marketplace_listing_event / metadata.source = marketplace_listings) use source_observed_at, else extracted_at, else created_at; other sources use created_at. IMMUTABLE (TimeZone/DateStyle pinned) so idx_vehicle_events_classified_open_seen can key on it.';

SELECT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_vehicle_events_classified_open_seen')
                AND NOT i.indisvalid) AS seen_idx_invalid \gset
\if :seen_idx_invalid
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_classified_open_seen;
\endif

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_classified_open_seen
  ON public.vehicle_events (public.classified_listing_seen_at(extraction_method, metadata, extracted_at, created_at) DESC, id)
  WHERE source_platform IN ('craigslist', 'facebook_marketplace', 'ksl')
    AND event_type = 'listing'
    AND ended_at IS NULL
    AND coalesce(event_status, 'unknown') NOT IN ('ended', 'sold', 'removed');

COMMENT ON INDEX public.idx_vehicle_events_classified_open_seen IS
'Open classified asks by seen-at (20261201125000): classified_ask_board windows and orders on this key instead of filtering ~140K rows in the heap.';

RESET statement_timeout;
RESET lock_timeout;
