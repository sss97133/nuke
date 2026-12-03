-- price_basis_stamp_pending_index_v1: a partial index on the rows price_basis_stamp_v1 still has to look at.
--
-- WHY. price-basis-stamp (daily 11:35Z since 20261203021500, 50 s budget) failed at 03:17Z and 11:35Z 2026-12-03 with a
-- statement timeout in its first statement, the eligible count:
--   SELECT count(*) FROM auction_events e WHERE e.outcome = 'sold' AND e.winning_bid IS NOT NULL
--     AND e.price_basis IS NULL AND e.hammer_price IS NULL AND EXISTS (fee schedule row for e.source, role buyer)
-- The plan (EXPLAIN, 2026-12-03) is an index scan of idx_auction_events_outcome on outcome = 'sold' with the three
-- column tests as a heap filter: 460,909 sold rows fetched at random from a 1,702 MB table, to find the 15 rows that
-- are still eligible (price_basis_stamp_runs receipts since 12-01 19:13Z: eligible_before 15, stamped 0). The batch loop
-- repeats the same scan with ORDER BY auction_end_date DESC NULLS LAST, id. 20261203021500 measured the job at 40.7 GB
-- read over 30 calls. New settlements are stamped by trigger trg_price_basis_stamp_v1, so the set stays small.
--
-- WHAT. One partial btree whose predicate is the four column tests (both statements imply it) and whose key is the
-- batch order, so the count reads only the pending rows and the loop reads them in order. Size today: the 15 pending
-- rows. Built CONCURRENTLY (reads and writes continue; two passes over auction_events, ~3.4 GB, once; the job itself
-- read ~1.36 GB per call). No function, job or row changes.
-- Tables touched: auction_events (one index).
-- TEST. supabase/sql/test_price_basis_stamp_pending_index.sql. REVERT: DROP INDEX CONCURRENTLY public.idx_auction_events_price_basis_pending;
SET lock_timeout = '300s';
SET statement_timeout = '900s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_price_basis_pending
  ON public.auction_events USING btree (auction_end_date DESC NULLS LAST, id)
  WHERE outcome = 'sold' AND winning_bid IS NOT NULL AND price_basis IS NULL AND hammer_price IS NULL;
-- a failed concurrent build leaves an INVALID index that IF NOT EXISTS would then skip: refuse it
DO $valid$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_auction_events_price_basis_pending')
                   AND i.indisvalid AND i.indisready) THEN
    RAISE EXCEPTION 'idx_auction_events_price_basis_pending is missing or invalid; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END
$valid$;
