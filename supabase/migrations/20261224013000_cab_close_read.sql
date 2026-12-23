-- cab-close-read: go back for the result of a Cars & Bids lot that was first read while it was live.
--
-- Rows: auction_events where source = 'cars_and_bids', outcome = 'live', auction_end_date in the past.
--   Writer of the live row: cab-alert-drain / process-alert-email -> process-import-queue -> extract-cars-and-bids-core,
--   which reads the listing the day it is announced and marks its import_queue row 'complete'.
--   Nothing reads the lot again: cars_bids_unqueued_targets() skips any lot that has an import_queue row, and no job
--   calls the extractor's 'recapture' action. The row stays 'live' after the hammer.
-- Measured 2026-12-23 19:40Z: 24 such rows with an end time in the last 14 days (oldest 2026-12-14); the lots that
--   closed 2026-12-21 and 2026-12-22 were still 'live'. market_day_read() counts them as awaiting, so Cars & Bids
--   never reaches the day verdict.
--   One hand run of the call this job makes, 3 lots that closed 18:42Z-19:39Z: all three landed
--   (sold 17000, reserve_not_met 6969, sold 14000) and auction_events.outcome moved off 'live'.
-- Rule: a lot is due 5 minutes after its end time, for 14 days. It is tried at most once in 2 hours: a fetch leaves a
--   listing_page_snapshots row, a refused fetch leaves an import_queue revision row, and either one holds the lot back.
-- Cost: one Firecrawl scrape per lot (about 12 to 35 closes a day), 3 lots a run; the extractor stops at
--   min_balance 100, the same floor cars-and-bids-targets-landing uses.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.cab_close_read_due(p_limit integer DEFAULT 3)
RETURNS text[]
LANGUAGE sql
STABLE
SET search_path TO 'pg_catalog', 'public'
AS $fn$
  SELECT coalesce(array_agg(d.url), '{}')
  FROM (
    SELECT a.source_url AS url
    FROM public.auction_events a
    WHERE a.source = 'cars_and_bids'
      AND a.outcome = 'live'
      AND a.duplicate_of IS NULL
      AND a.auction_end_date < now() - interval '5 minutes'
      AND a.auction_end_date > now() - interval '14 days'
      AND a.source_listing_id ~ '^[a-zA-Z0-9]+$'
      AND a.source_url ~ '^https://carsandbids[.]com/auctions/'
      AND NOT EXISTS (
        SELECT 1 FROM public.listing_page_snapshots s
        WHERE s.listing_url >= 'https://carsandbids.com/auctions/' || a.source_listing_id
          AND s.listing_url <  'https://carsandbids.com/auctions/' || a.source_listing_id || 'zzzz'
          AND s.fetched_at > greatest(a.auction_end_date, now() - interval '2 hours'))
      AND NOT EXISTS (
        SELECT 1 FROM public.import_queue q
        WHERE q.listing_url >= 'https://carsandbids.com/auctions/' || a.source_listing_id
          AND q.listing_url <  'https://carsandbids.com/auctions/' || a.source_listing_id || 'zzzz'
          AND q.status = 'revision'
          AND q.updated_at > now() - interval '2 hours')
    ORDER BY a.auction_end_date DESC
    LIMIT least(greatest(p_limit, 1), 8)
  ) d;
$fn$;

COMMENT ON FUNCTION public.cab_close_read_due(integer) IS
  'Cars & Bids lots still held as live after their end time (5 minutes to 14 days ago) and not tried in the last 2 hours; the URLs the cab-close-read job hands to extract-cars-and-bids-core recapture.';

REVOKE ALL ON FUNCTION public.cab_close_read_due(integer) FROM PUBLIC, anon, authenticated;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('cab-close-read', '2-59/5 * * * *',
      $cmd$SET statement_timeout = '20s'; SELECT net.http_post(url := get_service_url() || '/functions/v1/extract-cars-and-bids-core', headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()), body := jsonb_build_object('action', 'recapture', 'min_balance', 100, 'urls', to_jsonb(d.urls)), timeout_milliseconds := 150000) FROM (SELECT public.cab_close_read_due(3) AS urls) d WHERE cardinality(d.urls) > 0;$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('cab-close-read', 'skylar',
  'Re-reads each Cars & Bids lot still held as live after its end time through extract-cars-and-bids-core recapture, so auction_events.outcome carries the result within minutes of the close and the lot counts in market_day_read().',
  300, 12, 0.10, interval '1 hour', 0.01,
  'cab-close-read: the cron statement is one indexed select over auction_events (end date and outcome indexes, about 20 rows) plus one net.http_post; the edge call it starts is not cron DB time.',
  'migration 20261224013000_cab_close_read', false, 3,
  'supabase/migrations/20261224013000_cab_close_read.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cab-close-read');
