-- classified_asks_live: vacuum the fold often enough that the board's index-only scans stay index-only.
--
-- Measured 2026-12-03 19:10Z on production: the radius board's base scan (720 h, 100 mi of Las Vegas) read
-- classified_asks_live_board_scan with 25,612 heap fetches for 47,673 index rows (27,346 buffers), because the visibility
-- map covered 7,353 of 12,077 pages: the fold rewrites rows every 5 minutes (79,970 updates, none HOT; 9,105 dead rows
-- three hours after the last autovacuum, which waits for 20% of 48,620 rows). Warm, that is 95 ms; cold after 5 idle
-- minutes the same call took 2.8 s and 4.0 s over HTTP as anon (two samples), against 0.42 s warm.
-- Vacuuming at 2% (about 1,000 changed rows, roughly every 20 minutes at that rate) keeps most pages all-visible; the
-- table is 91 MB, so each pass is small beside the disk budget.
--
-- Tables touched: classified_asks_live (storage parameters only; no rows, no rewrite).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.classified_asks_live SET (
  autovacuum_vacuum_scale_factor = 0.02,
  autovacuum_vacuum_threshold = 200,
  autovacuum_vacuum_insert_scale_factor = 0.02,
  autovacuum_analyze_scale_factor = 0.05
);
