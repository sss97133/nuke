-- A rechecked Craigslist card or Marketplace ad can change price without a
-- new scalar on the vehicle. Keep the existing source and history untouched.
-- The public price reader only uses its existing invoker-visible relations.
-- No data, privilege or job changes. Revert with
-- supabase/rollbacks/20261228180627_classified_revisit_prices_down.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  patched text;
  wanted text;
  settings jsonb;
  definition text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- Match the production PL/pgSQL reader or its original SQL contract.
  CASE md5(src)
    WHEN 'cd282ced186eff249f140fec8a758280' THEN wanted := '0811b293f7b7e8e201dbbde2b1a6f3af';
    WHEN '2ac8a32df44d24a53e07c96399c4f261' THEN wanted := 'defd33dd98aa5882b72df59743592219';
    WHEN '0811b293f7b7e8e201dbbde2b1a6f3af', 'defd33dd98aa5882b72df59743592219' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  patched := src;
  patched := replace(patched, $prior$coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,$prior$, $next$coalesce(changed_ask.source_url, native_ask.source_url, revisit.source_url) AS native_ask_url,$next$);
  patched := replace(patched, $prior$changed_ask.current_offer AS ebay_offer, craigslist.removed AS removed_ad,$prior$, $next$coalesce(changed_ask.current_offer,revisit.active) AS current_offer,
      (craigslist.removed OR revisit.closed) AS removed_ad,$next$);
  patched := replace(patched, $prior$CASE WHEN craigslist.removed THEN craigslist.amount$prior$, $next$CASE WHEN revisit.active THEN revisit.amount
           WHEN craigslist.removed THEN craigslist.amount$next$);
  patched := replace(patched, $prior$AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE AS f_ask_active$prior$, $next$AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE
        AND revisit.active IS NOT FALSE AS f_ask_active$next$);
  patched := replace(patched, $prior$WHEN f.ebay_offer IS FALSE THEN 'unknown'$prior$, $next$WHEN f.current_offer IS FALSE THEN 'unknown'$next$);
  patched := replace(patched, $prior$    ) craigslist ON true$prior$, $next$    ) craigslist ON true
    -- classified_card_revision_v1: the one public ad that created the car.
    -- A later visit may retain an earlier amount. Never turn its visit clock
    -- into a price date. Only a matching live board row can lead the profile.
    LEFT JOIN LATERAL (
      SELECT e.source_url, e.current_price AS amount, e.event_status='ended' AS closed,
        coalesce(e.ended_at IS NULL AND e.event_status<>'ended'
          AND b.event_id=e.id AND b.source_platform=e.source_platform AND b.observation_id IS NULL
          AND b.card->>'url'=e.source_url AND b.card->>'vehicle_id'=e.vehicle_id::text
          AND b.card->>'source'=e.source_platform AND b.card->>'event_id'=e.id::text
          AND b.current_price=e.current_price AND b.card->'asking_price'=to_jsonb(e.current_price)
          AND b.witnessed_at BETWEEN e.created_at AND clocks.checked
          AND b.live_until>now() AND b.ends_at IS NULL, false) AS active
      FROM (SELECT v.id WHERE v.is_public AND v.is_for_sale AND v.sale_status='available'
        AND v.canonical_platform IN ('craigslist','facebook-marketplace')
        AND v.asking_price BETWEEN 1 AND 99999999 AND v.basis IS NULL
        AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
        AND v.discovery_url IS NULL AND v.auction_outcome IS NULL AND v.reserve_status IS NULL
        AND v.canonical_outcome='for_sale' AND v.auction_end_date IS NULL
        AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
        AND v.sale_date IS NULL AND v.bat_sale_date IS NULL
        AND v.winning_bid IS NULL AND v.high_bid IS NULL
        AND craigslist.amount IS NULL AND changed_ask.amount IS NULL AND native_ask.observed_at IS NULL
        OFFSET 0) candidate
      JOIN public.vehicles car ON car.id=candidate.id
      -- Keep the lookups keyed to this ad under row security. OFFSET 0 prevents join flattening.
      JOIN LATERAL (
        SELECT x.bid_count, x.created_at, x.currency_code, x.current_price, x.duplicate_of_event_id,
               x.ended_at, x.event_status, x.event_type, x.extracted_at, x.extraction_method,
               x.final_price, x.high_bid, x.id, x.identity_check, x.merged_from_vehicle_id, x.metadata,
               x.price_basis_conflict, x.price_kind, x.price_verification, x.sale_outcome, x.sold_at,
               x.source_listing_id, x.source_platform, x.source_suspect, x.source_url, x.vehicle_id
        FROM public.vehicle_events x
        WHERE x.vehicle_id=car.id
        OFFSET 0
      ) e ON true
      JOIN public.classified_ask_sources src ON src.source_platform=e.source_platform AND src.admitted
      LEFT JOIN public.classified_asks_live b ON b.vehicle_id=car.id
      CROSS JOIN LATERAL (SELECT CASE WHEN e.source_platform='craigslist'
           THEN e.metadata->>'last_checked_at' ELSE e.metadata->>'source_sighted_at' END AS stamp) s
      CROSS JOIN LATERAL (SELECT CASE WHEN s.stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
             AND pg_input_is_valid(s.stamp,'timestamptz') THEN s.stamp::timestamptz END AS checked) clocks
      WHERE car.is_public AND car.deleted_at IS NULL AND car.merged_into_vehicle_id IS NULL
        AND car.listing_kind='vehicle' AND car.user_id IS NULL AND car.owner_id IS NULL AND car.uploaded_by IS NULL
        AND car.bat_auction_url IS NULL AND car.platform_url IS NULL AND car.platform_source=e.source_platform
        AND car.sale_price IS NULL AND car.sale_price_usd IS NULL
        AND e.event_type='listing' AND e.duplicate_of_event_id IS NULL AND e.price_basis_conflict IS NOT TRUE
        AND e.price_verification IS NULL AND e.price_kind IS NULL AND e.sale_outcome IS NULL
        AND e.merged_from_vehicle_id IS NULL AND e.source_suspect IS NULL AND e.identity_check IS NULL
        AND e.sold_at IS NULL AND e.final_price IS NULL AND e.high_bid IS NULL AND e.bid_count=0
        AND NOT (e.metadata ?| ARRAY['observation_id','removal','auction_observation_id'])
        AND e.created_at BETWEEN car.created_at AND car.created_at+interval '1 minute'
        AND e.extracted_at=e.created_at AND clocks.checked>e.created_at AND clocks.checked<=now()
        AND e.current_price BETWEEN 1 AND 99999999 AND e.current_price=trunc(e.current_price)
        AND e.currency_code IS NULL AND e.metadata->>'currency' IS NULL
        AND (e.current_price<>v.asking_price OR e.event_status='ended')
        AND (b.vehicle_id IS NULL OR (b.event_id=e.id AND b.card->>'url'=e.source_url))
        AND NOT EXISTS (SELECT FROM public.vehicle_events z WHERE z.vehicle_id=car.id AND z.id<>e.id)
        AND NOT EXISTS (SELECT FROM public.vehicle_price_history h WHERE h.vehicle_id=car.id)
        AND (
          (e.source_platform='craigslist' AND v.canonical_platform='craigslist'
           AND v.source_url IS NULL AND car.discovery_source IS NULL AND e.extraction_method='ingest:craigslist-card'
           AND e.event_status='unknown' AND e.ended_at IS NULL
           AND e.source_url ~ '^https://www[.]craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]{10,40}$'
           AND e.source_listing_id='card:'||split_part(e.source_url,'/',7)
           AND e.metadata->>'source'='craigslist_search_card' AND e.metadata->>'last_checked_via'='craigslist_search_card'
           AND e.metadata->>'card_search_url' ~ '^https://[a-z0-9-]+[.]craigslist[.]org/search/'
           AND nullif(btrim(e.metadata->>'card_title'),'') IS NOT NULL
           AND e.metadata->>'card_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
           AND CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
             AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
             THEN (e.metadata->>'source_observed_at')::timestamptz END <= e.created_at
           AND NOT EXISTS (SELECT FROM public.vehicle_observations o WHERE o.vehicle_id=car.id AND o.kind='listing'
             AND o.is_superseded IS NOT TRUE AND public.observation_is_public(o.kind,o.structured_data)))
          OR
          (e.source_platform='facebook_marketplace' AND v.canonical_platform='facebook-marketplace'
           AND car.discovery_source=e.source_platform AND e.extraction_method='ingest:classified'
           AND e.source_listing_id ~ '^[0-9]{9,20}$'
           AND e.source_url='https://www.facebook.com/marketplace/item/'||e.source_listing_id||'/'
           AND v.source_url='https://facebook.com/marketplace/item/'||e.source_listing_id
           AND e.metadata->>'source'='marketplace_listings'
           AND e.metadata->>'marketplace_listing_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
           AND e.metadata->'source_observed_at_is_posted_at'='false'::jsonb
           AND e.metadata->>'source_observed_at'=s.stamp
           AND CASE WHEN e.metadata->>'listing_posted_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
             AND pg_input_is_valid(e.metadata->>'listing_posted_at','timestamptz')
             THEN (e.metadata->>'listing_posted_at')::timestamptz END <= e.created_at
           -- Withdrawal belongs to the post even when the seller revised its price.
           AND ((e.event_status='active' AND e.ended_at IS NULL) OR
                (e.event_status='ended' AND e.ended_at=clocks.checked))
           AND (SELECT count(*)=1 AND bool_and(coalesce(
             o.source_id=src.observation_source_id AND o.source_identifier=e.source_listing_id
             AND o.source_url=e.source_url AND o.extraction_method='fb_direct_input'
             AND o.subject_type='vehicle' AND (o.subject_id IS NULL OR o.subject_id=car.id)
             AND o.is_superseded IS FALSE AND o.superseded_by IS NULL AND o.ingested_at<=now()
             AND o.observed_at BETWEEN e.created_at AND e.created_at+interval '1 minute' AND o.observed_at<clocks.checked
             AND o.structured_data->'asking_price'=to_jsonb(v.asking_price),false))
             FROM public.vehicle_observations o WHERE o.vehicle_id=car.id AND o.kind='listing'
               AND o.is_superseded IS NOT TRUE AND public.observation_is_public(o.kind,o.structured_data)))
        )
    ) revisit ON true$next$);
  IF md5(patched) IS DISTINCT FROM wanted THEN
    RAISE EXCEPTION 'Incomplete % replacement',target;
  END IF;
  EXECUTE replace(definition,src,patched);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=patched AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings',target;
  END IF;
END
$guard$;
COMMIT;
