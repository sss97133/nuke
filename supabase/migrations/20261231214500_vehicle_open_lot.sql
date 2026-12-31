-- One car's open auction lot, read by the rule the auctions board uses.
--
-- Missing link: the car's page (web) builds its auction line from vehicle_events, and most houses' readers keep the close
-- or the bid somewhere that line never looks. Measured 2026-12-31 14:16Z over the open lots of live_board_houses:
--   eBay Motors   1,299 lots, ended_at null on 1,290 (the close is in metadata.listing_ends_at, on purpose: the writer reads
--                 ended_at as "closed", _shared/ebay-motors/browseAuctions.ts)
--   Purple Wave     204 lots, ended_at null on all 204
--   Collecting Cars  96 lots, 22 without an event row; PCarMarket 19 lots, 6 without one
--   Hagerty          29 lots, current_price null on all of them although the board shows their bids
-- A visitor who opened such a car from /auctions saw "Activity undated" and no closing time. The board and the phone's car
-- page show the lot, because market_pulse_live_houses() reads it from the car's own row (sale_status, auction_end_date,
-- high_bid, origin_metadata). The phone fetches that whole board (530 KB) to find one car.
--
-- This reader is the same rule for one car, found by its key: open and public, its house by the link before the source name,
-- a bid older than live_board_houses.bid_max_age withheld with its count, an opening price kept apart from a bid, and a
-- record that inherited a later deadline left out. Null when the car has no open lot at such a house. Bring a Trailer's lots
-- are on market_pulse_live() and their events carry close and bid, so they are not read here.
-- Two bodies, one rule: supabase/sql/test_vehicle_open_lot.sql compares them lot by lot, and the done_checks row below does
-- the same on the live lots once a day.
-- Undo: supabase/rollbacks/20261231214500_vehicle_open_lot_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
CREATE OR REPLACE FUNCTION public.vehicle_open_lot(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object(
    'house', l.house, 'label', l.label, 'listing_url', l.listing_url, 'ends_at', l.ends_at, 'currency', l.currency,
    'current_bid', CASE WHEN l.read_at < now() - l.bid_max_age THEN NULL ELSE l.current_bid END,
    'bid_count', CASE WHEN l.read_at < now() - l.bid_max_age THEN NULL ELSE l.bid_count END,
    'opening_price', l.opening_price, 'no_reserve', l.no_reserve, 'read_at', l.read_at)
  FROM (
    SELECT h.house, h.label, h.bid_max_age, v.listing_url, v.auction_end_date::timestamptz AS ends_at,
           coalesce(nullif(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency,
           coalesce(v.high_bid, v.sale_price) AS current_bid,
           CASE WHEN v.origin_metadata->>'bid_count' ~ '^[0-9]{1,6}$' THEN (v.origin_metadata->>'bid_count')::int END AS bid_count,
           CASE WHEN v.origin_metadata->>'current_bid_kind' = 'opening_price'
                 AND v.origin_metadata->>'current_bid' ~ '^[0-9]{1,10}(\.[0-9]{1,4})?$'
                THEN (v.origin_metadata->>'current_bid')::numeric END AS opening_price,
           coalesce((v.origin_metadata->>'no_reserve')::boolean, false) AS no_reserve,
           -- The later of the lot's own source clock and the complete read of the house that confirmed its stored bid.
           greatest(CASE WHEN v.id = ANY (h.last_full_read_lots) THEN h.last_full_read_at END,
             (SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
               WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]')) AS read_at
      FROM public.vehicles v
     CROSS JOIN LATERAL (
       SELECT lh.* FROM public.live_board_houses lh
        WHERE lh.enabled AND (v.platform_source = lh.house OR v.listing_url ~* lh.host_pattern)
        ORDER BY (v.platform_source = lh.house AND v.listing_url ~* lh.host_pattern) DESC NULLS LAST,
                 (v.listing_url ~* lh.host_pattern) DESC NULLS LAST
        LIMIT 1) h
     WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL
       AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
       AND v.sale_status = 'auction_live' AND v.auction_end_date IS NOT NULL AND v.auction_end_date::timestamptz > now()
       -- The record may have inherited the next lot's deadline: retired only for its exact former URL, closed in both ledgers.
       AND CASE WHEN v.auction_outcome IN ('sold', 'reserve_not_met', 'cancelled') THEN NOT EXISTS (
         SELECT 1 FROM public.auction_events_canonical closed
          WHERE closed.vehicle_id = v.id AND nullif(closed.source, '') IS NOT NULL
            AND closed.outcome IN ('sold', 'reserve_not_met', 'cancelled')
            AND closed.outcome = v.auction_outcome AND closed.auction_end_date <= now()
            AND v.listing_url ~ '^https?://[^/]+/[^[:space:]#]+$'
            AND rtrim(closed.source_url, '/') = rtrim(v.listing_url, '/')
            AND EXISTS (
              SELECT 1 FROM public.vehicle_events prior
               WHERE prior.vehicle_id = closed.vehicle_id AND prior.source_platform = closed.source AND prior.event_type = 'auction'
                 AND prior.duplicate_of_event_id IS NULL AND prior.event_status IN ('ended', closed.outcome)
                 AND prior.ended_at = closed.auction_end_date
                 AND rtrim(prior.source_url, '/') = rtrim(closed.source_url, '/'))
            AND NOT EXISTS (
              SELECT 1 FROM public.vehicle_events current_lot
               WHERE current_lot.vehicle_id = closed.vehicle_id AND current_lot.source_platform = closed.source
                 AND current_lot.event_type = 'auction' AND current_lot.duplicate_of_event_id IS NULL
                 AND current_lot.event_status IN ('active', 'live')
                 AND rtrim(current_lot.source_url, '/') = rtrim(closed.source_url, '/'))
            AND NOT EXISTS (
              SELECT 1 FROM public.auction_events_canonical open_lot
               WHERE open_lot.vehicle_id = closed.vehicle_id AND open_lot.source = closed.source AND open_lot.outcome = 'live'
                 AND rtrim(open_lot.source_url, '/') = rtrim(closed.source_url, '/')))
         ELSE true END) l
$function$;
COMMENT ON FUNCTION public.vehicle_open_lot(uuid) IS
  'One car''s open auction lot at a house of live_board_houses, by the rule market_pulse_live_houses() uses for the auctions board: house, label, listing_url, ends_at, currency, current_bid and bid_count (null once the last read is older than the house''s bid_max_age), opening_price while nobody has bid, no_reserve, read_at. Null without such a lot; Bring a Trailer''s are on market_pulse_live(). Invoker rights. Read by the car''s page.';
REVOKE ALL ON FUNCTION public.vehicle_open_lot(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_open_lot(uuid) TO anon, authenticated, service_role;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('open-lot-same-on-page-and-board', 'An open auction lot says the same on the page of its car as on the auctions board.',
$q$WITH board AS MATERIALIZED (SELECT public.market_pulse_live_houses() AS j)
SELECT count(*) FILTER (WHERE jsonb_build_array(a->4, a->5, a->9, a->10, a->12, a->13, a->14, a->15, a->16) IS DISTINCT FROM
         jsonb_build_array(l->'current_bid', l->'ends_at', l->'no_reserve', l->'listing_url', l->'house', l->'currency', l->'bid_count', l->'opening_price', l->'read_at')) AS left_n,
       count(*) AS of_n
  FROM board, jsonb_array_elements(board.j->'auctions') a CROSS JOIN LATERAL public.vehicle_open_lot((a->>0)::uuid) l$q$,
  '20261231214500_vehicle_open_lot', 2)
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  stall_days = EXCLUDED.stall_days, closed_at = NULL, closed_reason = NULL;
COMMIT;
