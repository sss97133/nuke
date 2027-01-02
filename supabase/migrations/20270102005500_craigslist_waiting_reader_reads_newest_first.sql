-- The Craigslist waiting-card reader (poll-listing-feeds/waitingCards.ts), tuned after its first live run.
--
-- Measured 2027-01-02 00:24:42-00:25:33Z, the first run: 20 ads read at one request every ~2.5 s, 18 answered HTTP 410 (taken
-- down), 1 share page had no canonical listing URL, 1 matched. The function read the oldest cards first (live_until ASC), so it
-- spent its reads on ads most likely gone. Cards now come newest sighting first (seen_at DESC): of 13,458 live unopened cards,
-- 1,261 were seen in the last 24 h.
--
-- The feed's interval drops from 3 to 1 minute. selectIntakeFeeds measures the interval from last_polled_at, stamped at the
-- end of a run, so with 3 the 00:28 call found the 00:25:31 stamp too recent and skipped. The cron ('3-59/5') sets the pace.
--
-- The cron moves from minute 3 to minute 2 of every 5. Its call starts late (measured 00:24:42, 00:29:44, 00:34:40: about
-- 100 s after the minute), so at minute 3 each run read into the next poll-craigslist minute: on 00:35:28 it ended 2 s before
-- poll-craigslist began. At minute 2 the same delay lands the reads in the middle of the gap.
--
-- In the same change (no SQL): a 410 answer is settled at once, not retried three times (ledger.ts isGoneReject); the reader
-- stops 20 s before the poll-craigslist minute after it starts and does not start while another Craigslist run is reading (waitingCards.ts).
--
-- Rows written: the function, one index made and one dropped, one listing_feeds row, one cron.job row, its change log row,
-- and the 39 import_queue rows below. Undo: restore the function and index from 20270101234500, set the feed's
-- poll_interval_minutes back to 3, and run the revert_sql in ops_cron_change_log for this change.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

CREATE INDEX IF NOT EXISTS classified_asks_live_craigslist_unopened_seen
  ON public.classified_asks_live (seen_at DESC)
  WHERE source_platform = 'craigslist' AND observation_id IS NULL;

CREATE OR REPLACE FUNCTION public.craigslist_waiting_card_urls(p_limit integer DEFAULT 400)
 RETURNS TABLE(url text, live_until timestamp with time zone, listed_at timestamp with time zone)
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
   -- Newest sighting first: an ad seen most recently is the one most likely still up.
   ORDER BY a.seen_at DESC NULLS LAST, a.card ->> 'url'
   LIMIT least(greatest(coalesce(p_limit, 400), 1), 1000);
$function$;

REVOKE ALL ON FUNCTION public.craigslist_waiting_card_urls(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.craigslist_waiting_card_urls(integer) TO service_role;

-- The old live_until index served only the oldest-first order.
DROP INDEX IF EXISTS public.classified_asks_live_craigslist_unopened;

UPDATE public.listing_feeds
   SET poll_interval_minutes = 1
 WHERE feed_url = 'https://www.craigslist.org/#waiting-cards';

-- The ads already read that answered 410 settle now as the new rule would have settled them (39 rows at 00:40Z, all failed,
-- one attempt, 'enrichment_failed: HTTP 410'). Their error text stays as the record of why.
UPDATE public.import_queue
   SET status = 'skipped', next_attempt_at = NULL
 WHERE listing_url LIKE 'https://www.craigslist.org/view/d/%'
   AND status = 'failed'
   AND error_message = 'enrichment_failed: HTTP 410';

DO $cron$
DECLARE
  j record;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'craigslist-waiting-cards';
  IF NOT FOUND THEN RETURN; END IF;  -- switched off: nothing to move
  PERFORM cron.alter_job(job_id := j.jobid, schedule := '2-59/5 * * * *');
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, j.jobname, format('schedule %s -> 2-59/5 * * * *', j.schedule),
          'its call starts about 100 s after the minute, so at minute 3 the reads ran into the next poll-craigslist minute',
          format('SELECT cron.alter_job(job_id := %s, schedule := %L);', j.jobid, j.schedule));
END $cron$;

COMMIT;
