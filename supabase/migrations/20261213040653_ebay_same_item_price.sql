-- A fixed USD offer can change while the initial vehicle scalar stays unchanged.
-- Keep the existing typed price contract, ACL, caller visibility and sale/bid priority.
-- Require the same eBay item, vehicle, original detail, dated change and event.
-- Require the current classified board to agree before displaying a new headline.
-- No data, privilege, model, scoring or schedule changes. Table ownership stays put.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';
DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure
    AND NOT prosecdef AND md5(prosrc) IN ('1b6bc7fc7a6c0f0faa37745f9287d88e','878f4386bcdadd69fc24560b5a66e18f')
  ) THEN RAISE EXCEPTION 'vehicle_price_facts changed, recheck the sale, bid and asking price rules'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, price_kind text, price_amount numeric, price_as_of timestamp with time zone, price_live boolean, sold_amount numeric, sold_on date, sold_basis text, sold_amount_from text, ask_amount numeric, ask_as_of timestamp with time zone, bid_amount numeric, bid_on date, bid_from text, estimate_amount numeric, estimate_confidence integer, estimate_as_of timestamp with time zone, outcome text, platform text, source_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           CASE WHEN public.vehicle_sale_price_untrusted_read(v.id) THEN NULL ELSE coalesce(v.sale_price_usd, v.sale_price) END AS sale_price, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
  dated AS (
    -- Leave date parsing inline: an unused malformed legacy date must retain
    -- the old lazy CASE behavior rather than becoming a new reader exception.
    SELECT v.*, CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}'
      THEN left(v.auction_end_date, 10)::date END AS auction_end_on
    FROM v
  ),
  f AS (
    SELECT v.*, coalesce(changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,
      coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,
      CASE WHEN changed_ask.amount IS NOT NULL THEN 'ebay_motors' ELSE native_ask.platform END AS native_ask_platform,
      changed_ask.current_offer AS ebay_offer,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.winning_bid, 0)::numeric,
                                                  NULLIF(v.bat_sold_price, 0)::numeric, NULLIF(v.sold_price, 0)::numeric)
      END AS f_sold_amount,
      CASE WHEN v.basis IS NOT NULL THEN
        CASE WHEN v.sale_price > 0 THEN 'sale_price' WHEN v.winning_bid > 0 THEN 'winning_bid'
             WHEN v.bat_sold_price > 0 THEN 'bat_sold_price' WHEN v.sold_price > 0 THEN 'sold_price' END
      END AS f_sold_from,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(v.sale_date, v.bat_sale_date, v.auction_end_on) END AS f_sold_on,
      COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) AS f_ask,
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
             OR native_ask.observed_at IS NOT NULL OR COALESCE(v.is_for_sale, false))
        AND changed_ask.current_offer IS NOT FALSE AS f_ask_active
    FROM dated v
    -- native_listing_price_clock_v1: bind an existing scalar to its own retained
    -- seller quote. Amounts and sold/bid/estimate priority remain unchanged.
    LEFT JOIN LATERAL (
      SELECT o.observed_at, o.source_url,
             CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'gateway_classics'
                  ELSE o.structured_data->>'platform' END AS platform
      FROM public.vehicle_observations o
      WHERE v.source_url ~ '^https?://(www[.])?(gatewayclassiccars|streetsideclassics|grautogallery)[.]com/'
        AND o.vehicle_id=v.id AND o.kind='listing' AND o.is_superseded=false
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
    ) native_ask ON true
    -- ebay_same_item_ask_v1. The item receipt must explain the old scalar.
    -- The episode must also carry a later, independently logged, fixed USD price.
    -- This uses only existing invoker-visible relations. Raw snapshots stay private.
    LEFT JOIN LATERAL (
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
        AND o.extraction_method = 'ebay_browse_api_v1' AND o.observed_at < h.as_of
      LEFT JOIN public.classified_asks_live a ON a.vehicle_id = e.vehicle_id
      WHERE v.is_public AND v.basis IS NULL AND v.sale_status IN ('available','for_sale')
        AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$'
        AND v.asking_price > 0 AND e.current_price <> v.asking_price
        AND (v.listing_updated_at IS NULL OR v.listing_updated_at < h.as_of)
        AND (v.listing_posted_at IS NULL OR v.listing_posted_at < h.as_of)
        AND e.vehicle_id = v.id AND e.source_platform = 'ebay_motors' AND e.event_type = 'listing'
        AND e.source_listing_id = split_part(v.source_url,'/',5)
        AND e.source_url = 'https://www.ebay.com/itm/' || e.source_listing_id
        AND e.metadata->>'item_id' = 'v1|' || e.source_listing_id || '|0'
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL)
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
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE
            AND orig.is_estimate IS FALSE AND orig.is_approximate IS FALSE)
        AND NOT EXISTS (
          SELECT FROM public.vehicle_price_history later
          WHERE later.vehicle_id = v.id AND later.proof_url = e.source_url AND later.source = e.source_platform
            AND later.price_type = 'asking' AND later.as_of >= h.as_of AND later.value IS DISTINCT FROM h.value)
      LIMIT 1
    ) changed_ask ON true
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
    f.f_live,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
    f.f_ask, CASE WHEN f.f_ask IS NOT NULL THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at) END,
    f.f_bid, CASE WHEN f.f_bid IS NOT NULL THEN f.auction_end_on END, f.f_bid_from,
    f.f_estimate, CASE WHEN f.f_estimate IS NOT NULL THEN f.nuke_estimate_confidence END,
    CASE WHEN f.f_estimate IS NOT NULL THEN f.valuation_calculated_at END,
    CASE WHEN f.basis IS NOT NULL THEN 'sold'
         WHEN f.sale_status IN ('not_sold', 'unsold', 'bid_to') OR f.reserve_status = 'reserve_not_met'
              OR f.auction_outcome IN ('reserve_not_met', 'no_sale')                          THEN 'reserve_not_met'
         WHEN f.sale_status IN ('auction_live', 'upcoming')                                   THEN 'active'
         WHEN f.ebay_offer IS FALSE THEN 'unknown'
         WHEN f.sale_status = 'for_sale'
              OR (COALESCE(f.asking_price, 0) > 0 AND COALESCE(f.sale_status, 'available') NOT IN ('ended'))
                                                                                              THEN 'for_sale'
         WHEN f.sale_status = 'ended'                                                         THEN 'ended'
         WHEN f.sale_status = 'available' AND (COALESCE(f.high_bid, 0) > 0 OR COALESCE(f.winning_bid, 0) > 0)
                                                                                              THEN 'ended'
         ELSE 'unknown'
    END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_platform,f.canonical_platform) ELSE f.canonical_platform END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_url,f.source_url) ELSE f.source_url END
  FROM f;
$function$;
COMMIT;
