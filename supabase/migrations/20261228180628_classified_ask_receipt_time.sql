-- Date a matching unchanged quote from an exact Marketplace submission
-- or a native USD eBay search observation with matching price history.
-- The public price reader only uses its existing invoker-visible relations.
-- No data, privilege or job changes. Revert with
-- supabase/rollbacks/20261228180628_classified_ask_receipt_time_down.sql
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
    WHEN '0811b293f7b7e8e201dbbde2b1a6f3af' THEN wanted := '6f47ea9c3728a38b4e3fd8ad2eb34e4b';
    WHEN 'defd33dd98aa5882b72df59743592219' THEN wanted := 'ba2627c1fe9d3b5653c0968bd8dd7ad1';
    WHEN '6f47ea9c3728a38b4e3fd8ad2eb34e4b', 'ba2627c1fe9d3b5653c0968bd8dd7ad1' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  patched := src;
  patched := replace(patched, $prior$changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,$prior$, $next$changed_ask.quoted_at, native_ask.observed_at, opening.recorded_at) AS native_ask_at,$next$);
  patched := replace(patched, $prior$    ) revisit ON true$prior$, $next$    ) revisit ON true
    -- classified_observed_ask_v1: date the same unchanged amount. The time
    -- comes from the observation carrying it, never from a post or a recheck.
    LEFT JOIN LATERAL (
      SELECT o.observed_at AS recorded_at
      FROM (SELECT v.id WHERE v.is_public AND v.basis IS NULL AND v.sale_status='available'
        AND v.canonical_outcome='for_sale' AND v.canonical_platform IN ('ebay','ebay-motors','facebook-marketplace')
        AND v.asking_price BETWEEN 1 AND 99999999 AND v.source_url IS NOT NULL AND v.discovery_url IS NULL
        AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
        AND v.auction_outcome IS NULL AND v.auction_end_date IS NULL AND v.reserve_status IS NULL
        AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
        AND v.sale_date IS NULL AND v.bat_sale_date IS NULL AND v.high_bid IS NULL AND v.winning_bid IS NULL
        AND native_ask.observed_at IS NULL AND changed_ask.amount IS NULL
        AND craigslist.amount IS NULL AND revisit.amount IS NULL OFFSET 0) candidate
      JOIN public.classified_asks_live b ON b.vehicle_id=candidate.id
      -- Keep the lookups keyed to this ad under row security. OFFSET 0 prevents join flattening.
      JOIN LATERAL (
        SELECT x.bat_auction_url, x.created_at, x.deleted_at, x.discovery_source, x.id, x.is_public,
               x.listing_kind, x.merged_into_vehicle_id, x.owner_id, x.platform_source, x.platform_url,
               x.sale_price, x.sale_price_usd, x.uploaded_by, x.user_id
        FROM public.vehicles x
        WHERE x.id=b.vehicle_id
        OFFSET 0
      ) car ON true
      JOIN LATERAL (
        SELECT x.bid_count, x.created_at, x.currency_code, x.current_price, x.duplicate_of_event_id,
               x.ended_at, x.event_status, x.event_type, x.extracted_at, x.extraction_method,
               x.final_price, x.high_bid, x.id, x.identity_check, x.merged_from_vehicle_id, x.metadata,
               x.price_basis_conflict, x.price_kind, x.price_verification, x.sale_outcome, x.sold_at,
               x.source_listing_id, x.source_platform, x.source_suspect, x.source_url, x.vehicle_id
        FROM public.vehicle_events x
        WHERE x.id=b.event_id AND x.vehicle_id=b.vehicle_id AND x.source_platform=b.source_platform
        OFFSET 0
      ) e ON true
      JOIN public.classified_ask_sources src ON src.source_platform=e.source_platform AND src.admitted
      JOIN public.vehicle_observations o ON o.vehicle_id=b.vehicle_id AND o.kind='listing'
        AND o.source_id=src.observation_source_id AND o.source_identifier=e.source_listing_id AND o.source_url=e.source_url
        AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
        AND o.subject_type='vehicle' AND (o.subject_id IS NULL OR o.subject_id=car.id)
        AND o.observed_at<=o.ingested_at AND o.ingested_at<=now() AND public.observation_is_public(o.kind,o.structured_data)
      WHERE car.is_public AND car.deleted_at IS NULL AND car.listing_kind='vehicle' AND car.merged_into_vehicle_id IS NULL
        AND car.user_id IS NULL AND car.owner_id IS NULL AND car.uploaded_by IS NULL
        AND car.sale_price IS NULL AND car.sale_price_usd IS NULL AND car.bat_auction_url IS NULL AND car.platform_url IS NULL
        AND b.live_until>now() AND (b.ends_at IS NULL OR b.ends_at>now())
        AND b.seen_at BETWEEN now()-interval '2160 hours' AND now() AND b.witnessed_at<=now()
        AND b.card->>'url'=e.source_url AND b.card->>'event_id'=e.id::text
        AND b.card->>'vehicle_id'=car.id::text AND b.card->>'source'=e.source_platform
        AND b.current_price=v.asking_price AND b.card->'asking_price'=to_jsonb(v.asking_price)
        AND e.current_price=v.asking_price AND e.event_status='active' AND e.event_type='listing'
        AND e.ended_at IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL AND e.sale_outcome IS NULL
        AND e.extracted_at=e.created_at AND e.created_at<=now() AND e.merged_from_vehicle_id IS NULL
        AND e.identity_check IS NULL AND coalesce(cardinality(e.source_suspect),0)=0
        AND e.duplicate_of_event_id IS NULL AND e.price_verification IS NULL AND e.price_basis_conflict IS NOT TRUE
        AND e.high_bid IS NULL AND coalesce(e.bid_count,0)=0
        AND NOT (e.metadata ?| ARRAY['price_changed_at','price_snapshot_id','price_before','price_original_before','removal','auction_observation_id'])
        AND NOT EXISTS (SELECT FROM public.vehicle_events other WHERE other.vehicle_id=car.id AND other.id<>e.id)
        AND NOT EXISTS (SELECT FROM public.vehicle_observations other WHERE other.vehicle_id=car.id AND other.id<>o.id
          AND other.kind='listing' AND other.is_superseded IS NOT TRUE AND public.observation_is_public(other.kind,other.structured_data))
        AND CASE WHEN e.metadata->>'listing_posted_at' IS NULL THEN true
                 WHEN e.metadata->>'listing_posted_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{3})?Z$'
                  AND pg_input_is_valid(e.metadata->>'listing_posted_at','timestamptz')
                 THEN (e.metadata->>'listing_posted_at')::timestamptz<=o.observed_at END
        AND (
          (e.source_platform='facebook_marketplace' AND v.canonical_platform='facebook-marketplace' AND v.is_for_sale
           AND car.platform_source=e.source_platform AND car.discovery_source=e.source_platform
           AND e.extraction_method='ingest:classified' AND e.metadata->>'source' IN ('ingest','marketplace_listings')
           AND (e.metadata->>'source'='ingest' OR (
             e.metadata->>'marketplace_listing_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
             AND e.metadata->'source_observed_at_is_posted_at'='false'::jsonb))
           AND e.source_listing_id ~ '^[0-9]{9,20}$'
           AND e.source_url='https://www.facebook.com/marketplace/item/'||e.source_listing_id||'/'
           AND v.source_url='https://facebook.com/marketplace/item/'||e.source_listing_id
           AND e.created_at BETWEEN car.created_at AND car.created_at+interval '1 minute'
           AND o.observed_at BETWEEN e.created_at AND e.created_at+interval '1 minute'
           AND b.witnessed_at>=e.created_at AND b.ends_at IS NULL AND b.observation_id IS NULL AND e.bid_count=0
           AND e.currency_code IS NULL AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL
           AND e.metadata->>'currency' IS NULL AND e.metadata->>'price_kind' IS NULL
           AND o.extraction_method='fb_direct_input' AND o.structured_data->'asking_price'=to_jsonb(v.asking_price)
           AND o.extraction_metadata#>>'{raw,item_id}'=e.source_listing_id
           AND o.extraction_metadata#>'{raw,attributes,asking_price}'=to_jsonb(v.asking_price)
           AND o.extraction_metadata#>>'{raw,attributes,raw,asking_price}'=e.current_price::text
           AND o.extraction_metadata#>>'{raw,source_capture,observed_at}'=to_char(o.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
           AND o.observed_at=date_trunc('milliseconds',o.observed_at)
           AND CASE WHEN o.extraction_metadata#>>'{raw,listed_at}' IS NULL THEN true
                    WHEN o.extraction_metadata#>>'{raw,listed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{3})?Z$'
                     AND pg_input_is_valid(o.extraction_metadata#>>'{raw,listed_at}','timestamptz')
                    THEN (o.extraction_metadata#>>'{raw,listed_at}')::timestamptz<=o.observed_at END
           AND NOT EXISTS (SELECT FROM public.vehicle_price_history h WHERE h.vehicle_id=car.id AND h.price_type='asking'))
          OR
          (e.source_platform='ebay_motors' AND v.canonical_platform IN ('ebay','ebay-motors') AND car.platform_source='ebay-motors'
           AND e.extraction_method='extract-ebay-motors:browse-sweep' AND e.metadata->>'source'='ebay-browse-search'
           AND e.source_listing_id ~ '^[0-9]{9,15}$' AND e.source_url='https://www.ebay.com/itm/'||e.source_listing_id
           AND v.source_url IN (e.source_url,'https://ebay.com/itm/'||e.source_listing_id)
           AND e.metadata->>'item_id'='v1|'||e.source_listing_id||'|0'
           AND b.observation_id=o.id AND b.card->>'price_kind'='buy_it_now'
           AND b.witnessed_at>=o.observed_at AND o.observed_at<=e.created_at
           AND (e.metadata->>'listing_ends_at' IS NULL OR e.metadata->>'listing_ends_at'=to_char(b.ends_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
           AND e.currency_code='USD' AND e.metadata->>'currency'='USD'
           AND (e.price_kind IS NULL OR e.price_kind='buy_it_now') AND e.metadata->>'price_kind'='buy_it_now'
           AND e.metadata->>'bid_count' IS NULL AND e.metadata->'buying_options' IN
             ('["FIXED_PRICE"]'::jsonb,'["FIXED_PRICE","BEST_OFFER"]'::jsonb,'["BEST_OFFER","FIXED_PRICE"]'::jsonb)
           AND e.metadata->>'observation_id'=o.id::text AND o.extraction_method='ebay_browse_search_v1'
           AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
           AND e.metadata#>>'{page,capture}'='search_summary' AND e.metadata#>>'{page,identity_conflict}' IS NULL
           AND e.metadata#>>'{page,search_page,snapshot_id}'=e.metadata->>'snapshot_id'
           AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=e.metadata->>'snapshot_id')
           AND o.extraction_metadata#>>'{raw,snapshot_id}'=e.metadata->>'snapshot_id'
           AND o.extraction_metadata#>>'{raw,item_id}'=e.metadata->>'item_id'
           AND o.extraction_metadata#>>'{raw,capture}'='search_summary' AND o.extraction_metadata#>>'{raw,identity_conflict}' IS NULL
           AND o.extraction_metadata#>'{raw,search_page}'=e.metadata#>'{page,search_page}'
           AND jsonb_typeof(o.extraction_metadata#>'{raw,search_page,position}')='number'
           AND o.extraction_metadata#>>'{raw,search_page,position}' ~ '^(0|[1-9][0-9]?|1[0-9]{2})$'
           AND o.extraction_metadata#>'{raw,buying_options}'=e.metadata->'buying_options'
           AND o.extraction_metadata#>'{raw,price}'=jsonb_build_object('amount',v.asking_price,'currency','USD','kind','buy_it_now')
           AND o.extraction_metadata#>'{raw,price_original}'=jsonb_build_object('amount',v.asking_price,'currency','USD','converted',false)
           AND o.extraction_metadata#>'{raw,price_original}'=e.metadata#>'{page,price_original}'
           AND (e.metadata->'price_original' IS NULL OR e.metadata->'price_original'=e.metadata#>'{page,price_original}')
           AND NOT EXISTS (SELECT FROM public.vehicle_events other
             WHERE other.source_url IN (e.source_url,'https://ebay.com/itm/'||e.source_listing_id)
               AND other.source_platform=e.source_platform AND other.vehicle_id IS DISTINCT FROM car.id AND other.duplicate_of_event_id IS NULL
             -- Keep both item URL checks on the existing index under the public row policy.
             OFFSET 0)
           AND EXISTS (SELECT FROM public.vehicle_price_history h WHERE h.vehicle_id=car.id AND h.proof_url=e.source_url
             AND h.source=e.source_platform AND h.price_type='asking' AND h.proof_type='listing' AND h.value=v.asking_price
             AND h.notes='ebay item '||e.source_listing_id AND h.as_of=o.observed_at
             AND h.logged_by IS NULL AND h.is_outlier IS FALSE AND h.is_estimate IS FALSE AND h.is_approximate IS FALSE)
           AND NOT EXISTS (SELECT FROM public.vehicle_price_history h WHERE h.vehicle_id=car.id AND h.price_type='asking'
             AND h.proof_url IN (e.source_url,'https://ebay.com/itm/'||e.source_listing_id) AND h.value IS DISTINCT FROM v.asking_price))
        )
    ) opening ON true$next$);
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
