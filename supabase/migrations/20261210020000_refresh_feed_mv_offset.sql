-- refresh-feed-mv: start at :20 instead of :35 of every even UTC hour (same 2 h cadence).
--
-- WHY. At 10:35 AST on 2026-12-09 refresh-feed-mv (REFRESH MATERIALIZED VIEW CONCURRENTLY vehicle_valuation_feed, 1.1 GB)
-- ran 477 s, until 10:42. The 10:36-10:37 cluster of statement timeouts (vic-backfill, retained-projection-grade,
-- bat-live-pull, model-fold-tick in the labor stage, card-cohort-fold, bat-rep-lot-watch) sits inside that window.
-- Over 24 h the failure rate of all other cron runs during the refresh window (even UTC hour, :35-:45) was 0.88 % against
-- 0.61 % elsewhere. Moving the start to :20 puts the refresh in a stretch with few failures (:20-:28 had 1-2 failures per
-- minute over 24 h) and clear of the :36 jobs and of pricing-v3-backtest (:19/:29/:39...). Freshness is unchanged (2 h).
BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '20 */2 * * *') FROM cron.job WHERE jobname = 'refresh-feed-mv';
COMMIT;
