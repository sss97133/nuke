-- An asking price is current while an ad that states it is up.
--
-- vehicle_ask_ads(cars)       the ads of these cars on the sites the live board admits, each with its state (seen, unseen, ended) and the
--                             day behind it. The state is the board's own rule: classified_ask_live_until on the same clocks. A visit
--                             the site refused (metadata.last_check_status 403) is not a sighting.
-- vehicle_ad_ask_claim(car, header)  the header with that state: "Asking" while an ad at that amount is up, "Last ask" when it has ended
--                             or has not been seen for longer than its site's ads last. NULL, so the header stays as it was, when no ad
--                             on file states the amount or when a live ad of the car asks another one.
-- vehicle_profile_read(car)   asks it for a header that is still a plain "Asking" (ad_ask_v1), after the dated form of a Craigslist ad
--                             (craigslist_ask_v2) had its turn.
--
-- Measured 2026-12-31 between 18:00 and 18:17 UTC, as a visitor, on 534 cars drawn at random from the cars with an asking price: 476
-- headers said "Asking". 79 of them have an ad that is up, 344 an ad last seen longer ago than its site's ads last, 13 an ad that has
-- ended, 7 a live ad at another price and 33 no ad on file at that amount.
-- No row is changed. vehicle_price_facts is not changed. Undo: supabase/rollbacks/20261231235957_an_ask_is_current_while_its_ad_is_up_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';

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

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$  -- end_craigslist_ask_v2.
$a$;
  n1 constant text := $a$  -- end_craigslist_ask_v2.
  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
     AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
    relist_change := public.vehicle_ad_ask_claim(p_vehicle_id, relist_head);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_ad_ask_v1.
$a$;
BEGIN
  IF position('ad_ask_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before adding the state of an ask', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
