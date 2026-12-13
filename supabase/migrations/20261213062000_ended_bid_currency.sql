-- A denomination for the existing public high bid only. No new price, event or sale.
-- The archive is private: no caller-supplied URL, HTML, arbitrary lookup or raw return.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

CREATE FUNCTION public.ended_bid_currency(p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE sql STABLE STRICT SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET timezone = 'UTC'
SET jit = off
AS $reader$
WITH fact AS MATERIALIZED (
  SELECT f.vehicle_id, f.price_amount AS amount, f.bid_on, rtrim(f.source_url, '/') AS lot,
         v.currency_code AS vehicle_currency
  FROM public.vehicles v
  CROSS JOIN LATERAL public.vehicle_price_facts(ARRAY[v.id]) f
  WHERE v.id = p_vehicle_id AND f.vehicle_id = v.id
    AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)
    AND f.price_kind = 'bid' AND f.price_live IS FALSE AND f.bid_from = 'high_bid'
    AND f.price_amount = f.bid_amount AND f.price_amount BETWEEN 1 AND 999999999
    AND f.price_amount = trunc(f.price_amount) AND f.bid_on IS NOT NULL
    AND f.outcome = 'reserve_not_met' AND f.sold_amount IS NULL AND f.sold_on IS NULL
    AND f.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
    AND (v.auction_outcome IS NULL OR v.auction_outcome = 'reserve_not_met')
    AND v.sale_status IS DISTINCT FROM 'sold' AND v.winning_bid IS NULL
    AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
    AND v.sale_date IS NULL AND v.bat_sale_date IS NULL
), episode AS MATERIALIZED (
  SELECT f.*, a.id AS event_id, a.auction_end_date AS closed,
         a.currency_code AS auction_currency, e.currency_code AS event_currency, e.high_bid_currency
  FROM fact f
  JOIN public.auction_events_canonical a ON a.vehicle_id = f.vehicle_id
  JOIN public.vehicle_events e ON e.vehicle_id = f.vehicle_id
  WHERE a.source = 'bat' AND a.source_url IN (f.lot, f.lot || '/')
    AND a.canonical_listing_url = f.lot AND a.outcome = 'reserve_not_met'
    AND a.price_kind = 'high_bid_unsold' AND a.high_bid = f.amount
    AND a.winning_bid IS NULL AND a.hammer_price IS NULL AND a.price_basis_conflict IS NULL
    AND date_trunc('second', a.auction_end_date) = a.auction_end_date
    AND a.auction_end_date::date = f.bid_on AND a.auction_end_date < now()
    AND e.source_platform = 'bat' AND e.source_url IN (f.lot, f.lot || '/')
    AND e.event_type = 'auction' AND e.event_status = 'ended' AND e.ended_at = a.auction_end_date
    AND e.duplicate_of_event_id IS NULL AND e.source_suspect IS NULL
    AND e.current_price = f.amount AND (e.high_bid IS NULL OR e.high_bid = f.amount)
    AND e.final_price IS NULL AND e.sold_at IS NULL AND e.hammer_price IS NULL
    AND e.price_basis_conflict IS NULL AND e.price_verification IS NULL AND e.identity_check IS NULL
    AND (e.sale_outcome IS NULL OR e.sale_outcome = 'bid_to')
    AND (e.price_kind IS NULL OR e.price_kind = 'high_bid_unsold')
    -- Reject competing results even if the scalar fact hasn't caught up yet.
    AND NOT EXISTS (
      SELECT FROM public.auction_events_canonical x WHERE x.vehicle_id = f.vehicle_id AND x.id <> a.id
        AND (x.source_url IN (f.lot, f.lot || '/') OR x.auction_end_date >= a.auction_end_date
          OR x.outcome = 'sold' OR x.winning_bid IS NOT NULL)
    )
    AND NOT EXISTS (
      SELECT FROM public.vehicle_events x WHERE x.vehicle_id = f.vehicle_id AND x.id <> e.id
        AND x.duplicate_of_event_id IS NULL AND (x.source_url IN (f.lot, f.lot || '/')
          OR x.ended_at >= e.ended_at OR x.sold_at IS NOT NULL OR x.final_price IS NOT NULL OR x.event_status = 'sold'
          OR x.sale_outcome = 'sold')
    )
), latest AS MATERIALIZED (
  -- Two indexed heads per slash variant, then a single latest clock. Never
  -- search backwards past an error, a changed result or ambiguous custody.
  SELECT s.id, s.fetched_at
  FROM episode e CROSS JOIN LATERAL (VALUES (e.lot), (e.lot || '/')) u(url)
  CROSS JOIN LATERAL (
    SELECT id, fetched_at FROM public.listing_page_snapshots
    WHERE listing_url = u.url ORDER BY fetched_at DESC LIMIT 2
  ) s ORDER BY s.fetched_at DESC FETCH FIRST 1 ROW WITH TIES
), capture AS MATERIALIZED (
  SELECT e.*, s.fetched_at, s.html, s.html_sha256
  FROM episode e JOIN public.listing_page_snapshots s
    ON s.id = (SELECT id FROM latest WHERE (SELECT count(*) FROM latest) = 1)
  WHERE s.platform = 'bat' AND s.fetch_method = 'direct' AND s.success AND s.http_status = 200
    AND s.error_message IS NULL AND s.fetched_at BETWEEN e.closed AND least(now(), e.closed + interval '48 hours')
    AND s.metadata->>'extractor' = 'extract-auction-comments'
    AND s.metadata->>'vehicle_id' = e.vehicle_id::text AND s.metadata->>'auction_event_id' = e.event_id::text
    AND octet_length(s.html) BETWEEN 1 AND 2097152
), page AS MATERIALIZED (
  SELECT vehicle_id, event_id, lot, amount, closed, fetched_at, vehicle_currency, auction_currency,
         event_currency, high_bid_currency, split_part(left(html, 98304), '</head>', 1) AS head,
         split_part(split_part(left(html, 196608), 'id="comments"', 1), '<div class="listing-available">', 2) AS result
  FROM capture c WHERE encode(extensions.digest(html, 'sha256'), 'hex') = html_sha256
    AND strpos(left(html, 98304), '</head>') > 0
    AND array_length(string_to_array(html, '<div class="listing-available">'), 1) = 2
), evidence AS MATERIALIZED (
  -- Only the publisher's Product/Offer and first structured result banner.
  -- No comment, dollar sign, platform default, converted value or vehicle currency can supply the code.
  SELECT p.*, CASE WHEN body IS JSON OBJECT WITH UNIQUE KEYS AND pg_input_is_valid(body, 'jsonb')
                   THEN body::jsonb END AS doc,
    regexp_match(left(result, 512), '^\s*<div class="listing-available-info">\s*<span data-listing-currently="[0-9]+"></span><span class="info-value noborder-tiny">Bid to <strong>([A-Z]{3}) [$]([0-9,]+)</strong> <span class="date date-localize" data-timestamp="([0-9]+)" ') AS banner
  FROM page p CROSS JOIN LATERAL (
    -- Strict two-script BaT template (breadcrumbs then Product). Refuse template drift.
    SELECT split_part(split_part(head, 'type="application/ld+json">', 3), '</script>', 1) AS body
  ) j
  WHERE regexp_count(head, '<script nonce=''[A-Za-z0-9+/=]+'' type="application/ld[+]json">') = 2
    AND array_length(string_to_array(head, 'type="application/ld+json">'), 1) = 3
    AND array_length(string_to_array(head, '<link rel="canonical"'), 1) = 2
    AND strpos(head, '<link rel="canonical" href="' || lot || '/" />') > 0
)
SELECT jsonb_build_object('vehicle_id', vehicle_id, 'source_url', lot, 'auction_event_id', event_id,
         'amount', amount, 'ended_at', closed, 'currency_code', banner[1], 'observed_at', fetched_at,
         'basis', 'bat_reserve_not_met_offer_v1')
FROM evidence
WHERE doc->>'@type' = 'Product' AND doc#>>'{offers,@type}' = 'Offer'
  AND doc#>'{offers,price}' = to_jsonb(amount) AND doc#>>'{offers,priceCurrency}' = banner[1]
  AND NOT EXISTS (SELECT FROM public.bat_listing_currency_v1 b
                  WHERE b.listing_url = lot AND b.currency_code IS DISTINCT FROM banner[1])
  AND banner[1] IN ('USD', 'CAD', 'AUD', 'NZD')
  AND banner[2] = to_char(amount, 'FM999,999,999') AND banner[3] = trunc(extract(epoch FROM closed))::text
  AND banner[1] = coalesce(vehicle_currency, banner[1]) AND banner[1] = coalesce(auction_currency, banner[1])
  AND banner[1] = coalesce(event_currency, banner[1]) AND banner[1] = coalesce(high_bid_currency, banner[1])
$reader$;

REVOKE ALL ON FUNCTION public.ended_bid_currency(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ended_bid_currency(uuid) TO anon, authenticated, service_role;
COMMIT;
