-- vehicle_price_facts(): the six ad sections are planned only for a car they can apply to.
--
-- Measured on production, 2027-01-01: planning the function took 237 ms and 70 MB; without its six ad sections 8 ms and 6 MB. Running it
-- takes about 10 ms. A saved plan does not last on an API connection, so most car pages paid the planning. It was also called 222,532 times
-- on its own since 2026-12-30, 67 ms on average.
--
-- The sections (dealer pages, two for eBay, Craigslist, a later visit, the opening price) move word for word into
-- vehicle_price_ad_quotes(), one statement each. PL/pgSQL plans a statement when it is first reached, and each stands behind the
-- conditions on the car that it already had, so no answer changes. Columns, language and permissions of vehicle_price_facts() stay.
-- Undo: supabase/rollbacks/20270101174341_price_facts_read_ad_sections_on_demand_down.sql. Contract: supabase/sql/test_price_facts_ad_sections.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure) <> '4e73c8cb6ccee2d175a8c10a0d34a823'
     AND to_regprocedure('public.vehicle_price_ad_quotes(uuid,text,text,numeric)') IS NULL THEN
    RAISE EXCEPTION 'vehicle_price_facts is not the text read on 2027-01-01; carry its change over first' USING ERRCODE = '55000';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.vehicle_price_ad_quotes(p_vehicle_id uuid, p_basis text, p_source_url text, p_sale_price numeric)
 RETURNS TABLE(native_ask_observed_at timestamptz, native_ask_platform text, native_ask_source_url text, changed_ask_amount numeric, changed_ask_current_offer boolean, changed_ask_quoted_at timestamptz, changed_ask_source_url text, craigslist_amount numeric, craigslist_received_at timestamptz, craigslist_removed boolean, revisit_active boolean, revisit_amount numeric, revisit_closed boolean, revisit_quoted_at timestamptz, revisit_source_url text, opening_recorded_at timestamptz, previous_item_active boolean)
 LANGUAGE plpgsql
 STABLE ROWS 1
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
-- house-ok: each section reads the receipt format of the one site it is about, as vehicle_price_facts did; the text moved unchanged.
-- v is the car as vehicle_price_facts sees it. A section reads it as it read that function's own v.
DECLARE v record;
BEGIN
  SELECT c.id, c.asking_price, c.auction_end_date, c.auction_outcome, c.bat_sale_date, c.bat_sold_price, c.canonical_outcome, c.canonical_platform, c.deleted_at, c.discovery_url, c.high_bid, c.is_for_sale, c.is_public, c.listing_posted_at, c.listing_updated_at, c.reserve_status, c.sale_date, c.sale_status, c.sold_price, c.winning_bid,
         p_basis AS basis, p_source_url AS source_url, p_sale_price AS sale_price
    INTO v FROM public.vehicles c WHERE c.id = p_vehicle_id AND c.deleted_at IS NULL;
  IF NOT FOUND THEN RETURN; END IF;

  -- native_listing_price_clock_v1: bind an existing scalar to its own retained
  -- seller quote. Amounts and sold/bid/estimate priority remain unchanged.
  IF v.asking_price IS NOT NULL
     AND v.source_url ~ '^https?://(www[.])?(gatewayclassiccars|streetsideclassics|grautogallery)[.]com/' THEN
    SELECT s.observed_at, s.platform, s.source_url
      INTO native_ask_observed_at, native_ask_platform, native_ask_source_url
      FROM (
      SELECT o.observed_at, o.source_url,
             CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'gateway_classics'
                  ELSE o.structured_data->>'platform' END AS platform
      FROM public.vehicle_observations o
      WHERE o.vehicle_id=v.id AND o.kind='listing' AND o.is_superseded=false
        AND o.extraction_method IN ('gateway_jsonld_v1','dealer_microdata_v1','dealer_microdata_v2')
        AND o.structured_data->>'source_claims_only'='true'
        AND o.structured_data->>'price_currency'='USD'
        AND jsonb_typeof(o.structured_data->'asking_price')='number'
        AND (o.structured_data->>'asking_price')::numeric=v.asking_price
        AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
        AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
        AND regexp_replace(rtrim(o.source_url,'/'),'^https?://(www[.])?','')=
            regexp_replace(rtrim(v.source_url,'/'),'^https?://(www[.])?','')
      ORDER BY o.observed_at DESC NULLS LAST,o.ingested_at DESC LIMIT 1
    ) s;
  END IF;

  -- ebay_same_item_ask_v1. The item receipt must explain the old scalar.
  -- The episode must also carry a later, independently logged, fixed USD price.
  -- This uses only existing invoker-visible relations. Raw snapshots stay private.
  IF v.is_public AND v.basis IS NULL AND v.sale_status IN ('available','for_sale') AND v.asking_price > 0
     AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$' THEN
    SELECT s.amount, s.current_offer, s.quoted_at, s.source_url
      INTO changed_ask_amount, changed_ask_current_offer, changed_ask_quoted_at, changed_ask_source_url
      FROM (
      SELECT e.current_price AS amount, h.as_of AS quoted_at, e.source_url,
             -- A missing or stale board row must not revive the initial quote.
             coalesce(a.event_id = e.id AND a.source_platform = e.source_platform
               AND a.current_price = e.current_price AND a.observation_id = o.id
               AND a.card->>'url' = e.source_url AND a.card->>'price_kind' = 'buy_it_now'
               AND a.witnessed_at BETWEEN h.as_of AND now()
               AND e.metadata->>'last_checked_at' = to_char(a.witnessed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
               AND a.live_until > now() AND (a.ends_at IS NULL OR a.ends_at > now())
               AND (e.metadata->>'listing_ends_at' IS NULL OR
                 e.metadata->>'listing_ends_at' = to_char(a.ends_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
               AND e.event_status = 'active' AND e.ended_at IS NULL, false) AS current_offer
      FROM public.vehicle_events e
      JOIN public.vehicle_price_history h ON h.vehicle_id = e.vehicle_id
        AND h.proof_url = e.source_url AND h.source = e.source_platform
        AND h.price_type = 'asking' AND h.proof_type = 'listing' AND h.value = e.current_price
        AND h.logged_by IS NULL AND h.is_outlier IS FALSE AND h.is_estimate IS FALSE AND h.is_approximate IS FALSE
        AND h.as_of <= now()
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id
        AND o.id = CASE WHEN e.metadata->>'observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                        THEN (e.metadata->>'observation_id')::uuid END
        AND o.source_url = e.source_url AND o.kind = 'listing' AND o.is_superseded IS FALSE
        AND o.observed_at < h.as_of
        AND (o.extraction_method = 'ebay_browse_api_v1' OR (
          -- The first quote may have arrived in a search result. Bind that exact
          -- item and position to both records, independently of the change page.
          o.extraction_method = 'ebay_browse_search_v1'
          AND o.source_identifier = e.source_listing_id AND o.superseded_by IS NULL
          AND e.metadata->>'source' = 'ebay-browse-search'
          AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND e.metadata->>'snapshot_id' <> e.metadata->>'price_snapshot_id'
          AND e.metadata#>>'{page,capture}' = 'search_summary'
          AND e.metadata#>>'{page,identity_conflict}' IS NULL
          AND e.metadata#>>'{page,search_page,snapshot_id}' = e.metadata->>'snapshot_id'
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text = e.metadata->>'snapshot_id')
          AND o.extraction_metadata#>>'{raw,snapshot_id}' = e.metadata->>'snapshot_id'
          AND o.extraction_metadata#>>'{raw,item_id}' = e.metadata->>'item_id'
          AND o.extraction_metadata#>>'{raw,capture}' = 'search_summary'
          AND o.extraction_metadata#>>'{raw,identity_conflict}' IS NULL
          AND o.extraction_metadata#>'{raw,search_page}' = e.metadata#>'{page,search_page}'
          AND jsonb_typeof(o.extraction_metadata#>'{raw,search_page,position}') = 'number'
          AND o.extraction_metadata#>>'{raw,search_page,position}' ~ '^(0|[1-9][0-9]?|1[0-9]{2})$'
          AND o.extraction_metadata#>'{raw,buying_options}' IN
              ('["FIXED_PRICE"]'::jsonb, '["FIXED_PRICE","BEST_OFFER"]'::jsonb, '["BEST_OFFER","FIXED_PRICE"]'::jsonb)
          AND o.extraction_metadata#>'{raw,price}' @> jsonb_build_object(
            'amount',v.asking_price,'currency','USD','kind','buy_it_now')
          AND o.extraction_metadata#>'{raw,price_original}' = e.metadata#>'{page,price_original}'
          AND o.extraction_metadata#>'{raw,price_original}' = jsonb_build_object(
            'amount',v.asking_price,'currency','USD','converted',false)
        ))
      LEFT JOIN public.classified_asks_live a ON a.vehicle_id = e.vehicle_id
      WHERE e.current_price <> v.asking_price
        AND (v.listing_updated_at IS NULL OR v.listing_updated_at < h.as_of)
        AND (v.listing_posted_at IS NULL OR v.listing_posted_at < h.as_of)
        AND e.vehicle_id = v.id AND e.source_platform = 'ebay_motors' AND e.event_type = 'listing'
        AND e.source_listing_id = split_part(v.source_url,'/',5)
        AND e.source_url = 'https://www.ebay.com/itm/' || e.source_listing_id
        AND e.metadata->>'item_id' = 'v1|' || e.source_listing_id || '|0'
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL
          -- Keep the two URL probes correlated under the public row policy.
          OFFSET 0)
        AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect),0)=0
        AND e.duplicate_of_event_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL
        AND e.currency_code = 'USD' AND e.current_price > 0 AND e.current_price < 'Infinity'::numeric
        AND e.metadata->>'currency' = 'USD'
        AND e.metadata->'price_original' @> jsonb_build_object('amount', e.current_price, 'currency', 'USD', 'converted', false)
        AND e.metadata->>'price_kind' = 'buy_it_now' AND (e.price_kind IS NULL OR e.price_kind = 'buy_it_now')
        AND e.metadata->'buying_options' IN ('["FIXED_PRICE"]'::jsonb, '["FIXED_PRICE","BEST_OFFER"]'::jsonb, '["BEST_OFFER","FIXED_PRICE"]'::jsonb)
        AND coalesce(e.bid_count, 0) = 0 AND e.metadata->>'bid_count' IS NULL AND e.metadata->>'auction_observation_id' IS NULL
        AND e.metadata->>'price_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND h.notes = 'ebay item ' || e.source_listing_id || ' search page ' || (e.metadata->>'price_snapshot_id')
        AND e.metadata->>'price_changed_at' = to_char(h.as_of AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
        -- An unchanged getItem revisit may advance the read clock while retaining
        -- the exact earlier change receipt. It cannot reset the quote date.
        AND (e.metadata->>'source_observed_at' = e.metadata->>'price_changed_at' OR
          (e.metadata->>'last_checked_via' = 'ebay_browse_getItem'
           AND e.metadata->>'source_observed_at' = e.metadata->>'last_checked_at'
           AND e.metadata->>'source_observed_at' > e.metadata->>'price_changed_at'))
        AND EXISTS (
          SELECT FROM public.vehicle_price_history orig
          WHERE orig.vehicle_id = v.id AND orig.proof_url = e.source_url AND orig.source = e.source_platform
            AND orig.price_type = 'asking' AND orig.proof_type = 'listing' AND orig.value = v.asking_price
            AND (o.extraction_method <> 'ebay_browse_search_v1' OR orig.notes = 'ebay item ' || e.source_listing_id)
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE
            AND orig.is_estimate IS FALSE AND orig.is_approximate IS FALSE)
        AND NOT EXISTS (
          SELECT FROM public.vehicle_price_history later
          WHERE later.vehicle_id = v.id AND later.proof_url = e.source_url AND later.source = e.source_platform
            AND later.price_type = 'asking' AND later.as_of >= h.as_of AND later.value IS DISTINCT FROM h.value)
      LIMIT 1
    ) s;
  END IF;

  -- craigslist_ask_v2. Only plan the keyed receipt read for a Craigslist
  -- candidate. Keep a removed post's last ask out of the active headline.
  IF v.canonical_platform='craigslist' AND v.is_public AND v.basis IS NULL AND v.is_for_sale
     AND v.asking_price>0 AND v.sale_status IN ('available','for_sale')
     AND v.source_url ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$' THEN
    SELECT s.amount, s.received_at, s.removed
      INTO craigslist_amount, craigslist_received_at, craigslist_removed
      FROM (
      SELECT receipt.* FROM (
        SELECT v.id AS car OFFSET 0
      ) requested
      CROSS JOIN LATERAL (
      WITH ad AS MATERIALIZED (
        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
          e.metadata->>'snapshot_id' opening_page,e.created_at landed,
          CASE WHEN NOT (e.metadata ?| ARRAY['last_checked_at','last_check_status'])
                 AND isfinite(e.created_at) AND e.created_at<=now()
               THEN e.created_at END AS first_landing,
          e.metadata->>'source_observed_at' source_clock,
          e.event_status status,e.ended_at,e.metadata->>'observation_id' report,
          e.metadata->'removal' gone,src.observation_source_id publisher,
          -- The removal sweep also advances the source and board clocks for
          -- a 403. Only show a later sighting for a successful revisit.
          e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND (NOT (e.metadata?'last_check_status') OR e.metadata->'last_check_status'='200'::jsonb) successful_check,
          CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
                 AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
               THEN (e.metadata->>'source_observed_at')::timestamptz END checked
        FROM public.vehicles v
        JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_platform='craigslist' AND e.event_type='listing'
        JOIN public.classified_ask_sources src ON src.source_platform=e.source_platform AND src.admitted
        WHERE v.id=requested.car AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
          AND v.canonical_platform='craigslist' AND v.is_for_sale AND v.sale_status IN ('available','for_sale')
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.sale_price IS NULL AND v.sold_price IS NULL
          AND v.high_bid IS NULL AND v.winning_bid IS NULL AND v.auction_outcome IS NULL
          AND v.listing_url=replace(e.source_url,'https://www.','https://')
          AND v.asking_price=e.current_price AND e.current_price>0
          AND e.source_listing_id ~ '^[0-9]{6,24}$' AND e.source_url ~ '^https://www[.]craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
          AND e.metadata->>'source'='ingest' AND e.metadata->>'withdrawn_at' IS NULL
          AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND e.event_status IN ('active','ended') AND e.duplicate_of_event_id IS NULL
          AND e.merged_from_vehicle_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL AND e.high_bid IS NULL
          -- ad_currency_v1. A currency the ad states is its unit, not a reason to pass it over.
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND coalesce(e.bid_count,0)=0
          AND e.identity_check IS NULL AND e.source_suspect IS NULL AND e.price_basis_conflict IS NOT TRUE
          AND e.price_verification IS NULL
          AND (e.event_status='active' OR (
            e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,observed_at}'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,basis}'='revisit'
            AND e.metadata#>'{removal,http_status}' IN ('404'::jsonb,'410'::jsonb)
            AND e.metadata#>>'{removal,snapshot_id}' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND e.metadata#>>'{removal,snapshot_id}'<>e.metadata->>'snapshot_id'
            AND NOT EXISTS (SELECT FROM public.vehicle_events z WHERE z.vehicle_id=v.id AND z.id<>e.id
                  AND z.duplicate_of_event_id IS NULL)))
          AND (e.event_status<>'active' OR (e.ended_at IS NULL AND NOT (e.metadata?'removal')))
      ),
      -- Compare only literal amounts from this post. A similar car, a seller
      -- edit time and a second URL with the same number never supply a quote.
      reports AS MATERIALIZED (
        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount,
          -- The ingest writes the captured amount before creating the listing.
          -- Only the opening page of this post can explain that gap.
          o.observed_at=a.checked AND o.ingested_at BETWEEN o.observed_at AND a.first_landing
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,observed_at}'=a.source_clock
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page) AS opening_receipt,
          -- An unchanged event may be rechecked before the board advances.
          -- Only keep a directly dated capture for this exact post and price.
          o.ingested_at BETWEEN o.observed_at AND a.landed
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page)
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END AS detail_receipt,
          -- An older capture can fill the gap between the last detail ingest
          -- and a removal. Require the price-only writer's own dated citation.
          o.structured_data=jsonb_build_object('listing_asking_price',o.structured_data->'listing_asking_price')
          AND o.source_snapshot_id::text NOT IN (a.opening_page,a.gone->>'snapshot_id')
          AND o.extraction_metadata#>>'{raw,basis}'='retained_craigslist_ask_v1'
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=o.source_snapshot_id::text
          AND o.extraction_metadata#>>'{raw,source_capture,html_sha256}' ~ '^[0-9a-f]{64}$'
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END
          AND o.citation_excerpt=CASE WHEN o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
            THEN '$'||to_char((o.structured_data->>'listing_asking_price')::bigint,'FM999,999,990') END AS cited
        FROM ad a JOIN public.vehicle_observations o ON o.vehicle_id=a.car AND o.source_id=a.publisher
        WHERE o.kind='listing' AND o.source_identifier=a.post AND o.source_url=a.url
          AND o.extraction_method='html_parse' AND o.subject_type='vehicle' AND (o.subject_id IS NULL OR o.subject_id=a.car)
          AND coalesce(o.structured_data->>'subject_type','vehicle')='vehicle'
          AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
          AND o.ingested_at<=now() AND isfinite(o.observed_at) AND o.observed_at<=now()
          AND public.observation_is_public(o.kind,o.structured_data)
          AND jsonb_typeof(o.structured_data->'listing_asking_price')='number'
          AND o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
      ),
      anchored AS MATERIALIZED (
        SELECT a.*,r.id original,r.observed_at first_at,
          -- Do not present an unconfirmed revisit as the board's check time.
          a.successful_check AND q.witnessed_at=a.checked AS revisit_ok
        FROM ad a JOIN reports r ON r.appearance=a.appearance AND r.id::text=a.report
        LEFT JOIN public.classified_asks_live q ON q.vehicle_id=a.car
        WHERE (SELECT count(*) FROM ad)=1 AND r.amount=to_jsonb(a.amount) AND isfinite(a.checked)
          AND r.observed_at<=a.checked AND a.checked<=now()
          AND ((a.status='active' AND q.source_platform='craigslist' AND q.event_id=a.appearance
               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount
               AND (q.witnessed_at=a.checked OR (
                 -- Reuse the price receipt only for the same live board row.
                 -- A later visit cannot extend its lifetime. A failed visit,
                 -- a different event or price, or an expired receipt cannot qualify here.
                 a.successful_check AND r.detail_receipt AND isfinite(a.landed)
                 AND q.seen_at=a.landed AND q.ends_at IS NULL
                 AND q.witnessed_at>=q.seen_at AND q.witnessed_at<=q.folded_at
                 AND q.folded_at<a.checked AND isfinite(q.live_until)
                 AND CASE WHEN isfinite(q.live_until) AND isfinite(q.witnessed_at)
                     THEN q.live_until-q.witnessed_at>now()-r.observed_at END
               ) OR (
                 -- On first publication only, the board can have selected the
                 -- event insertion time. Keep the earlier receipt as the sole
                 -- source clock and give it no extra lifetime for that delay.
                 r.opening_receipt AND a.first_landing>a.checked
                 AND q.seen_at=a.first_landing AND q.witnessed_at=a.first_landing
                 AND CASE WHEN isfinite(q.live_until)
                     THEN q.live_until-a.first_landing>now()-a.checked END)))
            OR (a.status='ended' AND q.vehicle_id IS NULL AND a.ended_at=a.checked AND r.observed_at<a.ended_at))
      ),
      matched AS (
        SELECT a.*,r.id observation,r.observed_at,r.amount quote
        FROM anchored a JOIN reports r ON r.appearance=a.appearance
        WHERE (r.id=a.original OR (a.status='ended' AND r.cited AND r.observed_at>a.first_at AND r.observed_at<a.ended_at))
          AND NOT EXISTS (SELECT FROM reports later WHERE later.id<>r.id AND later.observed_at>=r.observed_at)
      )
      SELECT (SELECT status='ended' FROM anchored) AS removed,
        (SELECT (quote#>>'{}')::numeric FROM matched) AS amount,
        (SELECT observed_at FROM matched) AS received_at
      ) receipt
    ) s;
  END IF;

  -- classified_card_revision_v1: the one public ad that created the car.
  -- A later visit may retain an earlier amount. Never turn its visit clock
  -- into a price date. Only a matching live board row can lead the profile.
  IF v.is_public AND v.is_for_sale AND v.sale_status='available'
        AND v.canonical_platform IN ('craigslist','facebook-marketplace')
        AND v.asking_price BETWEEN 1 AND 99999999 AND v.basis IS NULL
        AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
        AND v.discovery_url IS NULL AND v.auction_outcome IS NULL AND v.reserve_status IS NULL
        AND v.canonical_outcome='for_sale' AND v.auction_end_date IS NULL
        AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
        AND v.sale_date IS NULL AND v.bat_sale_date IS NULL
        AND v.winning_bid IS NULL AND v.high_bid IS NULL
        AND craigslist_amount IS NULL AND changed_ask_amount IS NULL AND native_ask_observed_at IS NULL THEN
    SELECT s.active, s.amount, s.closed, s.quoted_at, s.source_url
      INTO revisit_active, revisit_amount, revisit_closed, revisit_quoted_at, revisit_source_url
      FROM (
      SELECT e.source_url, e.current_price AS amount, e.event_status='ended' AS closed,
        board.active,
        -- craigslist_card_source_v1: only the opening event still bound to its
        -- own capture dates this price. A later check can carry a price forward.
        CASE WHEN e.source_platform='craigslist' AND e.current_price=v.asking_price
               AND e.metadata->>'source_observed_at'=s.stamp THEN clocks.checked END AS quoted_at
      FROM (SELECT v.id OFFSET 0) candidate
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
      CROSS JOIN LATERAL (SELECT CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
             AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
             THEN (e.metadata->>'source_observed_at')::timestamptz END AS first_seen) origin
      -- A search page can be captured before the event is written. Its first
      -- board witness is the event creation time. Keep the old window on visits.
      CROSS JOIN LATERAL (SELECT
        coalesce(e.ended_at IS NULL AND e.event_status<>'ended'
          AND b.event_id=e.id AND b.source_platform=e.source_platform AND b.observation_id IS NULL
          AND b.card->>'url'=e.source_url AND b.card->>'vehicle_id'=e.vehicle_id::text
          AND b.card->>'source'=e.source_platform AND b.card->>'event_id'=e.id::text
          AND b.current_price=e.current_price AND b.card->'asking_price'=to_jsonb(e.current_price)
          AND b.witnessed_at BETWEEN e.created_at AND greatest(e.created_at,clocks.checked)
          AND b.live_until>now() AND b.ends_at IS NULL, false) AS active) board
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
        AND e.extracted_at=e.created_at AND clocks.checked<=now()
        AND e.current_price BETWEEN 1 AND 99999999 AND e.current_price=trunc(e.current_price)
        -- ad_currency_v1. The same for a card or an ad seen again.
        AND ((clocks.checked>e.created_at AND (e.current_price<>v.asking_price OR e.event_status='ended'))
          OR (e.source_platform='craigslist' AND e.current_price=v.asking_price AND board.active
              AND (clocks.checked>e.created_at OR e.metadata->>'source_observed_at'=s.stamp)
              AND origin.first_seen<=car.created_at
              AND NOT (e.metadata ?| ARRAY['episode_supersessions','clock_locked_by_supersession'])
              AND (NOT (e.metadata ? 'source_observed_at_is_posted_at')
                   OR e.metadata->'source_observed_at_is_posted_at'='false'::jsonb)
              -- The same identifier may appear under a different URL and a
              -- detail page may have a numeric key. Check both indexes.
              -- Detail posts can change both their URL text and their event
              -- key. Reject the shared code while another vehicle shows it.
              AND NOT EXISTS (
                SELECT FROM public.classified_asks_live peer
                WHERE peer.source_platform='craigslist'
                  AND split_part(peer.card->>'url','/',7)=split_part(e.source_url,'/',7)
                  AND peer.vehicle_id<>e.vehicle_id AND peer.live_until>now()
                OFFSET 0)
              AND NOT EXISTS (
                SELECT FROM public.vehicle_events other
                WHERE other.source_listing_id=e.source_listing_id AND other.source_platform=e.source_platform
                  AND other.vehicle_id IS DISTINCT FROM e.vehicle_id AND other.duplicate_of_event_id IS NULL
                OFFSET 0)
              AND NOT EXISTS (
                SELECT FROM public.vehicle_events other
                WHERE other.source_url=e.source_url AND other.source_platform=e.source_platform
                  AND other.vehicle_id IS DISTINCT FROM e.vehicle_id AND other.duplicate_of_event_id IS NULL
                OFFSET 0)))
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
           AND origin.first_seen<=e.created_at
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
    ) s;
  END IF;

  -- classified_observed_ask_v1: date the same unchanged amount. The time
  -- comes from the observation carrying it, never from a post or a recheck.
  IF v.is_public AND v.basis IS NULL AND v.sale_status='available'
        AND v.canonical_outcome='for_sale' AND v.canonical_platform IN ('ebay','ebay-motors','facebook-marketplace')
        AND v.asking_price BETWEEN 1 AND 99999999 AND v.source_url IS NOT NULL AND v.discovery_url IS NULL
        AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
        AND v.auction_outcome IS NULL AND v.auction_end_date IS NULL AND v.reserve_status IS NULL
        AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
        AND v.sale_date IS NULL AND v.bat_sale_date IS NULL AND v.high_bid IS NULL AND v.winning_bid IS NULL
        AND native_ask_observed_at IS NULL AND changed_ask_amount IS NULL
        AND craigslist_amount IS NULL AND revisit_amount IS NULL THEN
    SELECT s.recorded_at
      INTO opening_recorded_at
      FROM (
      SELECT o.observed_at AS recorded_at
      FROM (SELECT v.id OFFSET 0) candidate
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
           AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL AND e.metadata->>'price_kind' IS NULL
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
    ) s;
  END IF;

  -- ebay_ended_item_v1: only the original item can retire its offer.
  -- A second item that is up states its own price, with its own link, in live_ad_ask_v1 below. The
  -- scheduled end and the absence of a board row prove no result.
  IF v.is_public AND v.basis IS NULL AND v.sale_status='available'
          AND v.canonical_outcome='for_sale' AND v.canonical_platform='ebay-motors'
          AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$'
          AND v.is_for_sale IS FALSE AND v.asking_price BETWEEN 1 AND 99999999
          AND v.discovery_url IS NULL AND v.listing_posted_at IS NULL AND v.listing_updated_at IS NULL
          AND v.auction_outcome IS NULL AND v.auction_end_date IS NULL AND v.reserve_status IS NULL
          AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL
          AND v.sale_date IS NULL AND v.bat_sale_date IS NULL AND v.high_bid IS NULL AND v.winning_bid IS NULL
          AND changed_ask_amount IS NULL AND native_ask_observed_at IS NULL AND opening_recorded_at IS NULL THEN
    SELECT s.active
      INTO previous_item_active
      FROM (
      SELECT false AS active
      FROM (SELECT v.id, split_part(v.source_url,'/',5) AS item OFFSET 0) candidate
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
    ) s;
  END IF;

  RETURN NEXT;
END
$function$;
COMMENT ON FUNCTION public.vehicle_price_ad_quotes(uuid, text, text, numeric) IS
  'What a car''s own ad says about its asking price: one row, for vehicle_price_facts(), which passes the sale basis, link and trusted sale price it worked out. Every section stands behind the conditions a car must meet, so its query is planned only when one does.';
REVOKE ALL ON FUNCTION public.vehicle_price_ad_quotes(uuid, text, text, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_price_ad_quotes(uuid, text, text, numeric) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, price_kind text, price_amount numeric, price_as_of timestamp with time zone, price_live boolean, sold_amount numeric, sold_on date, sold_basis text, sold_amount_from text, ask_amount numeric, ask_as_of timestamp with time zone, bid_amount numeric, bid_on date, bid_from text, estimate_amount numeric, estimate_confidence integer, estimate_as_of timestamp with time zone, outcome text, platform text, source_url text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  -- house-ok: names a house only where that house states its result its own way; unchanged here.
  RETURN QUERY
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v_raw AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           v.sale_price AS raw_sale_price, v.sale_price_usd, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date,
           (v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL) AS held
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
  untrusted AS MATERIALIZED (
    SELECT u.vehicle_id
    FROM public.vehicle_sale_price_untrusted_read_batch(
      coalesce((SELECT array_agg(r.id) FROM v_raw r WHERE r.raw_sale_price IS NOT NULL), '{}'::uuid[])
    ) u
  ),
  v AS MATERIALIZED (
    SELECT r.id, r.is_public, r.sale_status, r.auction_outcome, r.reserve_status,
           CASE WHEN u.vehicle_id IS NOT NULL THEN NULL ELSE coalesce(r.sale_price_usd, r.raw_sale_price) END AS sale_price,
           r.bat_sold_price, r.sold_price, r.winning_bid, r.high_bid,
           r.asking_price, r.is_for_sale, r.discovery_url, r.sale_date, r.bat_sale_date, r.listing_updated_at, r.listing_posted_at,
           r.nuke_estimate, r.nuke_estimate_confidence, r.valuation_calculated_at,
           r.canonical_outcome, r.canonical_platform, r.source_url, r.basis, r.auction_end_date, r.held
    FROM v_raw r
    LEFT JOIN untrusted u ON u.vehicle_id = r.id
  ),
  -- live_ad_ask_v1. The ads of the cars whose price an ad can state: not sold and no open lot.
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
    -- Leave date parsing inline: an unused malformed legacy date must retain
    -- the old lazy CASE behavior rather than becoming a new reader exception.
    SELECT v.*, CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}'
      THEN left(v.auction_end_date, 10)::date END AS auction_end_on
    FROM v
  ),
  own AS (
    SELECT v.*, coalesce(ad.craigslist_received_at, ad.changed_ask_quoted_at, ad.native_ask_observed_at, ad.opening_recorded_at, ad.revisit_quoted_at) AS native_ask_at,
      coalesce(ad.changed_ask_source_url, ad.native_ask_source_url, ad.revisit_source_url) AS native_ask_url,
      CASE WHEN ad.changed_ask_amount IS NOT NULL THEN 'ebay_motors' ELSE ad.native_ask_platform END AS native_ask_platform,
      coalesce(ad.changed_ask_current_offer,ad.revisit_active,ad.previous_item_active) AS current_offer,
      (ad.craigslist_removed OR ad.revisit_closed) AS removed_ad,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.winning_bid, 0)::numeric,
                                                  NULLIF(v.bat_sold_price, 0)::numeric, NULLIF(v.sold_price, 0)::numeric)
      END AS f_sold_amount,
      CASE WHEN v.basis IS NOT NULL THEN
        CASE WHEN v.sale_price > 0 THEN 'sale_price' WHEN v.winning_bid > 0 THEN 'winning_bid'
             WHEN v.bat_sold_price > 0 THEN 'bat_sold_price' WHEN v.sold_price > 0 THEN 'sold_price' END
      END AS f_sold_from,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(v.sale_date, v.bat_sale_date, v.auction_end_on) END AS f_sold_on,
      CASE WHEN ad.revisit_active THEN ad.revisit_amount
           WHEN ad.craigslist_removed THEN ad.craigslist_amount
           ELSE COALESCE(ad.changed_ask_amount, NULLIF(v.asking_price, 0)) END AS f_ask,
      COALESCE(NULLIF(v.high_bid, 0), NULLIF(v.winning_bid, 0))::numeric AS f_bid,
      CASE WHEN v.high_bid > 0 THEN 'high_bid' WHEN v.winning_bid > 0 THEN 'winning_bid' END AS f_bid_from,
      NULLIF(v.nuke_estimate, 0) AS f_estimate,
      COALESCE(v.sale_status = 'auction_live', false) AS f_live,
      COALESCE(v.sale_status, '') NOT IN ('sold', 'ended', 'not_sold', 'unsold', 'bid_to', 'auction_live', 'upcoming')
        -- ask_needs_offer_v1: an asking price is the current offer only with a listing behind it (a source URL, the
        -- discovery URL a scraped classified was found at, or a listing clock) or the record marking the car for sale;
        -- an unsourced, undated amount stays ask_amount only.
        AND (v.source_url IS NOT NULL OR v.discovery_url IS NOT NULL
             OR v.listing_posted_at IS NOT NULL OR v.listing_updated_at IS NOT NULL
             OR ad.native_ask_observed_at IS NOT NULL OR COALESCE(v.is_for_sale, false))
        AND ad.changed_ask_current_offer IS NOT FALSE AND ad.craigslist_removed IS NOT TRUE
        AND ad.revisit_active IS NOT FALSE AND ad.previous_item_active IS NOT FALSE AS f_ask_active
    FROM dated v
    -- price_ad_sections_on_demand_v1: what the car's own ad says about its price. Each section is planned when a car first needs it.
    LEFT JOIN LATERAL (SELECT q.* FROM public.vehicle_price_ad_quotes(v.id, v.basis, v.source_url, v.sale_price::numeric) q
                        WHERE v.asking_price IS NOT NULL) ad ON true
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
    CASE WHEN f.basis IS NOT NULL                     THEN 'sold'
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN 'bid'
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN 'ask'
         WHEN f.f_bid IS NOT NULL                     THEN 'bid'
         WHEN f.f_estimate IS NOT NULL                THEN 'estimate'
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_amount
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN f.f_bid
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN f.f_ask
         WHEN f.f_bid IS NOT NULL                     THEN f.f_bid
         ELSE f.f_estimate
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_on::timestamptz
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN NULL
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at)
         WHEN f.f_bid IS NOT NULL                     THEN f.auction_end_on::timestamptz
         ELSE f.valuation_calculated_at
    END,
    -- For an ask: whether the offer is up. For a bid: whether the lot is open.
    CASE WHEN f.basis IS NULL AND NOT f.f_live AND f.f_ask_active AND f.f_ask IS NOT NULL THEN f.offer_up ELSE f.f_live END,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
    f.f_ask, CASE WHEN f.f_ask IS NOT NULL THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at) END,
    f.f_bid, CASE WHEN f.f_bid IS NOT NULL THEN f.auction_end_on END, f.f_bid_from,
    f.f_estimate, CASE WHEN f.f_estimate IS NOT NULL THEN f.nuke_estimate_confidence END,
    CASE WHEN f.f_estimate IS NOT NULL THEN f.valuation_calculated_at END,
    CASE WHEN f.basis IS NOT NULL THEN 'sold'
         WHEN f.sale_status IN ('not_sold', 'unsold', 'bid_to') OR f.reserve_status = 'reserve_not_met'
              OR f.auction_outcome IN ('reserve_not_met', 'no_sale')                          THEN 'reserve_not_met'
         WHEN f.sale_status IN ('auction_live', 'upcoming')                                   THEN 'active'
         WHEN f.removed_ad THEN 'ended'
         WHEN f.current_offer IS FALSE THEN 'unknown'
         WHEN f.sale_status = 'for_sale'
              OR (COALESCE(f.asking_price, 0) > 0 AND COALESCE(f.sale_status, 'available') NOT IN ('ended'))
                                                                                              THEN 'for_sale'
         WHEN f.sale_status = 'ended'                                                         THEN 'ended'
         WHEN f.sale_status = 'available' AND (COALESCE(f.high_bid, 0) > 0 OR COALESCE(f.winning_bid, 0) > 0)
                                                                                              THEN 'ended'
         ELSE 'unknown'
    END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_platform,f.canonical_platform) ELSE f.canonical_platform END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_url,f.source_url)
         -- Only an admitted sale can use the correction journal. Other kinds
         -- keep their original listing, including when a sale was withheld.
         WHEN f.basis IS NOT NULL AND f.f_sold_from='sale_price' AND f.f_sold_amount>0
           AND f.f_sold_on IS NOT NULL AND f.is_public AND f.is_for_sale IS FALSE
           AND f.canonical_platform='barrett-jackson' AND f.canonical_outcome='sold'
           AND f.sale_status='sold' AND f.auction_outcome='sold'
         THEN coalesce((
           SELECT e.source_url
           FROM public.vehicles car
           CROSS JOIN LATERAL (
             -- The writer appends a receipt for each corrected field. Read
             -- the latest price or day change before checking its source.
             SELECT c AS change, c->'source' AS cite
             FROM jsonb_array_elements(CASE
               WHEN jsonb_typeof(car.provenance_metadata->'sale_provenance_corrections')='array'
               THEN car.provenance_metadata->'sale_provenance_corrections'
               ELSE '[]'::jsonb END) WITH ORDINALITY AS j(c,seq)
             WHERE c->>'field' IN ('sale_date','sale_price')
             ORDER BY seq DESC LIMIT 1
           ) last_sale
           JOIN public.vehicle_events e ON e.vehicle_id=car.id AND e.id::text=cite->>'event_id'
           WHERE car.id=f.id AND car.sale_price=f.f_sold_amount AND car.sale_date=f.f_sold_on
             AND car.sale_price_currency IS NULL AND car.sale_price_usd IS NULL
             AND change->>'corrected'=CASE change->>'field'
               WHEN 'sale_date' THEN to_char(car.sale_date,'YYYY-MM-DD') ELSE car.sale_price::text END
             AND cite @> jsonb_build_object(
               'basis','retained_bj_lot_run_day_v1','type','listing_page_snapshot',
               'run_day',car.sale_date,'reported_amount',f.f_sold_amount,'currency','USD',
               'amount_basis','house_published','lot_number',e.lot_number,'ref',e.source_url)
             AND cite->>'html_sha256' ~ '^[0-9a-f]{64}$' AND nullif(cite->>'snapshot_id','') IS NOT NULL
             AND e.event_status='sold' AND e.source_platform='barrettjackson'
             AND e.source_suspect IS NULL AND e.identity_check IS NULL AND e.duplicate_of_event_id IS NULL
             AND e.final_price=f.f_sold_amount AND e.currency_code='USD' AND nullif(e.lot_number,'') IS NOT NULL
             AND e.source_url IS DISTINCT FROM f.source_url
             AND e.source_url ~ '^https://barrett-jackson[.]com/[a-z0-9-]+/docket/vehicle/[a-z0-9-]+-[0-9]+$'
             AND e.source_url=public.vehicle_sold_event_source(f.id,f.f_sold_amount)->>'url'
         ),f.source_url)
         ELSE f.source_url END
  FROM f;
END;
$function$;
