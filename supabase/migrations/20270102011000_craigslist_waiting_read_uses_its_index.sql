-- craigslist_waiting_card_urls from 20270102005500 ordered seen_at DESC NULLS LAST, but its index sorts seen_at DESC with
-- nulls first, so the planner scanned every Craigslist ask and the read timed out: "fetch_failed: waiting cards:
-- TimeoutError" on the 00:44, 00:48 and 01:02Z runs, and the same statement hit 9 s by hand. Ordered seen_at DESC, the
-- same read took 1.7 s in production at 01:05Z (13,609 cards), still by a bitmap read of every card and a sort, and the
-- 00:44 and 00:48Z runs timed out on the old function the same way when the database was busy. So the function also turns
-- bitmap scans off for itself: the read then walks the index newest first and stops at the window, 27 ms at 01:10Z.
-- No card has a null seen_at (0 of 13,611), so the order is the same.
-- Rows written: none (the function only). Undo: the function as 20270102005500 wrote it.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.craigslist_waiting_card_urls(p_limit integer DEFAULT 400)
 RETURNS TABLE(url text, live_until timestamp with time zone, listed_at timestamp with time zone)
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
 -- The filters' row estimate is 1 (the URL pattern and live_until), so the planner reads every card by bitmap and sorts
 -- (1.2-1.7 s, over 5 s when the database is busy). Without bitmap scans it walks the seen_at index newest first and
 -- stops at the window: 27 ms in production at 01:10Z for 400 of 13,609 cards.
 SET enable_bitmapscan TO off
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
   ORDER BY a.seen_at DESC, a.card ->> 'url'
   LIMIT least(greatest(coalesce(p_limit, 400), 1), 1000);
$function$;

REVOKE ALL ON FUNCTION public.craigslist_waiting_card_urls(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.craigslist_waiting_card_urls(integer) TO service_role;

COMMIT;
