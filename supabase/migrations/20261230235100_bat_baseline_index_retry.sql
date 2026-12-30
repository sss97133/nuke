-- auction_events: build the seller baseline's index again. Its first build left it unusable.
--
-- 20261230230200 stopped at its first index (deploy run 52793008180, 2026-12-30 16:50:54 to 16:52:04 UTC): the build waited
-- 60 s, its whole lock_timeout, for one open transaction (postgres log: ShareLock on virtual transaction 165/32001). It left
-- an INVALID 13 MB index, which IF NOT EXISTS would keep, and never reached its second index.
-- What: drop that one and build it again. The wait may now use 100 of the statement's 110 s; the deploy's ceiling is 120 s.
-- The vehicles index follows in its own migration, so one failed wait cannot take the other with it.
-- Contract: supabase/sql/test_bat_baseline_index_retry.sql
-- Undo: supabase/rollbacks/20261230235100_bat_baseline_index_retry_down.sql
SET statement_timeout = '110s';
SET lock_timeout = '100s';

DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_baseline_cov;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_bat_baseline_cov
  ON public.auction_events (auction_end_date)
  INCLUDE (outcome, winning_bid, high_bid)
  WHERE source = 'bat' AND duplicate_of IS NULL;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_auction_events_bat_baseline_cov'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_auction_events_bat_baseline_cov; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_auction_events_bat_baseline_cov IS
  'Bring a Trailer results by close date with outcome and price. Serves bat_market_baseline without reading the table.';
RESET lock_timeout;
RESET statement_timeout;
