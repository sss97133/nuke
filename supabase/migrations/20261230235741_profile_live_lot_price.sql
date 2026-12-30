-- vehicle_profile_read: a car whose next auction is open leads with that lot's current bid.
--
-- A relisted car keeps its earlier lot in vehicles.listing_url, sale_status and sale_price until the new lot closes, and
-- the header reads those columns. active_relist_v1 corrects one case, an earlier reserve miss. Measured 2026-12-30 on
-- the live board: 79 open lots are on such cars; 46 lead with the earlier sale ("Last recorded sale"), 5 with its high bid.
-- The earlier sale stays in the car's sale history.
--
--   vehicle_live_lot_claim(id)  the header's price and label from the one open lot of this car, or NULL. The lot is the
--     car's single open auction event with its live auction row at the same address; the bid is the highest of the
--     event, the auction row and the lot's own monitored listing, which also states the currency. No house is named.
--     On all 79 lots it equals the board's bid, without running the board (1.2 s).
-- It answers NULL, and the header stays as it was, when no lot is open, when two are, when the open lot is already the
-- one in listing_url, when another car holds the same open lot, or when the lot's monitored listing is gone or no longer
-- live. The last is the board's own rule for taking a lot down; its 30-minute limit only picks which bid it shows.
-- Contract: supabase/sql/test_profile_live_lot_price.sql. Undo: supabase/rollbacks/20261230235741_profile_live_lot_price_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_live_lot_claim(p_vehicle_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $f$
  WITH open_lot AS (
    SELECT e.source_platform, e.source_url, rtrim(e.source_url, '/') AS url, e.current_price, count(*) OVER () AS n
    FROM public.vehicle_events e
    WHERE e.vehicle_id = p_vehicle_id AND e.event_type = 'auction' AND e.event_status IN ('active', 'live')
      AND e.ended_at > now() AND e.sold_at IS NULL AND e.final_price IS NULL AND e.duplicate_of_event_id IS NULL
      AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect), 0) = 0
  ), lot AS (
    SELECT o.source_platform, o.source_url, greatest(o.current_price, a.high_bid, m.high_bid) AS bid,
           CASE WHEN m.currency ~ '^[A-Z]{3}$' THEN m.currency END AS unit
    FROM open_lot o
    JOIN public.vehicles v ON v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND rtrim(v.listing_url, '/') IS DISTINCT FROM o.url
    JOIN LATERAL (
      SELECT max(x.high_bid) AS high_bid FROM public.auction_events_canonical x
      WHERE x.vehicle_id = p_vehicle_id AND x.source = o.source_platform AND rtrim(x.source_url, '/') = o.url
        AND x.outcome = 'live' AND x.auction_end_date > now() HAVING count(*) = 1) a ON true
    JOIN LATERAL (
      -- The monitor files each open lot under its own address, one row an address. The row is required: the board shows
      -- a lot while it reads auction_live, and the house's board sync ends it once the lot is off that board.
      SELECT max(l.high_bid)::numeric AS high_bid, max(upper(btrim(l.origin_metadata->>'currency'))) AS currency
      FROM public.vehicles l
      WHERE l.listing_url IN (o.url, o.url || '/') AND l.id <> p_vehicle_id AND l.is_public AND l.deleted_at IS NULL
        AND l.sale_status = 'auction_live' HAVING count(*) = 1) m ON true
    WHERE o.n = 1 AND o.url ~ '^https?://[^/]+/[^[:space:]#]+$'
      -- OFFSET 0 keeps the planner on the address index; without it this read every open auction row (400 ms).
      AND NOT EXISTS (SELECT FROM (SELECT x.vehicle_id, x.event_type, x.event_status, x.duplicate_of_event_id
          FROM public.vehicle_events x WHERE x.source_url IN (o.url, o.url || '/') OFFSET 0) other
        WHERE other.vehicle_id <> p_vehicle_id AND other.event_type = 'auction'
          AND other.event_status IN ('active', 'live') AND other.duplicate_of_event_id IS NULL)
  )
  SELECT jsonb_build_object(
    'price', jsonb_build_object('value', bid, 'unit', coalesce(unit, ''), 'trust', 0.7, 'observed_at', NULL,
      'source', jsonb_build_object('kind', 'listing', 'method', 'bid', 'url', source_url,
                                   'label', upper(translate(source_platform, '-_', '  ')))),
    'priceLabel', CASE WHEN unit IS NULL THEN 'Current bid · currency unrecorded' ELSE 'Current bid' END)
  FROM lot WHERE bid > 0 AND bid < 'Infinity'::numeric
$f$;
COMMENT ON FUNCTION public.vehicle_live_lot_claim(uuid) IS
  'The current bid of the one open auction lot of a car whose listing_url still points at an earlier listing, as the profile header''s price and priceLabel; NULL when there is no such lot or it is ambiguous. Invoker rights. Read by vehicle_profile_read.';
REVOKE ALL ON FUNCTION public.vehicle_live_lot_claim(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_live_lot_claim(uuid) TO anon, authenticated, service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  relist_head := relist_doc#>'{sections,0}';
  -- active_relist_v1.$a$;
  n1 text := $a$  relist_head := relist_doc#>'{sections,0}';
  -- live_lot_v1. An open lot of this car leads, whatever its earlier lot came to.
  -- Never replace a typed header, a stated listing or a qualified price.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
    relist_change := public.vehicle_live_lot_claim(p_vehicle_id);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_live_lot_v1.
  -- active_relist_v1.$a$;
BEGIN
  IF position('live_lot_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before adding the live lot', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
