-- Undo 20261230235930_vehicle_sale_history_once.sql: the view exactly as 20261230235623 defined it.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE VIEW public.vehicle_sale_history WITH (security_invoker = true) AS
SELECT t.id, t.vehicle_id, t.event_type, t.event_date, t.title,
       CASE WHEN nullif(t.metadata->>'platform', '') IS NULL AND public.feed_source_label(t.source) IS NOT NULL
            THEN jsonb_build_object('platform', public.feed_source_label(t.source)) ELSE '{}'::jsonb END
       || CASE WHEN paid.amount IS NULL OR lot.currency = 'USD' THEN coalesce(t.metadata, '{}'::jsonb)
               ELSE (t.metadata - ARRAY['final_price', 'sale_price', 'high_bid']) || jsonb_strip_nulls(jsonb_build_object(
                 'final_price', CASE WHEN lot.currency IS NOT NULL AND lot.fx > 0 THEN round(paid.amount * lot.fx) END,
                 'native_price', CASE WHEN lot.currency IS NOT NULL THEN paid.amount END,
                 'currency', lot.currency,
                 'price_currency_unrecorded', CASE WHEN lot.currency IS NULL THEN paid.amount END)) END AS metadata,
       'timeline_events'::text AS held_in
FROM public.timeline_events t
CROSS JOIN LATERAL (
  -- The amount the screen prints, in the order it looks for it.
  SELECT (SELECT (k.v #>> '{}')::numeric FROM unnest(ARRAY[t.metadata->'final_price', t.metadata->'sale_price', t.metadata->'high_bid'])
            WITH ORDINALITY k(v, n) WHERE jsonb_typeof(k.v) = 'number' ORDER BY k.n LIMIT 1) AS amount) paid
CROSS JOIN LATERAL (
  SELECT coalesce(upper(nullif(t.metadata->>'currency', '')), CASE WHEN count(DISTINCT c.code) = 1 THEN max(c.code) END) AS currency,
         max(e.fx_to_usd) FILTER (WHERE c.code <> 'USD' AND c.code = coalesce(upper(nullif(t.metadata->>'currency', '')), c.code)) AS fx
  FROM public.vehicle_events e
  CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(e.currency_code, ''), nullif(e.metadata->>'currency', ''),
    (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = e.vehicle_id
       AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(e.source_url)))) AS code) c
  WHERE e.vehicle_id = t.vehicle_id AND e.identity_check IS DISTINCT FROM 'mismatch'
    AND (public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
           = public.sale_read_url_key(e.source_url)
      OR (abs(t.event_date - (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date) <= 3
          AND paid.amount IN (e.final_price, e.hammer_price, e.gross_price, e.high_bid, e.current_price)))) lot
WHERE t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
UNION ALL
SELECT e.id, e.vehicle_id, 'auction_sold'::text, (e.sold_at AT TIME ZONE 'UTC')::date,
       'Sold: ' || label.name,
       jsonb_strip_nulls(jsonb_build_object(
         'final_price', CASE WHEN money.currency = 'USD' THEN e.final_price
                             WHEN money.currency IS NOT NULL AND e.fx_to_usd > 0 THEN round(e.final_price * e.fx_to_usd) END,
         'native_price', CASE WHEN money.currency <> 'USD' THEN e.final_price END,
         'currency', money.currency,
         'price_currency_unrecorded', CASE WHEN money.currency IS NULL THEN e.final_price END,
         'price_basis', e.price_basis,
         'platform', label.name,
         'listing_url', CASE WHEN e.source_url ~* '^https?://' THEN e.source_url END,
         'lot_number', nullif(e.metadata->>'lot_number', ''),
         'bid_count', nullif(e.bid_count, 0))),
       'vehicle_events'::text
FROM public.vehicle_events e
CROSS JOIN LATERAL (SELECT coalesce(public.feed_source_label(e.source_platform),
                                    initcap(translate(e.source_platform, '-_', '  '))) AS name) label
CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(e.currency_code, ''), nullif(e.metadata->>'currency', ''),
  (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = e.vehicle_id
     AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(e.source_url)))) AS currency) money
WHERE e.event_status = 'sold' AND e.final_price > 0 AND e.sold_at <= now() AND isfinite(e.sold_at)
  AND e.duplicate_of_event_id IS NULL AND coalesce(cardinality(e.source_suspect), 0) = 0
  AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
  AND (e.sale_outcome IS NULL OR e.sale_outcome = 'sold') AND e.price_basis_conflict IS NOT TRUE
  AND e.price_verification IS DISTINCT FROM 'contradicted'
  AND (e.sale_truth_role IS NULL OR e.sale_truth_role = 'hammer')
  AND NOT EXISTS (
    SELECT FROM public.timeline_events t
    WHERE t.vehicle_id = e.vehicle_id AND t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
      AND (public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
             = public.sale_read_url_key(e.source_url)
        OR (abs(t.event_date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
            AND EXISTS (SELECT FROM unnest(ARRAY[e.final_price, e.hammer_price, e.gross_price]) p
                        WHERE t.cost_amount = p OR to_jsonb(p) IN
                          (t.metadata->'final_price', t.metadata->'sale_price', t.metadata->'high_bid')))))
  AND NOT EXISTS (
    -- Of two rows for one sale keep the one that states its currency, then the larger price (the total paid), then the older.
    SELECT FROM public.vehicle_events o
    CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(o.currency_code, ''), nullif(o.metadata->>'currency', ''),
      (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = o.vehicle_id
         AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(o.source_url)))) AS currency) other
    WHERE o.vehicle_id = e.vehicle_id AND o.id <> e.id
      AND o.event_status = 'sold' AND o.final_price > 0 AND o.sold_at <= now() AND isfinite(o.sold_at)
      AND o.duplicate_of_event_id IS NULL AND coalesce(cardinality(o.source_suspect), 0) = 0
      AND o.identity_check IS DISTINCT FROM 'mismatch' AND o.metadata->>'withdrawn_at' IS NULL
      AND (o.sale_outcome IS NULL OR o.sale_outcome = 'sold') AND o.price_basis_conflict IS NOT TRUE
      AND o.price_verification IS DISTINCT FROM 'contradicted'
      AND (o.sale_truth_role IS NULL OR o.sale_truth_role = 'hammer')
      AND (public.sale_read_url_key(o.source_url) = public.sale_read_url_key(e.source_url)
        OR (abs((o.sold_at AT TIME ZONE 'UTC')::date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
            AND coalesce(other.currency, money.currency, '') = coalesce(money.currency, other.currency, '')
            AND ARRAY[o.final_price, o.hammer_price, o.gross_price] && ARRAY[e.final_price, e.hammer_price, e.gross_price]))
      AND (other.currency IS NOT NULL, o.final_price, coalesce(e.created_at, 'infinity'), e.id)
        > (money.currency IS NOT NULL, e.final_price, coalesce(o.created_at, 'infinity'), o.id));

COMMENT ON VIEW public.vehicle_sale_history IS
  'A car''s recorded sales, one row per sale: timeline sale rows plus sold vehicle_events no timeline row reports. '
  'final_price in metadata is US dollars on record; native_price and currency hold a foreign sale''s own amount; '
  'price_currency_unrecorded is an amount whose currency nobody recorded. Read only. '
  'Filter by vehicle_id. Read by the car screen''s SALE HISTORY section.';

DROP FUNCTION IF EXISTS public.sale_title_amount(text);
COMMIT;
