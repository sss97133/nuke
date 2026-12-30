-- external_auction_bids: the shared bid record, readable by time.
--
-- Why: the record holds every house's bids (8.6M rows, Bring a Trailer and Cars & Bids) and no index leads with a clock, so
-- "is the bid log still arriving" and "every bid in this window" scan 2.6 GB. Bring a Trailer's own copy (bat_bids) has
-- had this index since it was built (idx_bat_bids_timestamp). The questions about bidders and live lots move from the copy to the
-- shared record in 20261230004500, and stack_coverage() reads a clock on a table this size only through such an index.
-- Whole table, no predicate: stack_coverage() does not count a partial index as covering the clock.
-- Build: CONCURRENTLY; reads and writes continue. Heap 2,648 MB, so two passes read about 5 GB. Checked 2026-12-30 00:20Z:
-- no monitored lot closes in the following three hours. An interrupted build leaves an INVALID index, named below; drop
-- it CONCURRENTLY and re-run.
-- Undo: supabase/rollbacks/20261230004000_external_auction_bids_time_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_external_auction_bids_bid_timestamp
  ON public.external_auction_bids (bid_timestamp DESC);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_external_auction_bids_bid_timestamp'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_external_auction_bids_bid_timestamp; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_external_auction_bids_bid_timestamp IS
  'Every house''s bids by bid time: the newest bid, and the bids in a window. The bid clock of stacks S03, S21 and SA.';

RESET lock_timeout;
RESET statement_timeout;
