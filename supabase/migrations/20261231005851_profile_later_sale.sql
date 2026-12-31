-- vehicle_profile_read: a car sold at a later lot leads with that sale, not with the bid of the earlier lot that found no buyer.
--
-- The car's own row (sale_status, auction_outcome, high_bid) is written by the source that found the car, and stays at that lot.
-- Measured 2026-12-31: 372 public cars say "not sold" while a later row says sold, with price and day; 302 of them hold up here
-- (39 of the rest are Concept Carz rows marked as an ask and dated to a month only).
-- Of 21 looked at logged out, 12 lead with the earlier lot's high bid and 9 with no price at all.
--
--   vehicle_recorded_sale_claim(id)  the header's price and label from the newest sold lot, or NULL.
-- It answers NULL, and the header stays as it was, when the sale is not more than three days after the last unsold lot or has
-- the same address (one auction told twice), when the newest day has two prices, and when vehicle_sale_price_untrusted refuses
-- the price. A sale without a recorded currency says so. No row is changed. An open lot, a typed header, an asking price and a stated listing keep their place.
--   A car sold privately after the auction, without a stated price, gets the words "Sold privately" and no amount.
-- Undo: supabase/rollbacks/20261231005851_profile_later_sale_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_recorded_sale_claim(p_vehicle_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $f$
  -- Newest lot of the car that a source calls sold, with a price and a day, when it is after the lot the header still shows.
  WITH car AS (
    SELECT v.id, (v.auction_end_date::timestamptz AT TIME ZONE 'UTC')::date AS own_day
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND (v.sale_status IN ('not_sold', 'unsold', 'bid_to') OR v.auction_outcome IN ('reserve_not_met', 'no_sale'))
  ), lots AS (
    SELECT e.event_status, e.final_price, e.currency_code, e.source_platform, rtrim(e.source_url, '/') AS source_url,
           coalesce(e.metadata->>'sold_at_precision', e.sold_at_precision) = 'month_placeholder' AS month_only,
           (e.sold_at AT TIME ZONE 'UTC')::date AS sold_on, (e.ended_at AT TIME ZONE 'UTC')::date AS ended_on
    FROM public.vehicle_events e JOIN car ON car.id = e.vehicle_id
    WHERE e.event_type = 'auction' AND e.duplicate_of_event_id IS NULL
      AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect), 0) = 0
      AND e.sale_truth_role IS DISTINCT FROM 'duplicate' AND e.sale_truth_role IS DISTINCT FROM 'ask'
  ), sold AS (
    SELECT l.*, dense_rank() OVER (ORDER BY l.sold_on DESC) AS nth FROM lots l
    WHERE l.event_status = 'sold' AND l.final_price > 0 AND l.sold_on <= current_date
  ), last AS (
    SELECT min(s.final_price) AS amount, min(s.sold_on) AS sold_on, bool_or(s.month_only) AS month_only,
           CASE WHEN min(s.currency_code) ~ '^[A-Z]{3}$' THEN min(s.currency_code) END AS unit,
           min(s.source_url) FILTER (WHERE s.source_url ~* '^https://') AS url, min(s.source_platform) AS house
    FROM sold s WHERE s.nth = 1
    -- Two prices for the newest day: neither is chosen here.
    HAVING count(DISTINCT s.final_price) = 1 AND count(DISTINCT s.currency_code) <= 1
  )
  SELECT jsonb_build_object(
    'price', jsonb_build_object('value', l.amount, 'unit', coalesce(l.unit, ''), 'trust', 0.9,
      'observed_at', CASE WHEN l.month_only IS NOT TRUE THEN l.sold_on::timestamp AT TIME ZONE 'UTC' END,
      'source', coalesce(public.vehicle_sold_event_source(p_vehicle_id, l.amount) || '{"kind": "listing", "method": "sold"}'::jsonb,
        jsonb_build_object('kind', 'listing', 'method', 'sold', 'url', l.url, 'label', upper(translate(l.house, '-_', '  '))))),
    'priceLabel', CASE WHEN l.unit IS NULL THEN 'Last recorded sale · currency unrecorded' ELSE 'Last recorded sale' END)
  FROM last l CROSS JOIN car
  CROSS JOIN LATERAL (SELECT coalesce(max(m.ended_on), car.own_day) AS missed_on FROM lots m WHERE m.event_status <> 'sold') u
  -- A second lot, not the same one told twice: more than three days later (for a sale known by its month, a later month) and
  -- at another address.
  WHERE CASE WHEN l.month_only THEN date_trunc('month', l.sold_on) > date_trunc('month', u.missed_on) ELSE l.sold_on > u.missed_on + 3 END
    AND NOT EXISTS (SELECT FROM lots m WHERE m.event_status <> 'sold' AND m.source_url = l.url)
    AND NOT public.vehicle_sale_price_untrusted(p_vehicle_id, l.amount)
  UNION ALL
  -- Sold after the auction, by private deal, price not stated: the word alone. It is the newest correction of the car's sale
  -- status that carries the house's own words.
  SELECT '{"price": null, "priceLabel": "Sold privately"}'::jsonb
  FROM public.vehicles v
  CROSS JOIN LATERAL (
    SELECT j.c FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v.provenance_metadata->'sale_provenance_corrections') = 'array'
      THEN v.provenance_metadata->'sale_provenance_corrections' ELSE '[]'::jsonb END) WITH ORDINALITY j(c, seq)
    WHERE j.c->>'field' = 'sale_status' ORDER BY j.seq DESC LIMIT 1) k
  WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.sale_status = 'sold' AND coalesce(v.sale_price, 0) = 0
    AND k.c#>>'{source,note}' ~* '\msold privately\M'
  LIMIT 1
$f$;
COMMENT ON FUNCTION public.vehicle_recorded_sale_claim(uuid) IS
  'The sale of a car whose own row says its lot did not sell, when a later lot is recorded as sold with a price and a day: the profile header''s price and priceLabel, or NULL. A car whose newest sale-status correction says "sold privately", without a price, gets that label and no price. Invoker rights: a visitor sees only what the tables let them see. Called by vehicle_profile_read.';
REVOKE ALL ON FUNCTION public.vehicle_recorded_sale_claim(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_recorded_sale_claim(uuid) TO anon, authenticated, service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  -- end_live_lot_v1.
  -- active_relist_v1.$a$;
  n1 text := $a$  -- end_live_lot_v1.
  -- later_sale_v1. A lot sold after the one that found no buyer beats its bid, or a blank.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
       OR relist_head->>'priceLabel' LIKE 'High bid%' AND relist_head#>'{price,reported_agreement}' IS NULL
         AND relist_head#>'{price,qualification}' IS NULL) THEN
    relist_change := public.vehicle_recorded_sale_claim(p_vehicle_id);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_later_sale_v1.
  -- active_relist_v1.$a$;
BEGIN
  IF position('later_sale_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before adding the later sale', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
