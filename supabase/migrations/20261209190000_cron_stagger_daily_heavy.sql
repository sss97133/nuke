-- Heavy daily jobs one per hour, in the quiet hours (2026-12-09).
-- Hourly busy time (cron.job_run_details, 36 h to 07:00 AST): the 05:00 and 06:00 AST hours read 1.04 and 1.03 cores. At 09 UTC
-- treemap-refresh (09:10, 412-566 s) and map-facts-nightly (09:20, 412-521 s) ran in one hour; source-holdings-refresh sat at 10:35
-- with refresh-feed-mv (:35 of even UTC hours). Busy time by UTC hour without these jobs, 3 days: 03h 0.20, 02h 0.24, 23h 0.28,
-- 01h 0.31, 04h/05h 0.39, 07h 0.46, 09h 0.55.
--   source-holdings-refresh  05:20 UTC (20261209180100)   hour 05: 0.39
--   map-facts-nightly        09:20 -> 03:20 UTC (23:20 AST)  hour 03: 0.20
--   treemap-refresh          09:10 -> 07:10 UTC (03:10 AST)  hour 07: 0.46
-- refresh-feed-mv runs :35 of EVEN UTC hours (every 2 h); all three daily jobs now sit in odd hours, so no hour has two of them.
-- READERS and why these times.
--   treemap-refresh -> mv_treemap_* (home map, feed stats strip "as of"), then refresh-family-market (09:50) and refresh-family-sales
--     (10:10) read mv_treemap_outcomes: they must stay after it. 07:10 ends about 07:20, 2.5 h before the first of them.
--     Data is as of 03:10 AST instead of 05:10 AST; the 2-hourly feed (vehicle_valuation_feed) is untouched.
--   map-facts-nightly -> organization and photo layers of map_facts (assay_map_facts allows 26 h for them); listing, vehicle and sale
--     layers are refolded by map-facts-recent every hour at :29. 03:20 UTC is 1 h 20 min after the UTC day rolls over.
--   source-holdings-refresh: /browse?source= (see 20261209180100).
BEGIN;
SELECT cron.alter_job(job_id := j.jobid, schedule := '10 7 * * *') FROM cron.job j WHERE j.jobname = 'treemap-refresh';
SELECT cron.alter_job(job_id := j.jobid, schedule := '20 3 * * *') FROM cron.job j WHERE j.jobname = 'map-facts-nightly';
COMMIT;
