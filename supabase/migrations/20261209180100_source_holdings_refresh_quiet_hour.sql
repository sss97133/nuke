-- source-holdings-refresh moves off the 10:35 UTC pile-up (2026-12-09).
-- It refreshes mv_source_episodes (1.04M rows, 357 MB) and mv_source_holdings (191k rows, 124 MB), once a day, 617-812 s. Readers:
-- browse_source_read (the public /browse?source=<slug> page), v_market_house_coverage and source_target_coverage, so it stays on.
-- Both views are rebuilt from vehicle_events, so a refresh is not incremental, and the page documents a once-a-day fold; the
-- cadence stays daily, the hour changes. Hourly busy time (cron.job_run_details, 36 h to 2026-12-09 07:00 AST): the hours of
-- 05:00 and 06:00 AST read 1.04 and 1.03 cores (treemap-refresh 566 s at 09:10Z, map-facts-nightly 412 s at 09:20Z, this job 617 s
-- and refresh-feed-mv 260 s at 10:35Z); the quietest hour is 01:00 AST (0.48). 05:20 UTC = 01:20 AST; refresh-feed-mv runs at
-- :35 of even UTC hours, so the 05 UTC hour has none. The command gains SET client_min_messages = error (rule of 20261204213000).
BEGIN;
SELECT cron.alter_job(job_id := j.jobid, schedule := '20 5 * * *',
       command := $c$SET client_min_messages = error; SET statement_timeout = '20min'; SELECT public.source_holdings_refresh();$c$)
  FROM cron.job j WHERE j.jobname = 'source-holdings-refresh';
COMMIT;
