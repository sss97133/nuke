-- auction_events: the seller baseline's index, built plainly.
--
-- bat_market_baseline reads a year of Bring a Trailer results from the table: 10.2 s cold and 0.4 s warm (2026-12-30), against its own
--   10 s limit, so a first visitor can get an error. Two concurrent builds failed waiting on the pg_net worker; see 20261230235100,
--   which dropped what they left.
-- What: close date, with outcome and price carried along, over the reader's own rows, so the reader need not visit the table.
-- Build: plain, not CONCURRENTLY, so it waits for writers of auction_events alone. Reads continue. Writes to auction_events wait while
--   it runs (the concurrent build read the table in 15 s), so ship it by hand in a quiet hour, never while auctions close.
--   Each try waits 4 s for its lock, then steps aside for 2 s, so writers are never queued behind a build that cannot start.
-- Contract: supabase/sql/test_bat_baseline_index_plain.sql
-- Undo: supabase/rollbacks/20261230235900_bat_baseline_index_plain_down.sql
SET statement_timeout = '110s';
SET lock_timeout = '4s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_auction_events_bat_baseline_cov') AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_auction_events_bat_baseline_cov; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
  IF to_regclass('public.idx_auction_events_bat_baseline_cov') IS NOT NULL THEN RETURN; END IF;
  FOR i IN 1..4 LOOP
    BEGIN
      CREATE INDEX idx_auction_events_bat_baseline_cov
        ON public.auction_events (auction_end_date)
        INCLUDE (outcome, winning_bid, high_bid)
        WHERE source = 'bat' AND duplicate_of IS NULL;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 4 THEN RAISE; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $$;

COMMENT ON INDEX public.idx_auction_events_bat_baseline_cov IS
  'Bring a Trailer results by close date with outcome and price. Serves bat_market_baseline without reading the table.';
RESET lock_timeout;
RESET statement_timeout;
