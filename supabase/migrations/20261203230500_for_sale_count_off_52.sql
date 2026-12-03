-- refresh-for-sale-count: move from :52 to :31 each hour. Command and 90 s budget unchanged.
--
-- MEASURED (cron.job_run_details, read 2026-12-03 23:0xZ). The job's own statement is healthy: 24-59 s per run, 22 of
-- the last 23 hourly runs succeeded. The failure in v_job_health is "job startup timeout" at 21:52Z, i.e. pg_cron could
-- not start the run, not a slow query. Minute :52 is the worst minute on the cluster for that: over 3 days 112
-- "job startup timeout" rows fell on :52 (21 different jobs), 25 on :15, 9 on :18, 2 on :17, 1 on :47 and none on any
-- other minute. :52 also starts capture-review-sweep (34-37 s), hero-make-heat-check and refresh-for-sale-count itself.
-- WHY :31. No startup timeout there in 3 days; 24 busy cron-seconds per hour over the last 3 h (among the 8 quietest
-- minutes); clear of pricing-v2-score (:11/:26/:41/:56), market-stats-cache-refresh (:23), refresh-feed-mv (:35 even
-- hours) and popup-make-stats-refresh (:47). A 24-59 s run ends before :33.
-- REVERT. SELECT cron.alter_job(jobid, schedule := '52 * * * *') FROM cron.job WHERE jobname = 'refresh-for-sale-count';
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $cron$
DECLARE j record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN RETURN; END IF;
  SELECT jobid, schedule, command INTO j FROM cron.job WHERE jobname = 'refresh-for-sale-count';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'refresh-for-sale-count is not scheduled'; END IF;
  IF j.schedule = '31 * * * *' THEN RETURN; END IF;
  IF j.schedule <> '52 * * * *' OR position('refresh_for_sale_count()' IN j.command) = 0 THEN
    RAISE EXCEPTION 'refresh-for-sale-count changed since 2026-12-03 (schedule %); re-read before retiming', j.schedule;
  END IF;
  PERFORM cron.alter_job(j.jobid, schedule := '31 * * * *');
  IF (SELECT schedule FROM cron.job WHERE jobid = j.jobid) <> '31 * * * *' THEN
    RAISE EXCEPTION 'refresh-for-sale-count retime did not take';
  END IF;
END
$cron$;
