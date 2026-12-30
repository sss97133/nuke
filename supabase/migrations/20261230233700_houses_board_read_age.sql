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
-- When a lot was read. An unchanged lot is not rewritten, so its row's clock is its last change: 823 of 1,273 eBay lots looked
-- a day old while complete passes ran every six hours, and Collecting Cars' 90 lots a median 5 h while its board was read
-- every ten minutes. The complete read is recorded on live_board_houses, which a visitor may read: last_full_read_at, and
-- last_full_read_lots, the vehicles whose stored bid that read confirmed. Writers: live_auction_board_sync (Collecting Cars,
-- PCarMarket, Bonhams, Broad Arrow, Gooding) and extract-ebay-motors' complete pass. A lot the read did not list, or listed
-- with another bid, is not on the list and keeps its own clock (one of PCarMarket's 18 on 2026-12-30).
-- live_auction_sources stays closed to visitors: row security with no policy gives them 0 rows, so the board's own gate on
-- it (20261022071500: a quiet house stays on while its reader reads) never held for a visitor. The gate reads the new clock.
--
-- read_at, appended after opening_price, is the later of the lot's own source clock and the complete read that confirmed it;
-- null when neither exists. Past the limit current_bid and bid_count are null, so no reader can say a bid, or "no bids yet".
-- title falls back to the stored listing_title. A lot past its stored close stays off: nothing reads Purple Wave's close.
-- Undo: supabase/rollbacks/20261230233700_houses_board_read_age_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
ALTER TABLE public.live_board_houses ADD COLUMN IF NOT EXISTS bid_max_age interval,
  ADD COLUMN IF NOT EXISTS last_full_read_at timestamptz, ADD COLUMN IF NOT EXISTS last_full_read_lots uuid[];
COMMENT ON COLUMN public.live_board_houses.bid_max_age IS 'A bid whose last confirming read is older than this is not shown as current: the age where, on repeat reads of this house, a stored bid stops being more likely right than wrong. Null: not measured, nothing withheld. Curves: migration 20261230233700.';
COMMENT ON COLUMN public.live_board_houses.last_full_read_at IS 'When this house''s complete open list was last read. Writers: live_auction_board_sync, extract-ebay-motors auctions.';
COMMENT ON COLUMN public.live_board_houses.last_full_read_lots IS 'The vehicles whose stored bid the read at last_full_read_at confirmed. A lot not listed was not on that read, or its bid was not stored.';
UPDATE public.live_board_houses SET bid_max_age = interval '12 hours' WHERE house = 'purplewave' AND bid_max_age IS NULL;
-- Until each writer's first run: the clock its house already has, and for eBay the lots on the newest pass's retained pages.
UPDATE public.live_board_houses h SET last_full_read_at = s.last_successful_sync
  FROM public.live_auction_sources s WHERE s.slug = h.house AND h.last_full_read_at IS NULL
   AND s.scraping_config #>> '{live_board,last_run,complete}' = 'true';
WITH pages AS MATERIALIZED (
  SELECT id, fetched_at, listing_url ~ 'offset=(2[68]|3[0-9])00(&|$)' AS last FROM public.listing_page_snapshots
  WHERE platform = 'ebay_motors' AND fetched_at > now() - interval '2 days'
    AND listing_url LIKE 'https://api.ebay.com/buy/browse/v1/item_summary/search%AUCTION%'
), pass AS MATERIALIZED (SELECT max(fetched_at) AS at FROM pages WHERE last),
items AS MATERIALIZED (
  SELECT DISTINCT i ->> 'legacyItemId' AS id FROM pass, pages JOIN public.listing_page_snapshots s USING (id),
    jsonb_array_elements(s.html::jsonb #> '{response,itemSummaries}') i
  WHERE pages.fetched_at BETWEEN pass.at - interval '1 minute' AND pass.at),
live AS MATERIALIZED (
  SELECT id, substring(listing_url from '/itm/([0-9]+)') AS item FROM public.vehicles
  WHERE sale_status = 'auction_live' AND platform_source = 'ebay-motors' AND deleted_at IS NULL)
UPDATE public.live_board_houses h SET bid_max_age = interval '36 hours', last_full_read_at = pass.at,
    last_full_read_lots = (SELECT array_agg(live.id) FROM live WHERE live.item IN (SELECT items.id FROM items))
  FROM pass WHERE h.house = 'ebay-motors' AND h.bid_max_age IS NULL;
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure);
  edit record;
BEGIN
  IF position('lot_read_at' IN body) > 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$v.listing_url, v.title, h.house, h.label,$a$,
     $b$v.listing_url, COALESCE(NULLIF(btrim(v.title), ''), NULLIF(btrim(v.listing_title), '')) AS title, h.house, h.label,
           hb.bid_max_age, GREATEST(CASE WHEN fr.id IS NOT NULL THEN hb.last_full_read_at END,
             (SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
                       WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]')) AS lot_read_at,$b$),
    ($a$    ) h ON true
    WHERE v.is_public$a$,
     $b$    ) h ON true
    LEFT JOIN public.live_board_houses hb ON hb.house = h.house
    LEFT JOIN (SELECT house, unnest(last_full_read_lots) AS id FROM public.live_board_houses) fr ON fr.house = h.house AND fr.id = v.id
    WHERE v.is_public$b$),
    ($a$COALESCE(max(src.last_successful_sync) >$a$, $b$COALESCE(max(src.last_full_read_at) >$b$),
    ($a$LEFT JOIN public.live_auction_sources src ON src.slug = o.house$a$, $b$LEFT JOIN public.live_board_houses src ON src.house = o.house$b$),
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
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.live_auction_board_sync(text,jsonb,boolean,text,text)'::regprocedure);
  was text := $a$  RETURN jsonb_build_object('slug', p_slug, 'lots', (SELECT count(*) FROM _board_lots), 'linked', v_linked,$a$;
BEGIN
  IF position('last_full_read_at' IN body) > 0 THEN RETURN; END IF;
  IF length(body) - length(replace(body, was, '')) <> length(was) THEN
    RAISE EXCEPTION 'live_auction_board_sync is not the body this migration was built on';
  END IF;
  EXECUTE replace(body, was, $b$  -- the public read clock: this complete board, and the lots whose stored bid it confirmed (20261230233700)
  UPDATE live_board_houses SET last_full_read_at = v_now, last_full_read_lots = (
    SELECT array_agg(v.id) FROM _board_lots b JOIN vehicles v ON v.id = b.vehicle_id
    WHERE v.sale_status = 'auction_live' AND coalesce(v.high_bid, v.sale_price) IS NOT DISTINCT FROM b.bid_cents / 100.0)
  WHERE house = p_slug AND p_complete;

$b$ || was);
END
$patch$;
COMMIT;
