-- The houses' live board says when nobody has bid yet, and what the lot opens at.
--
-- Missing link: a lot's row carries current_bid and nothing else about its bids. On 2026-12-30, 958 of the 1,867 lots had
-- none: 945 on eBay Motors, 6 on PCarMarket, 4 on Collecting Cars, 3 on Purple Wave. Every one is recorded with bid_count 0,
-- and all 945 eBay lots with their opening price (origin_metadata current_bid, current_bid_kind 'opening_price'). The Nuke
-- app, given only an empty bid, told people the amount was unavailable.
--
-- market_pulse_live_houses gains two slots after currency: bid_count and opening_price. Null means the reader didn't record
-- it. current_bid stays a bid. The web and installed apps read the first 14 slots by position and ignore the rest.
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure);
  edit record;
BEGIN
  IF position('opening_price' IN body) > 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$COALESCE(NULLIF(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency$a$,
     $b$COALESCE(NULLIF(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency,
           CASE WHEN v.origin_metadata->>'bid_count' ~ '^[0-9]{1,6}$' THEN (v.origin_metadata->>'bid_count')::int END AS bid_count,
           CASE WHEN v.origin_metadata->>'current_bid_kind' = 'opening_price'
                 AND v.origin_metadata->>'current_bid' ~ '^[0-9]{1,10}(\.[0-9]{1,4})?$'
                THEN (v.origin_metadata->>'current_bid')::numeric END AS opening_price$b$),
    ($a$'image_url', 'no_reserve', 'listing_url', 'title', 'house', 'currency')$a$,
     $b$'image_url', 'no_reserve', 'listing_url', 'title', 'house', 'currency', 'bid_count', 'opening_price')$b$),
    ($a$o.image_url, o.no_reserve, o.listing_url, o.title, o.house, o.currency)$a$,
     $b$o.image_url, o.no_reserve, o.listing_url, o.title, o.house, o.currency, o.bid_count, o.opening_price)$b$)
  ) AS e(was, is_now) LOOP
    IF length(body) - length(replace(body, edit.was, '')) <> length(edit.was) THEN
      RAISE EXCEPTION 'market_pulse_live_houses is not the body this migration was built on: %', left(edit.was, 60);
    END IF;
    body := replace(body, edit.was, edit.is_now);
  END LOOP;
  EXECUTE body;
END
$patch$;
COMMIT;
