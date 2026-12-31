-- duPont REGISTRY Live: its open lots are read from the home page every 4 hours, and each lot's result after its end.
--
-- Rows: listing_feeds (one new feed, read by poll-listing-feeds, which hands each new lot to ingest);
--   cron extract-dupont-live (files the auction record: open lots active with their scheduled end, closed lots with their result);
--   observation_sources 'dupontregistry' (the name the 30 cars found there already carry) gets its species before any record lands.
-- Measured 2026-12-31: lots came only from the site's alert mail, 35 from 14 to 23 December, when that mail stopped. The home
--   page shows 12 open lots; 6 of them are not held. Of the 35 held cars none has an auction record, and 28 have no result although
--   8 of 8 pages read today state one. The page needs no login, no language model and no Firecrawl; robots.txt allows /auction
--   with a crawl delay of 2 s.
-- Requests: 6 home reads a day each for feed and job, one page per new lot and one after its end.
-- A refusal: the feed records 'blocked by site' and waits 6 to 24 hours (siteRefusal, poll-listing-feeds); the job ends that run
--   at once. No Firecrawl either way: the host has no allowance. Two failed polls in a row raise the listing-feed-watch alarm.
-- Undo: set enabled = false on the feed; SELECT cron.unschedule('extract-dupont-live'); records keep extraction_method
--   'extract-dupont-live' and their run id.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';

UPDATE public.observation_sources
   SET species = 'timed_auction', species_set = '{timed_auction}', supported_observations = coalesce(supported_observations, '{listing,sale_result}'), updated_at = now(),
       species_evidence = jsonb_build_object('examined_at', '2026-12-31', 'extractor', 'extract-dupont-live', 'doc', 'data-machine-cases.md section 6: timed with soft close',
         'examined', jsonb_build_array('https://live.dupontregistry.com/',
           'https://live.dupontregistry.com/auction/2021-ferrari-812gts4433milesblutourdefrance70overbeigetradizione-5265',
           'https://live.dupontregistry.com/auction/2015-ferrari-458specialeclassichertified5014milesfactorynartstripe-5209'),
         'seen', 'Every lot page states status, start time, end time, highest bid, bid count and outcome. Whether a late bid moves the end was not seen.',
         'listing_rule', 'live.dupontregistry.com/auction/<slug>-<lot number>. Dealer ads at www.dupontregistry.com are the separate source dupont-registry.')
 WHERE slug = 'dupontregistry' AND species IS NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.observation_sources WHERE slug = 'dupontregistry' AND species = 'timed_auction') THEN
    RAISE EXCEPTION 'dupont_live_feed: source dupontregistry is missing or carries another species';
  END IF;
END $$;

INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes)
VALUES ('dupontregistry', 'duPont REGISTRY Live - Open lots', 'https://live.dupontregistry.com/', 'html',
  jsonb_build_object('fetch_strategy', 'firecrawl_html', 'prefer_direct_fetch', true, 'listing_url_prefix', 'https://live.dupontregistry.com',
    'listing_url_regex', '(?:https://live\.dupontregistry\.com)?/auction/[a-z0-9][a-z0-9-]*-\d+', 'alarm_after_failures', 2), true, 240)
ON CONFLICT (feed_url) DO NOTHING;

SELECT cron.schedule('extract-dupont-live', '43 */4 * * *', $c$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/extract-dupont-live',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{}'::jsonb, timeout_milliseconds := 150000);
$c$);
SELECT public.job_registry_register('extract-dupont-live', 'skylar',
  'Files the auction record of duPont REGISTRY Live lots whose car is held: open lots with their scheduled end, closed lots with their result.',
  5000, 1, 0.34, interval '1 day', 0.001,
  'One web call queued every 4 hours; the reads happen in the edge function, at most 26 pages 2 s apart.',
  'migration 20261231161000_dupont_live_feed', false, 3, 'supabase/migrations/20261231161000_dupont_live_feed.sql');
COMMIT;
