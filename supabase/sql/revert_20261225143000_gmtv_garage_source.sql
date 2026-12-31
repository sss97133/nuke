-- Reverses 20261225143000_gmtv_garage_source: stops the feed and the watch. The source row and everything landed under it stay
-- (testimony is never deleted); the feed row stays too, disabled, so its poll history is kept.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';
UPDATE public.listing_feeds SET enabled = false, updated_at = now() WHERE source_slug = 'gmtv_garage';
UPDATE public.classified_ask_sources SET admitted = false, updated_at = now() WHERE source_platform = 'GMTV Garage';
DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'listing-feed-watch';
  END IF;
END
$cron$;
DELETE FROM public.job_run_streak_rules WHERE jobname = 'listing-feed-watch';
DROP FUNCTION IF EXISTS public.assay_watched_listing_feeds(boolean);
COMMIT;
