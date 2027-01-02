-- auction_room_events: every bid, comment and sale that landed since the caller last asked, from every house, in one list.
--
-- live_bid_tape returns bids alone, a whole window at a time, and keeps bidders out. The comments table is open to a
-- visitor one car at a time; no reader gives what was just said across cars. This one stands beside the tape and calls it.
--
-- Where a row comes from
--   auction_comments by created_at (idx_auction_comments_created_at): bids, comments and sale lines with their author.
--   live_bid_tape: the bids of houses that write no comment rows. A bid both hold has one id here, and the comment row wins.
--   No house is named: which houses the tape covers stays the tape's business.
-- Keys
--   lot is the listing address (normalize_listing_url_key), so a lot filed under two vehicles is one lot.
--   id is lot#<the house's own event id>. The same event always has the same id, whichever row it came from.
-- Cursor
--   Pass back next. created_at is when a transaction began, so a slow one lands behind rows already read. next therefore
--   stays 15 seconds behind the clock, and the caller drops ids it has. A full page (more = true) moves next to its last row.
--   A cursor older than 30 minutes, or none, starts at 30 or 10 minutes ago: the list is a live room, not an archive.
-- Left out: private and deleted cars, rows with no car, and rows read more than two hours after they were posted (a page
-- read again later brings its whole thread; that is history, not news).
-- Contact details: text_redact_contact, on the whole text before it is cut short.
-- Undo: supabase/sql/revert_20261231005410_auction_room_events.sql. Contract: supabase/sql/test_auction_room_events.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE FUNCTION public.auction_room_events(p_since timestamptz DEFAULT NULL, p_limit integer DEFAULT 200)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
SET plan_cache_mode = force_custom_plan
AS $fn$
DECLARE
  v_now timestamptz := statement_timestamp();
  v_since timestamptz := greatest(least(coalesce(p_since, v_now - interval '10 minutes'), v_now), v_now - interval '30 minutes');
  v_limit integer := least(greatest(coalesce(p_limit, 200), 1), 500);
  v_out jsonb;
BEGIN
  WITH landed AS MATERIALIZED (
    SELECT c.id, c.source_url, c.platform, c.vehicle_id, c.comment_type, c.comment_text, c.bid_amount, c.author_username,
           c.is_seller, c.posted_at, c.created_at,
           -- Only BaT's own number is on both the comment and the taped bid. PCarMarket's bids land in both tables under different ids,
           -- so away from BaT a bid is named by its second and amount, here and on the tape.
           CASE WHEN c.bat_comment_id IS NULL AND c.comment_type = 'bid' AND c.bid_amount > 0
                THEN concat_ws('/', extract(epoch FROM date_trunc('second', c.posted_at))::bigint, trim_scale(c.bid_amount))
                ELSE coalesce(c.bat_comment_id::text, c.source_comment_id, c.id::text) END AS native
    FROM public.auction_comments c
    JOIN public.vehicles v ON v.id = c.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
    WHERE c.created_at > v_since AND c.created_at <= v_now
      AND c.posted_at > c.created_at - interval '2 hours' AND c.posted_at <= v_now + interval '1 minute'
      AND c.source_url IS NOT NULL
    ORDER BY c.created_at
    FETCH FIRST v_limit ROWS WITH TIES
  ), reach AS (
    -- A full page of comments ends at its last row; the tape must not run past it, or the cursor would skip the rest.
    SELECT CASE WHEN count(*) >= v_limit THEN max(l.created_at) ELSE v_now END AS until, count(*) >= v_limit AS cut FROM landed l
  ), spoken AS (
    SELECT public.normalize_listing_url_key(l.source_url) AS lot, l.native, 0 AS rank,
           CASE WHEN l.comment_type = 'sold' OR (l.comment_type = 'bid' AND l.comment_text ~* '^\s*sold\M') THEN 'sale'
                WHEN l.comment_type = 'bid' AND l.bid_amount > 0 AND l.comment_text !~* '^\s*offer\M' THEN 'bid'
                ELSE 'comment' END AS kind,
           l.source_url AS url, l.vehicle_id, public.market_venue_label(l.platform) AS house,
           l.platform, l.bid_amount, l.comment_text, l.author_username, l.is_seller, l.posted_at AS at, l.created_at AS arrived
    FROM landed l
  ), taped AS (
    SELECT public.normalize_listing_url_key(b ->> 'source_url') AS lot,
           -- A polled house gives the state of its bidding, not a bid: the same state read twice is one event.
           CASE WHEN b ->> 'event_kind' = 'bid' AND b ->> 'house' = 'bringatrailer' THEN b ->> 'source_event_id'
                WHEN b ->> 'event_kind' = 'bid' THEN concat_ws('/', extract(epoch FROM date_trunc('second', (b ->> 'bid_at')::timestamptz))::bigint, trim_scale((b ->> 'amount')::numeric))
                ELSE concat_ws('/', b ->> 'bid_count', b ->> 'amount') END AS native,
           b ->> 'source_url' AS url, (b ->> 'vehicle_id')::uuid AS vehicle_id, b ->> 'house' AS house, (b ->> 'amount')::numeric AS amount,
           b ->> 'currency' AS currency, b ->> 'event_kind' <> 'bid' AS polled, (b ->> 'bid_at')::timestamptz AS at, (b ->> 'ingested_at')::timestamptz AS arrived
    FROM jsonb_array_elements(public.live_bid_tape(ceil(extract(epoch FROM v_now - v_since) / 60)::integer) -> 'bids') b
    WHERE b ->> 'event_kind' IN ('bid', 'bid_snapshot')
  ), every AS (
    SELECT s.lot, s.native, s.rank, s.kind, s.url, s.vehicle_id, s.house,
           CASE s.kind WHEN 'bid' THEN s.bid_amount
             WHEN 'sale' THEN coalesce(replace(substring(s.comment_text FROM '(?i)\mfor\s+(?:[A-Z]{3}\s*)?[$€£]?\s*([0-9][0-9,]*(?:\.[0-9]+)?)'), ',', '')::numeric, s.bid_amount) END AS amount,
           CASE s.kind WHEN 'bid' THEN public.external_auction_bid_currency(s.platform, s.comment_text)
             WHEN 'sale' THEN public.external_auction_bid_currency(s.platform, substring(s.comment_text FROM '(?i)\mfor\s+(.*)$')) END AS currency,
           nullif(public.text_redact_contact(s.author_username), 'Unknown') AS username, coalesce(s.is_seller, false) AS seller,
           CASE WHEN s.kind <> 'bid' THEN public.text_redact_contact(btrim(s.comment_text)) END AS words, false AS polled, s.at, s.arrived
    FROM spoken s
    UNION ALL
    SELECT t.lot, t.native, 1, 'bid', t.url, t.vehicle_id, public.market_venue_label(t.house), t.amount, t.currency, NULL, false, NULL, t.polled, t.at, t.arrived
    FROM taped t, reach r
    WHERE t.arrived > v_since AND t.arrived <= r.until AND t.at > t.arrived - interval '2 hours'
  ), once AS (
    SELECT DISTINCT ON (e.lot, e.native) e.* FROM every e WHERE e.lot IS NOT NULL ORDER BY e.lot, e.native, e.rank, e.arrived, e.vehicle_id
  ), page AS (
    SELECT o.* FROM once o ORDER BY o.arrived FETCH FIRST v_limit ROWS WITH TIES
  ), tail AS (
    SELECT (SELECT r.cut FROM reach r) OR (SELECT count(*) FROM once) > (SELECT count(*) FROM page) AS more,
           coalesce((SELECT max(p.arrived) FROM page p), v_since) AS last_at
  )
  SELECT jsonb_build_object('v', 1, 'as_of', v_now, 'from', v_since, 'more', t.more,
    -- A full page stops at the same guard; asked again from there it goes on past it, so paging always ends.
    'next', CASE WHEN t.more AND (t.last_at <= v_now - interval '15 seconds' OR v_since >= v_now - interval '15 seconds') THEN t.last_at
                 ELSE greatest(v_since, v_now - interval '15 seconds') END,
    'events', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', p.lot || '#' || p.native, 'kind', p.kind, 'lot', p.lot, 'url', p.url, 'vehicle_id', p.vehicle_id, 'house', p.house,
        'amount', p.amount, 'currency', p.currency, 'user', p.username, 'seller', p.seller,
        'text', CASE WHEN length(p.words) > 280 THEN left(p.words, 279) || '…' ELSE nullif(p.words, '') END,
        'polled', nullif(p.polled, false), 'at', p.at, 'arrived', p.arrived)) ORDER BY p.arrived, p.at, p.lot, p.native) FROM page p), '[]'::jsonb))
  INTO v_out FROM tail t;
  RETURN v_out;
END
$fn$;
COMMENT ON FUNCTION public.auction_room_events(timestamptz, integer) IS
  'Public. Bids, comments and sales that landed after p_since (default 10 minutes ago, at most 30), oldest first, at most p_limit (200, up to 500) and the ties of the last one. Call again with next and drop ids already held: next stays 15 s behind so a slow write is not lost. kind: bid, comment, sale. lot is the listing address, the key of a room. at is the house''s clock, arrived is ours. polled = true: the state of a house''s bidding as read, not one bid. currency is missing when the source does not state it. Comment text has contacts masked by text_redact_contact and is cut at 280 characters.';
REVOKE ALL ON FUNCTION public.auction_room_events(timestamptz, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.auction_room_events(timestamptz, integer) TO anon, authenticated, service_role;
COMMIT;
