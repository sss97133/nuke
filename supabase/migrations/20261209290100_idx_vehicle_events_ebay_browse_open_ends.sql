-- Index the open eBay browse-search listings by auction end, for extract-ebay-motors summaryOnlyCandidates().
--
-- Compute audit 2026-12-09 (pg_stat_statements, 34 h window): the PostgREST read in browseSweep.ts summaryOnlyCandidates()
--   source_platform='ebay_motors' AND event_type='listing' AND metadata->>'source'='ebay-browse-search' AND event_status<>'ended'
--   AND metadata->>'tier' IS NOT NULL AND metadata @> {"buying_options":["AUCTION"]} AND metadata->>'listing_ends_at' > $soon
--   ORDER BY metadata->>'listing_ends_at' LIMIT n
-- ran 136 times at 32.4 s mean (4,405 s total, 1.5% of all database time), with a 19% buffer hit rate. EXPLAIN: BitmapAnd of
-- idx_vehicle_events_platform (184k ebay rows) and idx_vehicle_events_type (452k listing rows), then a heap read of ~68k rows,
-- then a sort, to return a handful. No index holds metadata->>'listing_ends_at' (rule in AGENT_RULES_db_jobs.md: no
-- ORDER BY metadata->>'x' on vehicle_events without an expression index).
--
-- The index is partial on exactly the predicate every eBay reader of that set repeats, so it holds only the open browse-search
-- listings, not the 184k ebay rows, and is touched by an UPDATE only when a row enters or leaves that set or its end changes.
--
-- CONCURRENTLY, no BEGIN (psql -f autocommit), as 20261006133500_idx_evidence_bat_lot_slug.sql. Bounded timeouts, never 0.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_ebay_browse_open_ends;
SET statement_timeout = '30min';
SET lock_timeout = '10min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_ebay_browse_open_ends
  ON public.vehicle_events ((metadata->>'listing_ends_at'))
  WHERE source_platform = 'ebay_motors' AND event_type = 'listing'
    AND (metadata->>'source') = 'ebay-browse-search' AND event_status <> 'ended';

COMMENT ON INDEX public.idx_vehicle_events_ebay_browse_open_ends IS
'Open eBay browse-search listings by metadata listing_ends_at, for extract-ebay-motors summaryOnlyCandidates (vintage auctions ending soonest). Partial on the reader''s own predicate. Built CONCURRENTLY 2026-12-09 (compute audit).';
