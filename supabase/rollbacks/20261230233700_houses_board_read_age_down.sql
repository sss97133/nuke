-- Undo 20261230233700_houses_board_read_age: the bid whatever its age, title alone, no read_at slot, no house limit or pass clock.
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
DO $patch$
DECLARE
  body text := pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure);
  edit record;
BEGIN
  IF position('lot_read_at' IN body) = 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$v.listing_url, COALESCE(NULLIF(btrim(v.title), ''), NULLIF(btrim(v.listing_title), '')) AS title, h.house, h.label,
           hb.bid_max_age, GREATEST(rs.last_successful_sync, hb.last_full_read_at,
             COALESCE((SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
                       WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]'), v.updated_at)) AS lot_read_at,$a$,
     $b$v.listing_url, v.title, h.house, h.label,$b$),
    ($a$    ) h ON true
    LEFT JOIN public.live_board_houses hb ON hb.house = h.house
    LEFT JOIN public.live_auction_sources rs ON rs.slug = h.house
    WHERE v.is_public$a$,
     $b$    ) h ON true
    WHERE v.is_public$b$),
    ($a$'house', 'currency', 'bid_count', 'opening_price', 'read_at')$a$,
     $b$'house', 'currency', 'bid_count', 'opening_price')$b$),
    ($a$o.id, o.year, o.make, o.model, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.current_bid END, o.ends_at,$a$,
     $b$o.id, o.year, o.make, o.model, o.current_bid, o.ends_at,$b$),
    ($a$o.currency, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.bid_count END, o.opening_price, o.lot_read_at)$a$,
     $b$o.currency, o.bid_count, o.opening_price)$b$)
  ) AS e(was, is_now) LOOP
    IF length(body) - length(replace(body, edit.was, '')) <> length(edit.was) THEN
      RAISE EXCEPTION 'market_pulse_live_houses is not the body this rollback undoes: %', left(edit.was, 60);
    END IF;
    body := replace(body, edit.was, edit.is_now);
  END LOOP;
  EXECUTE body;
END
$patch$;
ALTER TABLE public.live_board_houses DROP COLUMN IF EXISTS bid_max_age, DROP COLUMN IF EXISTS last_full_read_at;
COMMIT;
