-- Feed freshness: refresh-feed-mv every 2 h (was 6 h); refresh-feed-rollups no longer carries refresh_for_sale_count.
--
-- WHY (measured 2026-12-02 ~15:20 UTC).
--   refresh-feed-mv ('35 3-23/6 * * *') rebuilds vehicle_valuation_feed, the only table feed-query reads. A listing
--   that lands after a run is invisible to the feed for up to 6 h: at 15:17 UTC the view's newest craigslist row was
--   09:26 UTC. The last six runs took 1m51s-4m10s (cron.job_run_details, job 447), CONCURRENTLY, so readers are not
--   blocked. Every 2 h is 12 runs a day instead of 4.
--
--   refresh-feed-rollups ran `SELECT refresh_feed_rollups(); SELECT refresh_for_sale_count()` in one cron command, which
--   pg_cron runs as one transaction under the command's statement_timeout = 30s. The for-sale count takes 50.4 s
--   (EXPLAIN ANALYZE: 136,646 heap blocks of vehicle_events), so it timed out and rolled back refresh_feed_rollups with
--   it: 37 of 48 runs failed in 24 h, and feed_source_rollup (the feed's source list) and the strip counts stopped at
--   the last success (13:17 UTC).
--
-- WHAT.
--   job refresh-feed-mv         schedule '35 */2 * * *' (command unchanged)
--   job refresh-feed-rollups    command: refresh_feed_rollups() alone, same 30 s budget
--   job refresh-for-sale-count  new, '52 * * * *': refresh_for_sale_count() under the 90 s budget the function itself
--                               declares (SET statement_timeout = '90s' in its header; a function-level SET does not
--                               re-arm the timer of the statement already running, so the job states it). The function
--                               skips when its figure is under 55 minutes old.
--
-- Revert:
--   SELECT cron.alter_job(jobid, schedule := '35 3-23/6 * * *') FROM cron.job WHERE jobname = 'refresh-feed-mv';
--   SELECT cron.alter_job(jobid, command := 'SET statement_timeout = ''30s''; SET lock_timeout = ''3s''; SELECT public.refresh_feed_rollups(); SELECT public.refresh_for_sale_count()')
--     FROM cron.job WHERE jobname = 'refresh-feed-rollups';
--   SELECT cron.unschedule('refresh-for-sale-count');
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.alter_job(j.jobid, schedule := '35 */2 * * *')
    FROM cron.job j WHERE j.jobname = 'refresh-feed-mv';

    PERFORM cron.alter_job(j.jobid,
      command := $c$SET statement_timeout = '30s'; SET lock_timeout = '3s'; SELECT public.refresh_feed_rollups();$c$)
    FROM cron.job j WHERE j.jobname = 'refresh-feed-rollups';

    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'refresh-for-sale-count') THEN
      PERFORM cron.schedule('refresh-for-sale-count', '52 * * * *',
        $c$SET statement_timeout = '90s'; SET lock_timeout = '3s'; SELECT public.refresh_for_sale_count();$c$);
    END IF;
  END IF;
END
$cron$;
