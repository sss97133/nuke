-- listing_snapshots: readable by when a listing was captured.
--
-- Why: question S13 asks "are listings still arriving", and since 20261230051000 it reads max(captured_at). No plain index leads with
-- that column, so the planner walks idx_listing_snapshots_ml (marketplace_listing_id, captured_at) end to end and fetches every page
-- vacuum has not visited: 7.2 s for one value, 51,546 row fetches (explain analyze, 2026-12-30). stack_coverage() reads every clock
-- on every call, so each question asked paid for it.
-- Whole table, no predicate: stack_coverage() does not count a partial index as covering a clock. It also lifts that reader's
-- limit of 1,000,000 rows for an unindexed clock (this table: about 175,000).
-- Build: CONCURRENTLY; reads and writes continue. Heap 168 MB. An interrupted build leaves an INVALID index, named below; drop it
-- CONCURRENTLY and re-run.
-- Undo: supabase/rollbacks/20261230071500_listing_snapshots_captured_at_index_down.sql
SET statement_timeout = '5min';
SET lock_timeout = '1min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_listing_snapshots_captured_at
  ON public.listing_snapshots (captured_at DESC);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_listing_snapshots_captured_at'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_listing_snapshots_captured_at; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_listing_snapshots_captured_at IS
  'Listings by capture time: the newest one, and those in a window. The intake clock of stack S13.';

RESET lock_timeout;
RESET statement_timeout;
