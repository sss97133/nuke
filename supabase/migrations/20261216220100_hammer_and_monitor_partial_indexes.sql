-- Partial indexes for the two heaviest scans GB-33 measured (2026-12-16). CONCURRENTLY, no BEGIN (psql -f autocommit);
-- bounded timeouts, never 0. A failed build leaves an invalid index; a re-run drops it first.
--
-- 1. hammer_predictions (316k rows, 552 MB): the open-target index for grade_closed_hammer_predictions excludes rows it
--    already checked (grade_checked_at, 20261216220000), and a small index serves reopen_checked_hammer_predictions.
--    idx_hammer_predictions_ungraded_v31_33 stays until the planner is seen using the new one (follow-up drop).
-- 2. monitored_auctions (17.7k rows, 60 MB heap, ~3.4 KB a row): bat_live_pull_run (cron 510, every minute, 5.9% of all
--    cron time) reads it through (source_id, external_auction_id) with is_live or the accounting clocks as filters:
--    EXPLAIN (ANALYZE, BUFFERS) showed 15.5k-18.6k buffers per scan to keep 15 or 1,126 rows, several scans a run
--    (~150k buffers a run from pg_stat_statements). Partial indexes hold the 1,471 live rows and the unaccounted reads.
-- Revert: supabase/rollbacks/20261216220100_hammer_and_monitor_partial_indexes_down.sql
SET statement_timeout = '10min';
SET lock_timeout = '2min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid IN (to_regclass('public.idx_hammer_predictions_ungraded_open_v31_33'),
                        to_regclass('public.idx_hammer_predictions_grade_checked'),
                        to_regclass('public.idx_monitored_auctions_live'),
                        to_regclass('public.idx_monitored_auctions_unaccounted'))
   AND NOT i.indisvalid
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_hammer_predictions_ungraded_open_v31_33 ON public.hammer_predictions (predicted_at)
  WHERE auction_event_id IS NULL AND model_version IN (31, 32, 33) AND grade_checked_at IS NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_hammer_predictions_grade_checked ON public.hammer_predictions (grade_checked_at)
  WHERE grade_checked_at IS NOT NULL AND auction_event_id IS NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_monitored_auctions_live ON public.monitored_auctions (source_id, auction_end_time)
  WHERE is_live;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_monitored_auctions_unaccounted ON public.monitored_auctions (source_id, last_synced_at)
  WHERE last_synced_at IS NOT NULL AND (last_comment_synced_at IS NULL OR last_comment_synced_at < last_synced_at);
