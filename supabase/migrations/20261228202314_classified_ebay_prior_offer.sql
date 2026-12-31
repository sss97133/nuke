-- When a prior eBay item was explicitly ended on a revisit, keep its
-- historical amount but do not describe it as a current asking price.
-- A different item on the same vehicle supplies neither a price nor a sale.
-- The public price reader only uses its existing invoker-visible relations.
-- No data, privilege or job changes. Revert with
-- supabase/rollbacks/20261228202314_classified_ebay_prior_offer_down.sql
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
    WHEN '6f47ea9c3728a38b4e3fd8ad2eb34e4b' THEN wanted := 'c03934a0b2995e20565ebd6812946dce';
    WHEN 'ba2627c1fe9d3b5653c0968bd8dd7ad1' THEN wanted := '41e5d92544515e0f7ea5049c0f49140f';
    WHEN 'c03934a0b2995e20565ebd6812946dce', '41e5d92544515e0f7ea5049c0f49140f' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  patched := src;
  patched := replace(patched, $prior$coalesce(changed_ask.current_offer,revisit.active) AS current_offer$prior$, $next$coalesce(changed_ask.current_offer,revisit.active,previous_item.active) AS current_offer$next$);
  patched := replace(patched, $prior$AND revisit.active IS NOT FALSE AS f_ask_active$prior$, $next$AND revisit.active IS NOT FALSE AND previous_item.active IS NOT FALSE AS f_ask_active$next$);
  patched := replace(patched, $prior$    ) opening ON true$prior$, $next$    ) opening ON true
    -- ebay_ended_item_v1: only the original item can retire its offer.
    -- A second item supplies context, never a replacement price. The
    -- scheduled end and the absence of a board row prove no result.
    LEFT JOIN LATERAL (
      SELECT false AS active
      FROM (SELECT v.id, split_part(v.source_url,'/',5) AS item
        WHERE v.is_public AND v.basis IS NULL AND v.sale_status='available'
          AND v.canonical_outcome='for_sale' AND v.canonical_platform='ebay-motors'
          AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$'
          AND v.is_for_sale IS FALSE AND v.asking_price BETWEEN 1 AND 99999999
          AND v.discovery_url IS NULL AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
          AND v.auction_outcome IS NULL AND v.auction_end_date IS NULL AND v.reserve_status IS NULL
          AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
          AND v.sale_date IS NULL AND v.bat_sale_date IS NULL AND v.high_bid IS NULL AND v.winning_bid IS NULL
          AND changed_ask.amount IS NULL AND native_ask.observed_at IS NULL AND opening.recorded_at IS NULL
        OFFSET 0) candidate
      -- Keep the lookups correlated under row security.
      JOIN LATERAL (
        SELECT x.id, x.vehicle_id, x.source_url, x.created_at, x.ended_at, x.metadata
        FROM public.vehicle_events x
        WHERE x.vehicle_id=candidate.id AND x.source_platform='ebay_motors' AND x.event_type='listing'
          AND x.source_listing_id=candidate.item AND x.source_url='https://www.ebay.com/itm/'||candidate.item
          AND x.event_status='ended' AND x.ended_at BETWEEN x.created_at AND now()
          AND x.updated_at=x.ended_at AND date_trunc('milliseconds',x.ended_at)=x.ended_at
          AND x.duplicate_of_event_id IS NULL AND x.merged_from_vehicle_id IS NULL
          AND (x.identity_check IS NULL OR x.identity_check='match') AND coalesce(cardinality(x.source_suspect),0)=0
          AND x.price_basis_conflict IS NOT TRUE AND x.price_verification IS NULL
          AND x.sold_at IS NULL AND x.final_price IS NULL AND x.sale_outcome IS NULL
          AND x.bid_count=0 AND x.high_bid IS NULL AND x.current_price=v.asking_price
          AND x.price_kind IS NULL AND x.currency_code='USD'
        OFFSET 0
      ) e ON true
      JOIN public.classified_ask_sources src ON src.source_platform='ebay_motors' AND src.admitted
      JOIN LATERAL (
        SELECT a.id, a.observed_at, a.extraction_metadata
        FROM public.vehicle_observations a
        WHERE a.vehicle_id=e.vehicle_id AND a.kind='listing'
          AND a.id=CASE WHEN e.metadata->>'observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                        THEN (e.metadata->>'observation_id')::uuid END
          AND a.source_id=src.observation_source_id AND a.subject_type='vehicle'
          AND (a.subject_id IS NULL OR a.subject_id=e.vehicle_id) AND a.superseded_at IS NULL
          AND a.source_identifier=candidate.item AND a.source_url=e.source_url
          AND a.is_superseded IS FALSE AND a.superseded_by IS NULL
          AND public.observation_is_public(a.kind,a.structured_data)
          AND ((a.extraction_method='ebay_browse_api_v1' AND e.metadata->>'source'='ebay-browse-api')
            OR (a.extraction_method='ebay_firecrawl_v1' AND e.metadata->>'source'='ebay-firecrawl'))
          AND isfinite(a.observed_at) AND a.observed_at<=a.ingested_at AND a.ingested_at<e.ended_at
          AND (a.source_snapshot_id IS NULL OR a.source_snapshot_id::text=e.metadata->>'snapshot_id')
        OFFSET 0
      ) o ON true
      WHERE e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND e.metadata->>'currency'='USD' AND e.metadata->>'price_kind'='buy_it_now'
        AND (e.metadata#>'{page,price_original}' IS NULL OR e.metadata#>'{page,price_original}' =
          jsonb_build_object('amount',v.asking_price,'currency','USD','converted',false))
        AND e.metadata->>'item_id'='v1|'||candidate.item||'|0'
        AND e.metadata->'buying_options' IN
          ('["FIXED_PRICE"]'::jsonb,'["FIXED_PRICE","BEST_OFFER"]'::jsonb,'["BEST_OFFER","FIXED_PRICE"]'::jsonb)
        AND e.metadata#>>'{removal,basis}'='revisit'
        AND e.metadata#>'{removal,http_status}' IN ('200'::jsonb,'404'::jsonb)
        AND e.metadata#>>'{removal,observed_at}'=to_char(e.ended_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
        AND e.metadata->>'source_observed_at'=e.metadata#>>'{removal,observed_at}'
        AND e.metadata->>'last_checked_at'=e.metadata#>>'{removal,observed_at}'
        AND e.metadata->>'source_read_at' IS NULL AND e.metadata->>'last_check_status' IS NULL
        AND e.metadata->>'price_changed_at' IS NULL AND e.metadata->>'price_before' IS NULL
        AND e.metadata->>'price_snapshot_id' IS NULL AND e.metadata->>'bid_count' IS NULL
        AND e.metadata->>'auction_observation_id' IS NULL AND e.metadata#>>'{page,identity_conflict}' IS NULL
        AND o.extraction_metadata#>>'{raw,identity_conflict}' IS NULL
        AND o.extraction_metadata#>>'{raw,snapshot_id}'=e.metadata->>'snapshot_id'
        AND o.extraction_metadata#>>'{raw,item_id}'=e.metadata->>'item_id'
        AND o.extraction_metadata#>'{raw,buying_options}'=e.metadata->'buying_options'
        AND o.extraction_metadata#>'{raw,price}' @> jsonb_build_object(
          'currency','USD','kind','buy_it_now','amount',v.asking_price)
        AND EXISTS (SELECT FROM public.vehicles car
          WHERE car.id=e.vehicle_id AND car.is_public AND car.deleted_at IS NULL AND car.merged_into_vehicle_id IS NULL
            AND car.listing_kind='vehicle' AND car.listing_url=v.source_url AND car.platform_source='ebay-motors'
            AND car.user_id IS NULL AND car.owner_id IS NULL AND car.uploaded_by IS NULL
            AND car.bat_auction_url IS NULL AND car.discovery_source IS NULL AND car.platform_url IS NULL
            AND car.sale_price IS NULL AND car.sale_price_usd IS NULL
            AND car.created_at BETWEEN e.created_at-interval '60 seconds' AND e.created_at OFFSET 0)
        AND EXISTS (SELECT FROM public.vehicle_price_history h
          WHERE h.vehicle_id=e.vehicle_id AND h.price_type='asking' AND h.proof_type='listing'
            AND h.proof_url=e.source_url AND h.source='ebay_motors' AND h.notes='ebay item '||candidate.item
            AND h.value=v.asking_price AND h.as_of=o.observed_at AND h.logged_by IS NULL
            AND h.is_approximate IS FALSE AND h.is_estimate IS FALSE AND h.is_outlier IS FALSE OFFSET 0)
        AND EXISTS (SELECT FROM public.vehicle_events later
          WHERE later.vehicle_id=e.vehicle_id AND later.source_platform='ebay_motors' AND later.event_type='listing'
            AND later.source_listing_id<>candidate.item AND later.source_listing_id ~ '^[0-9]{9,15}$'
            AND later.source_url='https://www.ebay.com/itm/'||later.source_listing_id
            AND later.duplicate_of_event_id IS NULL AND later.created_at>e.created_at AND later.created_at<=now() OFFSET 0)
        AND NOT EXISTS (SELECT FROM public.classified_asks_live b
          WHERE b.vehicle_id=e.vehicle_id AND (b.event_id=e.id OR b.card->>'url' IN
            (e.source_url,'https://ebay.com/itm/'||candidate.item)) OFFSET 0)
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_platform='ebay_motors' AND other.id<>e.id AND other.duplicate_of_event_id IS NULL
            AND other.source_url IN (e.source_url,'https://ebay.com/itm/'||candidate.item) OFFSET 0)
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.vehicle_id=e.vehicle_id AND other.source_platform='ebay_motors' AND other.id<>e.id
            AND other.source_listing_id=candidate.item AND other.duplicate_of_event_id IS NULL OFFSET 0)
        AND NOT EXISTS (SELECT FROM public.vehicle_price_history h
          WHERE h.vehicle_id=e.vehicle_id AND h.price_type='asking'
            AND h.proof_url IN (e.source_url,'https://ebay.com/itm/'||candidate.item)
            AND (h.value IS DISTINCT FROM v.asking_price OR h.as_of IS NULL OR h.as_of>=e.ended_at) OFFSET 0)
        AND NOT EXISTS (SELECT FROM public.vehicle_observations other
          WHERE other.vehicle_id=e.vehicle_id AND other.id<>o.id AND other.kind='listing'
            AND other.is_superseded IS NOT TRUE AND public.observation_is_public(other.kind,other.structured_data)
            AND (other.source_identifier=candidate.item OR other.source_url IN (e.source_url,'https://ebay.com/itm/'||candidate.item))
            AND (other.observed_at IS NULL OR other.observed_at>o.observed_at OR other.ingested_at IS NULL
              OR other.ingested_at>=e.ended_at OR other.extraction_method IS DISTINCT FROM 'ebay_browse_search_v1'
              OR other.source_url IS DISTINCT FROM e.source_url OR other.source_identifier IS DISTINCT FROM candidate.item
              OR other.extraction_metadata#>>'{raw,item_id}' IS DISTINCT FROM e.metadata->>'item_id'
              OR (other.extraction_metadata#>'{raw,price}' @> jsonb_build_object(
                'currency','USD','kind','buy_it_now','amount',v.asking_price)) IS NOT TRUE) OFFSET 0)
      LIMIT 1
    ) previous_item ON true$next$);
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
