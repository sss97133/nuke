-- auction-comment-day-counts-reconcile recounts the newest closed UTC day, not 8, so it fits its 10 s budget.
--
-- WHY. The nightly job (04:20 UTC, statement_timeout 10s) ran auction_comment_day_counts_reconcile(8). Its recount reads
-- every auction_comments row created since the window start through idx_auction_comments_created_at and fetches each
-- heap row for vehicle_id and posted_at (no index covers them; the covering index is a quiet-window item and is not
-- built here). Measured 2026-12-03 ~11:40Z: the 8-day window is ~70k created rows (69,694 planner cost); a 2-day window
-- read 20,896 rows, 12,311 buffers (2,591 from disk) in 3,141 ms (EXPLAIN ANALYZE BUFFERS, read-only). The 8-day run
-- logged 0.3 s on 2026-11-28..30 and was cancelled at 10 s on 2026-12-01, 12-02 and 12-03 (cold heap at 04:20), so
-- auction-comment-day-counts-check (04:25) failed with "no nightly reconcile logged in 26 hours".
--
-- Then the function itself, timed live 2026-12-03 ~11:58Z (two runs rolled back, one logged): reconcile(8) 20,306 ms;
-- reconcile(2) 9,798 ms on its first, cold run (at the limit) and 71 / 94 ms warm. The cost is the heap fetches for rows
-- created since the window start, so the window is cut to the one day that just closed: the scan covers the rows created
-- since yesterday 00:00 UTC (about 1.2 days of comments at 04:20) instead of 2.2.
--
-- WHAT. Only the job's argument changes: 8 -> 1. Each closed day is recounted once, on the night after it closes.
-- The fold itself is the statement trigger on auction_comments, unchanged; the reconcile is its nightly guard, and the
-- check still raises when a night corrects more than 20 buckets or no nightly run is logged in 26 hours.
-- Function bodies, tables and the check job are unchanged.
-- REVERT. The same cron.alter_job with reconcile(8).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'auction-comment-day-counts-reconcile';
  IF j IS NULL THEN RAISE EXCEPTION 'auction-comment-day-counts-reconcile job is missing'; END IF;
  PERFORM cron.alter_job(j, command :=
    'SET client_min_messages = error; SET statement_timeout = ''10s''; SET lock_timeout = ''5s''; '
    || 'SELECT * FROM public.auction_comment_day_counts_reconcile(1);');
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND command LIKE '%auction_comment_day_counts_reconcile(1)%'
                   AND command LIKE '%statement_timeout = ''10s''%') THEN
    RAISE EXCEPTION 'reconcile job command not updated';
  END IF;
END $$;
