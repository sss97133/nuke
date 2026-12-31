-- The ad that is up states the car's asking price, and one rule says whether an asking price is current.
--
-- A car's row keeps the price of the ad it was first read from. When the seller posts the car again, the live board shows the new ad and
-- the car's page still quoted the first one, or nothing.
--
-- vehicle_ask_ads(cars)       also returns first_seen (the board's seen_at) and currency.
-- ask_is_up(ad up, as of, held)  the one rule: while an ad that states the price is up, yes; when ads state it and none is up, no; when no
--                             ad on file states it, no once the quote is older than 168 hours (the board's lifetime for a site it has
--                             no measure of), and unknown for a car somebody on Nuke holds, whose word needs no ad.
-- vehicle_price_facts(cars)   live_ad_ask_v1: of the car's ads that are up, the one first seen last (the board's own choice) states the
--                             ask: amount, day, site and link together. Sales and open lots stay first, an ad last seen before the car's
--                             last auction ended does not lead, and a car somebody on Nuke holds keeps that person's price. price_live
--                             answers for asks too: true while the offer is up, false when it is not, null when only the holder can say.
--                             Bids and sales answer as they did.
--                             This reverses one rule on purpose (ebay_ended_item_v1, 20261228202314: "A second item supplies context,
--                             never a replacement price"). The newer ad's price now comes with that ad's own link, site and day.
-- vehicle_ad_ask_claim(car, header)  a header without a price takes the newest ad on file ("Last ask"); a price no ad on file states
--                             is "Last ask" by the same rule.
-- vehicle_profile_read(car)   asks it for headers without a price too.
--
-- Measured 2026-12-31, as a visitor. 534 cars drawn at random from the cars with an asking price: 7 headers quoted another amount than the
-- car's ad that is up, 28 had no price although ads with one are on file (5 of those ads are up), 33 said "Asking" for an amount no ad on
-- file states. 400 cars drawn from the live eBay ads: 41 pages did not show the live ad's price. Two live ads at different prices on one
-- car (20 cars read by eye): the same seller had posted the car again every time, so the newer one is the price.
-- No row is changed. Undo: supabase/rollbacks/20261231235958_a_live_ad_states_the_ask_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';

-- Two more columns need a new function; vehicle_ad_ask_claim and vehicle_price_facts are its readers, both below.
DROP FUNCTION IF EXISTS public.vehicle_ask_ads(uuid[]);
CREATE FUNCTION public.vehicle_ask_ads(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, event_id uuid, site text, url text, amount numeric, state text, checked_at timestamptz, amount_at timestamptz,
  first_seen timestamptz, currency text)
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  SELECT e.vehicle_id, e.id, e.source_platform, e.source_url, e.current_price,
    CASE WHEN c.ended THEN 'ended'
         WHEN public.classified_ask_live_until(c.first_seen, c.sightings, s.live_hours) > now() THEN 'seen' ELSE 'unseen' END,
    CASE WHEN c.ended AND e.ended_at <= now() THEN e.ended_at ELSE w.seen END,
    -- A visit to a Craigslist post says whether it is up, not always what it asks. The other sightings read the amount.
    CASE WHEN NOT c.ended AND (e.source_platform <> 'craigslist' OR e.source_listing_id LIKE 'card:%') THEN w.seen END,
    c.first_seen, CASE WHEN e.currency_code ~ '^[A-Z]{3}$' THEN e.currency_code END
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
'The ads of these cars on the sites of classified_ask_sources: state seen (up, by the live board''s own rule), unseen (last seen longer ago than its site''s ads last) or ended, checked_at (the last sighting, or the end), amount_at (the sighting that read the amount, where the site''s clock says so), first_seen (the board''s seen_at) and the ad''s currency when it states one. As the caller: an ad the caller may not read is not returned.';

CREATE OR REPLACE FUNCTION public.ask_is_up(p_ad_up boolean, p_as_of timestamptz, p_held boolean)
RETURNS boolean
LANGUAGE sql STABLE
AS $function$
  SELECT CASE WHEN p_ad_up IS NOT NULL THEN p_ad_up WHEN p_held THEN NULL ELSE coalesce(p_as_of > now() - interval '168 hours', false) END
$function$;
COMMENT ON FUNCTION public.ask_is_up(boolean, timestamptz, boolean) IS
'Whether an asking price is the offer now. p_ad_up: an ad that states it is up, ads state it and none is up, or null for no such ad on file. Without an ad, a quote stands for 168 hours from p_as_of; for a car somebody on Nuke holds the answer is null.';

CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(p_vehicle_id uuid, p_head jsonb)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  WITH ads AS MATERIALIZED (SELECT * FROM public.vehicle_ask_ads(ARRAY[p_vehicle_id]) a WHERE a.amount > 0),
  car AS MATERIALIZED (
    SELECT v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL AS held,
      (p_head#>>'{price,value}')::numeric AS amount, (p_head#>>'{price,observed_at}')::timestamptz AS as_of
    FROM public.vehicles v WHERE v.id = p_vehicle_id),
  ad AS (
    SELECT a.*, c.amount IS NULL AS blank FROM ads a CROSS JOIN car c
    WHERE CASE WHEN c.amount IS NULL
          -- A header without a price: what was asked last. An ad that is up states the price of the car itself (vehicle_price_facts).
          THEN NOT c.held AND NOT EXISTS (SELECT FROM ads o WHERE o.state = 'seen')
          ELSE a.amount = c.amount END
    ORDER BY a.state = 'seen' DESC, a.checked_at DESC NULLS LAST, a.event_id DESC
    LIMIT 1)
  SELECT jsonb_build_object(
    'priceLabel', CASE WHEN a.blank THEN 'Last ask' || CASE WHEN a.currency IS NULL THEN ' · currency unrecorded' ELSE '' END
                       WHEN a.state = 'seen' THEN p_head->>'priceLabel' ELSE replace(p_head->>'priceLabel', 'Asking', 'Last ask') END,
    'price', CASE WHEN a.blank THEN jsonb_build_object('value', a.amount, 'unit', coalesce(a.currency, ''), 'trust', 0.5, 'observed_at', a.amount_at,
                    'source', jsonb_build_object('kind', 'listing', 'method', 'ask', 'url', a.url, 'label', upper(translate(a.site, '-_', '  '))))
                  ELSE p_head->'price' END
      || CASE WHEN a.amount_at IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('observed_at', a.amount_at) END
      -- The header's own link stays when it opens this ad.
      || CASE WHEN a.blank OR a.url IS NULL
                OR rtrim(replace(a.url, '://www.', '://'), '/') = rtrim(replace(p_head#>>'{price,source,url}', '://www.', '://'), '/')
              THEN '{}'::jsonb
              ELSE jsonb_build_object('source', (p_head#>'{price,source}')
                || jsonb_build_object('url', a.url, 'label', upper(translate(a.site, '-_', '  ')))) END
      || CASE a.state WHEN 'seen' THEN '{}'::jsonb ELSE jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
           'limitation', CASE a.state WHEN 'ended' THEN 'The ad has ended. Sale outcome unknown.'
                                      ELSE 'The ad has not been seen since. Sale outcome unknown.' END)) END,
    'header_form', jsonb_build_object('kind', 'classified_ask', 'method', 'ad_ask_v1', 'vehicle_id', p_vehicle_id, 'event_id', a.event_id,
      'site', a.site, 'url', a.url, 'checked_at', a.checked_at, 'status', a.state))
  FROM ad a
  UNION ALL
  -- No ad on file states the price: it was read once, and nothing says that it is still asked.
  SELECT jsonb_build_object(
    'priceLabel', replace(p_head->>'priceLabel', 'Asking', 'Last ask'),
    'price', (p_head->'price') || jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
      'limitation', 'No ad on file states this price now. Sale outcome unknown.')))
  FROM car c
  WHERE c.amount IS NOT NULL AND public.ask_is_up(NULL, c.as_of, c.held) IS FALSE
    AND NOT EXISTS (SELECT FROM ads a WHERE a.amount = c.amount)
$function$;
COMMENT ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) IS
'What the ads on file say about a header''s asking price: its label, price and header_form (ad_ask_v1). "Last ask" when the ads that state the price are no longer up, and, without a header_form, when no ad on file states it (ask_is_up). A header without a price takes the newest ad that states one, unless an ad is up or somebody on Nuke holds the car. NULL: nothing to add.';

REVOKE ALL ON FUNCTION public.vehicle_ask_ads(uuid[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ask_is_up(boolean, timestamptz, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_ask_ads(uuid[]) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.ask_is_up(boolean, timestamptz, boolean) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_ad_ask_claim(uuid, jsonb) TO anon, authenticated, service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$           v.auction_end_date
    FROM vehicles v
$a$;
  n1 constant text := $a$           v.auction_end_date,
           (v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL) AS held
    FROM vehicles v
$a$;
  o2 constant text := $a$ r.basis, r.auction_end_date
    FROM v_raw r
$a$;
  n2 constant text := $a$ r.basis, r.auction_end_date, r.held
    FROM v_raw r
$a$;
  o3 constant text := $a$  dated AS (
$a$;
  n3 constant text := $a$  -- live_ad_ask_v1. The ads of the cars whose price an ad can state: not sold and no open lot.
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
  o4 constant text := $a$  f AS (
    SELECT v.*, $a$;
  n4 constant text := $a$  own AS (
    SELECT v.*, $a$;
  o5 constant text := $a$    ) previous_item ON true
  )
  SELECT
    f.id,
$a$;
  n5 constant text := $a$    ) previous_item ON true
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
  o6 constant text := $a$    f.f_live,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
$a$;
  n6 constant text := $a$    -- For an ask: whether the offer is up. For a bid: whether the lot is open.
    CASE WHEN f.basis IS NULL AND NOT f.f_live AND f.f_ask_active AND f.f_ask IS NOT NULL THEN f.offer_up ELSE f.f_live END,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
$a$;
  o7 constant text := $a$    -- A second item supplies context, never a replacement price. The
$a$;
  n7 constant text := $a$    -- A second item that is up states its own price, with its own link, in live_ad_ask_v1 below. The
$a$;
BEGIN
  IF position('live_ad_ask_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 OR cardinality(string_to_array(body, o2)) <> 2 OR cardinality(string_to_array(body, o3)) <> 2
     OR cardinality(string_to_array(body, o4)) <> 2 OR cardinality(string_to_array(body, o5)) <> 2 OR cardinality(string_to_array(body, o6)) <> 2
     OR cardinality(string_to_array(body, o7)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before letting a live ad state the ask', target;
  END IF;
  EXECUTE replace(replace(replace(replace(replace(replace(replace(body, o1, n1), o2, n2), o3, n3), o4, n4), o5, n5), o6, n6), o7, n7);
END
$patch$;
COMMENT ON FUNCTION public.vehicle_price_facts(uuid[]) IS
'One price per car with its kind, day, site and link, chosen sold > live bid > active ask > final bid > estimate, and the sold, bid, ask and estimate facts behind it, each with its date and source column. An ad that is up states the ask (vehicle_ask_ads). price_live: for a bid, the lot is open; for an ask, true while the offer is up, false when it is not (what was asked last), null when no ad states it and somebody on Nuke holds the car. Read this instead of canonical_sold_price, price, sold_price, bat_sold_price or winning_bid. Row security applies.';

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
     AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
$a$;
  n1 constant text := $a$  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  -- blank_ask_v1. A header without a price says what was asked last, when an ad on file states it.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
       OR relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
         AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
         AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL) THEN
$a$;
BEGIN
  IF position('blank_ask_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before giving a header without a price its last ask', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('ask-same-on-page-and-board',
  'At least 98 in 100 cars on the live board of asks have the board''s price as the current asking price of their page.',
  -- 300 cars at random. Not counted: an ad written since the board last read it, and a car that has sold or is at auction.
  $q$WITH b AS MATERIALIZED (
  SELECT a.vehicle_id, a.current_price, a.folded_at FROM public.classified_asks_live a
  WHERE a.vehicle_id > gen_random_uuid() AND a.current_price > 0 AND a.live_until > now() + interval '1 hour'
  ORDER BY a.vehicle_id LIMIT 300
), f AS MATERIALIZED (SELECT * FROM public.vehicle_price_facts((SELECT array_agg(b.vehicle_id) FROM b)))
SELECT greatest(0, count(*) FILTER (WHERE f.price_kind IS DISTINCT FROM 'ask' OR f.price_live IS NOT TRUE
    OR f.price_amount IS DISTINCT FROM b.current_price) - count(*) / 50) AS left_n,
  count(*) AS of_n
FROM b JOIN f ON f.vehicle_id = b.vehicle_id
WHERE f.price_kind IS DISTINCT FROM 'sold' AND NOT (f.price_kind = 'bid' AND f.price_live)
  AND NOT EXISTS (SELECT FROM public.vehicle_events e WHERE e.vehicle_id = b.vehicle_id AND e.event_type = 'listing' AND e.updated_at > b.folded_at)$q$,
  'migration 20261231235958_a_live_ad_states_the_ask', 14)
ON CONFLICT (key) DO NOTHING;
COMMIT;
