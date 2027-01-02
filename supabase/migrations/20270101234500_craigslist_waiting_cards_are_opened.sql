-- Craigslist ads that only their search card reached are opened, the ones about to leave first, in the time the site sits unasked.
--
-- Defect, measured 2027-01-01 22:00Z: 13,413 live Craigslist asks in classified_asks_live had no observation (no read had ever
--   opened the ad), 13,399 of them with no import_queue row (never even tried), half of them older than six days. Of the 1,724
--   Craigslist cars created in the 24 h before, 1,313 came from a search card alone: 7% with a description, 7% with a mileage,
--   7% with a second photo (the 411 opened ones: 94%, 100%, 91%). Cause: only the feed poll (cron poll-craigslist, every 5 min)
--   opens an ad, in what is left of its 110 s after removal checks (up to 30 s) and search pages; it reached 24 of 100 due feeds
--   and opened 7 ads in the run read at 23:15Z. A card that leaves its search page before its turn is never opened. Since
--   2026-12-20 listing_url_taste sets that turn, so the ads scored low are the ones left unread: the order decides who is lost.
-- Fix: a feed of its own, fetch_strategy 'craigslist_waiting_cards' (poll-listing-feeds/waitingCards.ts). Its URLs are the live
--   cards no read has opened and no ledger row settled, soonest to stop being live first, never by score. It runs through the same
--   ledger, plan, ingest and one-request-per-2-s spacing as every Craigslist feed, up to 20 ads a run, under the same source_intake
--   throttle. Its cron job starts at minute 3 of every 5, after poll-craigslist's run (110 s from minute 0) has ended, so the site
--   still gets one request at a time. The general and Craigslist-wide polls skip this feed; only its job names it.
-- Cost: no Firecrawl and no search page (an ad read is a direct fetch, as today); one indexed read of at most 400 rows a run.
--   At 20 a run, up to 5,760 ads a day against about 1,300 new cards a day: the 13,400 waiting are read in about three days.
-- Rows written: listing_feeds (one feed), cron.job (one job), job_registry (its budget). Reads: classified_asks_live, import_queue.
-- Undo: SELECT cron.unschedule('craigslist-waiting-cards'); UPDATE public.listing_feeds SET enabled = false
--   WHERE feed_url = 'https://www.craigslist.org/#waiting-cards'; DROP FUNCTION public.craigslist_waiting_card_urls(integer);
--   DROP INDEX public.classified_asks_live_craigslist_unopened. Ads it opened keep their ordinary Craigslist observations.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

-- The read walks live_until in order and stops at the window; without it, every run scanned all Craigslist asks (2.2 s measured).
CREATE INDEX IF NOT EXISTS classified_asks_live_craigslist_unopened
  ON public.classified_asks_live (live_until)
  WHERE source_platform = 'craigslist' AND observation_id IS NULL;

CREATE OR REPLACE FUNCTION public.craigslist_waiting_card_urls(p_limit integer DEFAULT 400)
RETURNS TABLE(url text, live_until timestamptz, listed_at timestamptz)
LANGUAGE sql STABLE PARALLEL SAFE SET search_path = public, pg_temp AS $fn$
  -- house-ok: the Craigslist search-card board; only Craigslist lands asks from search cards (poll-listing-feeds/cards.ts).
  SELECT a.card ->> 'url', a.live_until, a.listed_at
    FROM public.classified_asks_live a
   WHERE a.source_platform = 'craigslist'
     AND a.observation_id IS NULL
     AND a.live_until > now()
     AND (a.card ->> 'url') ~ '^https://www\.craigslist\.org/view/d/[a-z0-9-]+/[A-Za-z0-9]{10,40}$'
     -- Only what the feed's plan would read now (ledgerDecision, poll-listing-feeds/ledger.ts): not settled, not used up,
     -- not in backoff, not in revision. Otherwise ads the plan skips could fill the window and stall the reader.
     AND NOT EXISTS (SELECT 1 FROM public.import_queue q
                      WHERE q.listing_url = a.card ->> 'url'
                        AND (q.status IN ('complete', 'skipped', 'revision')
                             OR (q.status = 'failed'
                                 AND (coalesce(q.attempts, 0) >= coalesce(nullif(q.max_attempts, 0), 3)
                                      OR q.next_attempt_at > now()))))
   ORDER BY a.live_until ASC, a.card ->> 'url'
   LIMIT least(greatest(coalesce(p_limit, 400), 1), 1000);
$fn$;

COMMENT ON FUNCTION public.craigslist_waiting_card_urls(integer) IS
  'Share URLs of live Craigslist asks that no read has opened (observation_id null) and that the feed''s plan would read now (no import_queue row that is complete, skipped, in revision, used up or in backoff), soonest to stop being live first. Read by poll-listing-feeds for the craigslist_waiting_cards feed (waitingCards.ts). Migration 20270101234500.';

REVOKE ALL ON FUNCTION public.craigslist_waiting_card_urls(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.craigslist_waiting_card_urls(integer) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.craigslist_waiting_card_urls(integer) TO service_role;

-- Interval 3 minutes: a run ends within 2 minutes of its start (110 s budget), so the next 5-minute call always finds it due.
-- last_polled_at ahead of now: the deploy applies migrations before it deploys functions, and the poll-listing-feeds still live
-- in those minutes does not know this strategy. Not due for 15 minutes, no reader of either version takes the feed before then.
INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes, last_polled_at)
VALUES ('craigslist', 'CL - ads only a search card reached', 'https://www.craigslist.org/#waiting-cards', 'html',
  jsonb_build_object('fetch_strategy', 'craigslist_waiting_cards',
    'note', 'Its URLs come from craigslist_waiting_card_urls(), not a page. Read only by cron craigslist-waiting-cards (migration 20270101234500).'),
  true, 3, now() + interval '11 minutes')
ON CONFLICT (feed_url) DO NOTHING;

DO $job$
DECLARE
  v_feed uuid;
BEGIN
  SELECT id INTO v_feed FROM public.listing_feeds WHERE feed_url = 'https://www.craigslist.org/#waiting-cards';
  IF v_feed IS NULL THEN
    RAISE EXCEPTION 'craigslist_waiting_cards: the feed row is missing' USING ERRCODE = '55000';
  END IF;
  PERFORM cron.schedule('craigslist-waiting-cards', '3-59/5 * * * *', format($c$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/poll-listing-feeds',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := jsonb_build_object('feed_id', %L, 'batch_size', 1),
    timeout_milliseconds := 120000);
$c$, v_feed));
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'craigslist-waiting-cards') THEN
    PERFORM public.job_registry_register('craigslist-waiting-cards', 'skylar',
      'Opens live Craigslist ads that only their search card reached, soonest to stop being live first, up to 20 a run, in the minutes poll-craigslist leaves the site unasked.',
      5000, 18, 0.34, interval '6 hours', 0.010,
      'Same shape as poll-craigslist (gb32 seed 2026-12-16: p95 582 ms for the queued web call, peak 12 runs an hour): one web call queued every 5 minutes, the reads happen in the edge function. The database read is one indexed walk of at most 400 rows.',
      'migration 20270101234500_craigslist_waiting_cards_are_opened', false, 3,
      'supabase/migrations/20270101234500_craigslist_waiting_cards_are_opened.sql');
  END IF;
END $job$;

COMMIT;
