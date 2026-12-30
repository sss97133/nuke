-- The houses' live board stops calling a bid current once nobody has read it for a day, and says when each lot was read.
--
-- Missing link: a lot's row carries current_bid with no clock of its own. Purple Wave's 188 lots were last read a median 64 h
-- before 2026-12-30 16:17Z, and 445 of the 568 lots compared at 16:07Z showed a bid below the house's (0 above). On pages this
-- database already holds (62 pages, 957 lots, read twice or more), the bid was unchanged for 55% of lots re-read after
-- 6-12 h, 47% after 12-24 h, 13% after 24-48 h, 7% after 4-10 days. Past 24 h a stored bid is nearly always wrong.
--
-- read_at is the read that confirmed the lot: its own source clock, or its house's last complete board read when that is
-- later (a synced house rewrites a lot only when it changes). After 24 h current_bid and bid_count are null, so no reader
-- can say a bid, or "no bids yet". It is appended after opening_price; every earlier slot keeps its place.
-- title falls back to the stored listing_title. Purple Wave has neither (its writer now keeps the house's own lot name).
-- A lot past its stored close stays off: nothing may read these houses' close, so a kept lot would never leave.
-- Undo: supabase/rollbacks/20261230233700_houses_board_read_age_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure);
  edit record;
BEGIN
  IF position('lot_read_at' IN body) > 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$v.listing_url, v.title, h.house, h.label,$a$,
     $b$v.listing_url, COALESCE(NULLIF(btrim(v.title), ''), NULLIF(btrim(v.listing_title), '')) AS title, h.house, h.label,
           GREATEST((SELECT rs.last_successful_sync FROM public.live_auction_sources rs WHERE rs.slug = h.house),
             COALESCE((SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
                       WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]'), v.updated_at)) AS lot_read_at,$b$),
    ($a$'house', 'currency', 'bid_count', 'opening_price')$a$, $b$'house', 'currency', 'bid_count', 'opening_price', 'read_at')$b$),
    ($a$o.id, o.year, o.make, o.model, o.current_bid, o.ends_at,$a$,
     $b$o.id, o.year, o.make, o.model, CASE WHEN o.lot_read_at > now() - interval '24 hours' THEN o.current_bid END, o.ends_at,$b$),
    ($a$o.currency, o.bid_count, o.opening_price)$a$,
     $b$o.currency, CASE WHEN o.lot_read_at > now() - interval '24 hours' THEN o.bid_count END, o.opening_price, o.lot_read_at)$b$)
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
