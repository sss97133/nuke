-- Undo 20261231235958: the car's row states the asking price again, price_live is false for every ask, and a header without a price stays blank.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$           v.auction_end_date,
           (v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL) AS held
    FROM vehicles v
$a$;
  n1 constant text := $a$           v.auction_end_date
    FROM vehicles v
$a$;
  o2 constant text := $a$ r.basis, r.auction_end_date, r.held
    FROM v_raw r
$a$;
  n2 constant text := $a$ r.basis, r.auction_end_date
    FROM v_raw r
$a$;
  o3 constant text := $a$  -- live_ad_ask_v1. The ads of the cars whose price an ad can state: not sold and no open lot.
  ads AS MATERIALIZED (
    SELECT a.* FROM public.vehicle_ask_ads(ARRAY(SELECT r.id FROM v_raw r WHERE r.basis IS NULL
      AND coalesce(r.sale_status, '') NOT IN ('auction_live', 'upcoming'))) a
    WHERE a.amount > 0
  ),
  -- Of the ads that are up, the one first seen last: the live board's own choice.
  live_ad AS MATERIALIZED (
    SELECT DISTINCT ON (a.vehicle_id) a.vehicle_id, a.amount, a.site, a.url, a.checked_at, a.amount_at
    FROM ads a WHERE a.state = 'seen' ORDER BY a.vehicle_id, a.first_seen DESC, a.event_id DESC
  ),
  quoted AS MATERIALIZED (
    SELECT a.vehicle_id, a.amount, bool_or(a.state = 'seen') AS up FROM ads a GROUP BY a.vehicle_id, a.amount
  ),
  dated AS (
$a$;
  n3 constant text := $a$  dated AS (
$a$;
  o4 constant text := $a$  own AS (
    SELECT v.*, $a$;
  n4 constant text := $a$  f AS (
    SELECT v.*, $a$;
  o5 constant text := $a$    ) previous_item ON true
  ),
  -- live_ad_ask_v1. An ad that is up states the ask: its amount, day, site and link together. What the car's row had from an earlier ad
  -- stays on file as what was asked before; it is not the price beside a newer ad. An ad last seen before the car's last auction ended
  -- says nothing about the car after it. A car somebody on Nuke holds keeps that person's own price.
  f AS (
    SELECT o.id, o.is_public, o.is_for_sale, o.basis, o.source_url, o.canonical_platform, o.canonical_outcome, o.asking_price, o.high_bid, o.winning_bid,
      o.auction_end_on, o.nuke_estimate_confidence, o.valuation_calculated_at, o.f_sold_amount, o.f_sold_from, o.f_sold_on, o.f_bid, o.f_bid_from,
      o.f_estimate, o.f_live,
      CASE WHEN x.leads THEN l.amount ELSE o.f_ask END AS f_ask,
      x.leads OR o.f_ask_active AS f_ask_active,
      CASE WHEN x.leads THEN l.amount_at ELSE o.native_ask_at END AS native_ask_at,
      CASE WHEN NOT x.leads THEN o.listing_updated_at END AS listing_updated_at,
      CASE WHEN NOT x.leads THEN o.listing_posted_at END AS listing_posted_at,
      CASE WHEN x.leads THEN l.site ELSE o.native_ask_platform END AS native_ask_platform,
      CASE WHEN x.leads THEN l.url ELSE o.native_ask_url END AS native_ask_url,
      CASE WHEN x.leads THEN 'for_sale' ELSE o.sale_status END AS sale_status,
      CASE WHEN NOT x.leads THEN o.reserve_status END AS reserve_status,
      CASE WHEN NOT x.leads THEN o.auction_outcome END AS auction_outcome,
      CASE WHEN NOT x.leads THEN o.removed_ad END AS removed_ad,
      CASE WHEN x.leads THEN true WHEN o.f_ask_active AND o.f_ask IS NOT NULL AND u.offer_up IS FALSE THEN false ELSE o.current_offer END AS current_offer,
      CASE WHEN x.leads THEN true ELSE u.offer_up END AS offer_up
    FROM own o
    LEFT JOIN live_ad l ON l.vehicle_id = o.id
    LEFT JOIN quoted q ON q.vehicle_id = o.id AND q.amount = o.f_ask
    CROSS JOIN LATERAL (SELECT l.vehicle_id IS NOT NULL AND NOT o.held AND (NOT o.f_ask_active OR l.amount IS DISTINCT FROM o.f_ask)
      AND (o.auction_end_on IS NULL OR o.auction_end_on > current_date
        OR (l.checked_at AT TIME ZONE 'UTC')::date >= o.auction_end_on) AS leads) x
    CROSS JOIN LATERAL (SELECT public.ask_is_up(q.up,
      coalesce(o.native_ask_at, o.listing_updated_at, o.listing_posted_at), o.held) AS offer_up) u
  )
  SELECT
    f.id,
$a$;
  n5 constant text := $a$    ) previous_item ON true
  )
  SELECT
    f.id,
$a$;
  o6 constant text := $a$    -- For an ask: whether the offer is up. For a bid: whether the lot is open.
    CASE WHEN f.basis IS NULL AND NOT f.f_live AND f.f_ask_active AND f.f_ask IS NOT NULL THEN f.offer_up ELSE f.f_live END,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
$a$;
  n6 constant text := $a$    f.f_live,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
$a$;
  o7 constant text := $a$    -- A second item that is up states its own price, with its own link, in live_ad_ask_v1 below. The
$a$;
  n7 constant text := $a$    -- A second item supplies context, never a replacement price. The
$a$;
BEGIN
  IF position('live_ad_ask_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 OR cardinality(string_to_array(body, o2)) <> 2 OR cardinality(string_to_array(body, o3)) <> 2
     OR cardinality(string_to_array(body, o4)) <> 2 OR cardinality(string_to_array(body, o5)) <> 2 OR cardinality(string_to_array(body, o6)) <> 2
     OR cardinality(string_to_array(body, o7)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before taking the live ad out', target;
  END IF;
  EXECUTE replace(replace(replace(replace(replace(replace(replace(body, o1, n1), o2, n2), o3, n3), o4, n4), o5, n5), o6, n6), o7, n7);
END
$undo$;
COMMENT ON FUNCTION public.vehicle_price_facts(uuid[]) IS
'The price facts of each vehicle, kept apart: sold (only when vehicle_sale_basis() says so), ask, bid and Nuke estimate, each with its date and source column; plus one answer (price_kind, price_amount, price_as_of, price_live) chosen sold > live bid > active ask > final bid > estimate. Read this instead of canonical_sold_price, price, sold_price, bat_sold_price or winning_bid. Row security applies. 2026-09-28.';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  -- blank_ask_v1. A header without a price says what was asked last, when an ad on file states it.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
       OR relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
         AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
         AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL) THEN
$a$;
  n1 constant text := $a$  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
     AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
$a$;
BEGIN
  IF position('blank_ask_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before leaving a header without its last ask', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$undo$;

-- The two functions of 20261231235957 as they were.
DROP FUNCTION IF EXISTS public.vehicle_ask_ads(uuid[]);
CREATE OR REPLACE FUNCTION public.vehicle_ask_ads(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, event_id uuid, site text, url text, amount numeric, state text, checked_at timestamptz, amount_at timestamptz)
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  SELECT e.vehicle_id, e.id, e.source_platform, e.source_url, e.current_price,
    CASE WHEN c.ended THEN 'ended'
         WHEN public.classified_ask_live_until(c.first_seen, c.sightings, s.live_hours) > now() THEN 'seen' ELSE 'unseen' END,
    CASE WHEN c.ended AND e.ended_at <= now() THEN e.ended_at ELSE w.seen END,
    -- A visit to a Craigslist post says whether it is up, not always what it asks. The other sightings read the amount.
    CASE WHEN NOT c.ended AND (e.source_platform <> 'craigslist' OR e.source_listing_id LIKE 'card:%') THEN w.seen END
  FROM public.vehicle_events e
  JOIN public.classified_ask_sources s ON s.source_platform = e.source_platform AND s.admitted
  CROSS JOIN LATERAL (SELECT
    coalesce(e.event_status, 'unknown') IN ('ended', 'sold', 'removed') OR e.ended_at IS NOT NULL AS ended,
    public.classified_listing_seen_at(e.extraction_method, e.metadata, e.extracted_at, e.created_at) AS first_seen,
    CASE WHEN coalesce(e.metadata->'last_check_status', '200') = '200' THEN e.metadata
         ELSE e.metadata - ARRAY['last_checked_at', 'source_observed_at'] END AS sightings) c
  -- An ad that would last 0 hours from its last sighting ends at it: the same function gives the day.
  CROSS JOIN LATERAL (SELECT public.classified_ask_live_until(c.first_seen, c.sightings - 'listing_ends_at', 0) AS seen) w
  WHERE e.vehicle_id = ANY (p_vehicle_ids) AND e.event_type = 'listing' AND e.duplicate_of_event_id IS NULL
    AND coalesce(e.metadata->>'price_kind', '') <> 'current_bid' AND e.metadata->>'withdrawn_at' IS NULL
    AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect), 0) = 0
    AND e.price_basis_conflict IS NOT TRUE
$function$;
COMMENT ON FUNCTION public.vehicle_ask_ads(uuid[]) IS
'The ads of these cars on the sites of classified_ask_sources: state seen (up, by the live board''s own rule), unseen (last seen longer ago than its site''s ads last) or ended, checked_at (the last sighting, or the end) and amount_at (the last sighting that read the amount). A refused visit is no sighting.';
CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(p_vehicle_id uuid, p_head jsonb)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  WITH ads AS MATERIALIZED (SELECT * FROM public.vehicle_ask_ads(ARRAY[p_vehicle_id]))
  SELECT jsonb_build_object(
    'priceLabel', CASE a.state WHEN 'seen' THEN p_head->>'priceLabel' ELSE replace(p_head->>'priceLabel', 'Asking', 'Last ask') END,
    'price', (p_head->'price')
      || CASE WHEN a.amount_at IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('observed_at', a.amount_at) END
      -- The header's own link stays when it opens this ad.
      || CASE WHEN a.url IS NULL OR rtrim(replace(a.url, '://www.', '://'), '/') = rtrim(replace(p_head#>>'{price,source,url}', '://www.', '://'), '/')
              THEN '{}'::jsonb
              ELSE jsonb_build_object('source', (p_head#>'{price,source}')
                || jsonb_build_object('url', a.url, 'label', upper(translate(a.site, '-_', '  ')))) END
      || CASE a.state WHEN 'seen' THEN '{}'::jsonb ELSE jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
           'limitation', CASE a.state WHEN 'ended' THEN 'The ad has ended. Sale outcome unknown.'
                                      ELSE 'The ad has not been seen since. Sale outcome unknown.' END)) END,
    'header_form', jsonb_build_object('kind', 'classified_ask', 'method', 'ad_ask_v1', 'vehicle_id', p_vehicle_id, 'event_id', a.event_id,
      'site', a.site, 'url', a.url, 'checked_at', a.checked_at, 'status', a.state))
  FROM ads a
  WHERE a.amount = (p_head#>>'{price,value}')::numeric
    AND (a.state = 'seen' OR NOT EXISTS (SELECT FROM ads o WHERE o.state = 'seen' AND o.amount > 0 AND o.amount <> a.amount))
  ORDER BY a.state = 'seen' DESC, a.checked_at DESC NULLS LAST, a.event_id DESC
  LIMIT 1
$function$;
COMMENT ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) IS
'What the ads on file say about a header''s asking price: its label, price and header_form (ad_ask_v1). "Last ask" when no ad of the car is up. NULL when no ad states the amount, or when a live ad asks another one.';
REVOKE ALL ON FUNCTION public.vehicle_ask_ads(uuid[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_ask_ads(uuid[]) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) TO anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.ask_is_up(boolean, timestamptz, boolean);

UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration it counts was undone (20261231235958_a_live_ad_states_the_ask).'
WHERE key = 'ask-same-on-page-and-board' AND closed_at IS NULL;
COMMIT;
