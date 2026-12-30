-- The houses' live board says when each lot was read, and stops calling a bid current once it is probably wrong.
--
-- Missing link: a lot's row carries current_bid with no clock of its own. Purple Wave's 188 lots were last read a median 64 h
-- before 2026-12-30 16:17Z, and 445 of the 568 lots compared at 16:07Z showed a bid below the house's (0 above).
--
-- How fast a stored bid goes wrong, from pages this database already holds: share of lots whose bid was the same later.
--   Purple Wave (62 inventory pages, 957 lots, 2026-12-01..30):  6-12 h 55%, 12-24 h 47%, 24-48 h 13%, 4-10 d 7%
--   eBay Motors (23 complete passes, 8,348 lots, 2026-12-20..30): 6 h 85%, 12 h 75%, 24 h 60%, 48 h 42%, 72 h 31%
--   eBay Motors lots with no bids, still none:                    6 h 98%, 24 h 92%, 48 h 86%, 5-6 d 71%
-- live_board_houses.bid_max_age is each house's own limit: the age where a stored bid stops being more likely right than
-- wrong. Purple Wave 12 h, eBay Motors 36 h. A house with no row value was not measured and nothing is withheld.
--
-- eBay's lots are read every six hours in a complete pass, but an unchanged lot is not rewritten, so its row clock is its last
-- change: 823 of 1,273 looked a day old. live_board_houses.last_full_read_at is the pass's own clock (extract-ebay-motors
-- writes it); its first value here is the last page of the newest pass retained in listing_page_snapshots.
--
-- read_at, appended after opening_price, is the later of the lot's own source clock and its house's last complete read. Past
-- the limit current_bid and bid_count are null, so no reader can say a bid, or "no bids yet". title falls back to the stored
-- listing_title. A lot past its stored close stays off: a kept Purple Wave lot would never leave, nothing reads its close.
-- Undo: supabase/rollbacks/20261230233700_houses_board_read_age_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
ALTER TABLE public.live_board_houses ADD COLUMN IF NOT EXISTS bid_max_age interval, ADD COLUMN IF NOT EXISTS last_full_read_at timestamptz;
COMMENT ON COLUMN public.live_board_houses.bid_max_age IS 'A bid whose last confirming read is older than this is not shown as current: the age where, on repeat reads of this house, a stored bid stops being more likely right than wrong. Null: not measured, nothing withheld. Curves: migration 20261230233700.';
COMMENT ON COLUMN public.live_board_houses.last_full_read_at IS 'When this house''s complete open list was last read. Set by a reader that does not rewrite unchanged lots and has no live_auction_sources row (extract-ebay-motors auctions).';
UPDATE public.live_board_houses SET bid_max_age = interval '12 hours' WHERE house = 'purplewave' AND bid_max_age IS NULL;
UPDATE public.live_board_houses SET bid_max_age = interval '36 hours', last_full_read_at = COALESCE(last_full_read_at,
    (SELECT max(s.fetched_at) FROM public.listing_page_snapshots s WHERE s.platform = 'ebay_motors' AND s.fetched_at > now() - interval '2 days'
       AND s.listing_url LIKE 'https://api.ebay.com/buy/browse/v1/item_summary/search%AUCTION%' AND s.listing_url ~ 'offset=(2[68]|3[0-9])00(&|$)'))
 WHERE house = 'ebay-motors' AND bid_max_age IS NULL;
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure);
  edit record;
BEGIN
  IF position('lot_read_at' IN body) > 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$v.listing_url, v.title, h.house, h.label,$a$,
     $b$v.listing_url, COALESCE(NULLIF(btrim(v.title), ''), NULLIF(btrim(v.listing_title), '')) AS title, h.house, h.label,
           hb.bid_max_age, GREATEST(rs.last_successful_sync, hb.last_full_read_at,
             COALESCE((SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
                       WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]'), v.updated_at)) AS lot_read_at,$b$),
    ($a$    ) h ON true
    WHERE v.is_public$a$,
     $b$    ) h ON true
    LEFT JOIN public.live_board_houses hb ON hb.house = h.house
    LEFT JOIN public.live_auction_sources rs ON rs.slug = h.house
    WHERE v.is_public$b$),
    ($a$'house', 'currency', 'bid_count', 'opening_price')$a$, $b$'house', 'currency', 'bid_count', 'opening_price', 'read_at')$b$),
    ($a$o.id, o.year, o.make, o.model, o.current_bid, o.ends_at,$a$,
     $b$o.id, o.year, o.make, o.model, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.current_bid END, o.ends_at,$b$),
    ($a$o.currency, o.bid_count, o.opening_price)$a$,
     $b$o.currency, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.bid_count END, o.opening_price, o.lot_read_at)$b$)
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
