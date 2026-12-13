-- refresh-feed-mv: every four hours instead of every two.
--
-- WHY. REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed (1,165,415 rows, 1.18 GB) is the
-- second largest reader of the disk: 94,976,879 blocks read in 54 runs since 2026-12-08 (pg_stat_statements,
-- 5.09 days) = 18.7M blocks a day, 6.2% of all reads, 305 s a run on average; 2 of 12 runs in the 24 h to
-- 2026-12-13 03:00Z were cancelled at the 600 s statement_timeout, while 16-20 sessions waited on IO:DataFileRead.
-- Each run rebuilds the whole view whatever changed. Its readers (feed_public_page_read, hero_finds, hero_deals,
-- popup_*_intel, nuke_estimate_current, feed-query: 64,700 index scans in 5 days) read ranking and estimate
-- columns that move with daily sales and scores; no assay or job keys on a two-hour age.
-- WHAT. Schedule '20 */4 * * *' (was '20 */2 * * *'): half the runs, about 9.3M fewer blocks read a day. The command
-- keeps its plan settings and gains the notice prefix and a lock_timeout. A new listing reaches the feed view up to
-- four hours after it lands instead of two.
-- Reversal: cron.alter_job(jobid, schedule := '20 */2 * * *').

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'refresh-feed-mv';
  IF j IS NULL THEN RAISE EXCEPTION 'refresh-feed-mv is not scheduled'; END IF;
  PERFORM cron.alter_job(j, schedule := '20 */4 * * *',
    command := $cmd$SET client_min_messages = error; SET statement_timeout = '600s'; SET lock_timeout = '5s'; SET work_mem = '256MB'; SET max_parallel_workers_per_gather = 0; SET enable_indexscan = off; SET enable_bitmapscan = off; SET enable_nestloop = off; REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;$cmd$);
END
$job$;

COMMIT;
