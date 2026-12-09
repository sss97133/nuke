-- Collecting Cars results: schedule collecting-cars-results (supabase/functions/collecting-cars-results).
--
-- Measured 2026-12-09: the last Collecting Cars sale on the market board was 2026-02-20. Lots that leave the live list
-- are ended with no price, and sync-live-auctions' sold-index step was deferred on every run ("results deferred: reserved
-- live capture time"). The house's own sold index (public Typesense, no Firecrawl) held 3,302 sold car lots since
-- 2026-02-01; 981 had a vehicles row, 8 were marked sold.
--
--   collecting-cars-results-recent   : every 30 min, lots that ended in the last 3 days (at most 60 a run)
--   collecting-cars-results-backfill : every 10 min, the oldest unsettled lots since 2026-02-01 (30 a run, about a day
--                                      to finish; a finished run reads the index and writes nothing). Unschedule it once
--                                      a run reports candidates 0.
-- Both are idempotent (a lot with a sold event is skipped). Revert: SELECT cron.unschedule('<name>') for each.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('collecting-cars-results-recent', 'collecting-cars-results-backfill');

SELECT cron.schedule(
  'collecting-cars-results-recent',
  '7,37 * * * *',
  $job$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/collecting-cars-results',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"mode": "recent", "days": 3, "limit": 60}'::jsonb,
    timeout_milliseconds := 120000
  );
  $job$
);

SELECT cron.schedule(
  'collecting-cars-results-backfill',
  '3-59/10 * * * *',
  $job$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/collecting-cars-results',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"mode": "backfill", "since": 1769904000, "limit": 30}'::jsonb,
    timeout_milliseconds := 120000
  );
  $job$
);

COMMIT;
