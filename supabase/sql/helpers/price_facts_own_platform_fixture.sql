-- Synthetic tables for test_price_facts_own_platform.sql: only the columns vehicle_price_facts reads, with production's
-- types, plus stand-ins for the sale helpers it calls. No row here comes from production.
CREATE TYPE public.observation_kind AS ENUM ('listing', 'comment');
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id),
  listing_kind text, notes text, import_metadata jsonb, provenance_metadata jsonb, created_at timestamptz DEFAULT now(),
  sale_status text, auction_outcome text, reserve_status text, canonical_outcome text, canonical_platform text,
  sale_price integer, sale_price_usd numeric, sale_price_currency text, bat_sold_price numeric(10,2), sold_price integer,
  winning_bid integer, high_bid integer, asking_price numeric, is_for_sale boolean, discovery_url text, sale_date date,
  bat_sale_date date, auction_end_date text, listing_updated_at timestamptz, listing_posted_at timestamptz,
  nuke_estimate numeric(12,2), nuke_estimate_confidence integer, valuation_calculated_at timestamptz,
  listing_url text, bat_auction_url text, platform_url text);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind public.observation_kind, observed_at timestamptz,
  ingested_at timestamptz DEFAULT now(), source_id uuid, source_url text, source_identifier text, structured_data jsonb,
  extraction_metadata jsonb, extraction_method text, raw_source_ref text, citation_excerpt text, is_superseded boolean DEFAULT false,
  superseded_by uuid REFERENCES public.vehicle_observations(id), merged_from_vehicle_id uuid REFERENCES public.vehicles(id), subject_type text, subject_id uuid, source_snapshot_id uuid);
CREATE TABLE public.vehicle_events (
  id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text,
  source_listing_id text, event_type text, event_status text, ended_at timestamptz, sold_at timestamptz, current_price numeric,
  final_price numeric, high_bid numeric, bid_count integer, metadata jsonb, extraction_method text, created_at timestamptz DEFAULT now(),
  merged_from_vehicle_id uuid REFERENCES public.vehicles(id), currency_code text, price_basis_conflict boolean, price_kind text, price_verification text,
  source_suspect text[], duplicate_of_event_id uuid REFERENCES public.vehicle_events(id), identity_check text, lot_number text,
  sale_outcome text);
CREATE TABLE public.vehicle_price_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), price_type text, value numeric,
  source text, as_of timestamptz, is_estimate boolean DEFAULT false, is_approximate boolean DEFAULT false,
  is_outlier boolean DEFAULT false, logged_by uuid, proof_type text, proof_url text, notes text);
CREATE TABLE public.classified_asks_live (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), event_id uuid REFERENCES public.vehicle_events(id),
  source_platform text, current_price numeric, seen_at timestamptz, witnessed_at timestamptz, ends_at timestamptz, live_until timestamptz, folded_at timestamptz,
  observation_id uuid REFERENCES public.vehicle_observations(id), card jsonb);
CREATE TABLE public.classified_ask_sources (source_platform text PRIMARY KEY, observation_source_id uuid, admitted boolean);
CREATE FUNCTION public.vehicle_sale_basis(text, text, text, text, text, numeric, text, jsonb, timestamptz) RETURNS text
  LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN $1 = 'sold' THEN 'confirmed' END $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted_read(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted_read_batch(uuid[]) RETURNS TABLE(vehicle_id uuid)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid WHERE false $$;
CREATE FUNCTION public.vehicle_sold_event_source(uuid, numeric) RETURNS jsonb LANGUAGE sql STABLE AS
  $$ SELECT jsonb_build_object('url', max(source_url)) FROM public.vehicle_events WHERE vehicle_id = $1 AND final_price = $2 $$;
CREATE FUNCTION public.observation_is_public(public.observation_kind, jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;

-- The body this directory builds.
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
    SELECT v.*, coalesce(craigslist.received_at, changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,
      coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,
      CASE WHEN changed_ask.amount IS NOT NULL THEN 'ebay_motors' ELSE native_ask.platform END AS native_ask_platform,
      changed_ask.current_offer AS ebay_offer, craigslist.removed AS removed_ad,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.winning_bid, 0)::numeric,
                                                  NULLIF(v.bat_sold_price, 0)::numeric, NULLIF(v.sold_price, 0)::numeric)
      END AS f_sold_amount,
      CASE WHEN v.basis IS NOT NULL THEN
        CASE WHEN v.sale_price > 0 THEN 'sale_price' WHEN v.winning_bid > 0 THEN 'winning_bid'
             WHEN v.bat_sold_price > 0 THEN 'bat_sold_price' WHEN v.sold_price > 0 THEN 'sold_price' END
      END AS f_sold_from,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(v.sale_date, v.bat_sale_date, v.auction_end_on) END AS f_sold_on,
      CASE WHEN craigslist.removed THEN craigslist.amount
           ELSE COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) END AS f_ask,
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
        AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE AS f_ask_active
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
    -- craigslist_ask_v2. Only plan the keyed receipt read for a Craigslist
    -- candidate. Keep a removed post's last ask out of the active headline.
    LEFT JOIN LATERAL (
      SELECT receipt.* FROM (
        SELECT v.id AS car
        WHERE v.canonical_platform='craigslist' AND v.is_public AND v.basis IS NULL AND v.is_for_sale
          AND v.asking_price>0 AND v.sale_status IN ('available','for_sale')
          AND v.source_url ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
        OFFSET 0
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
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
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
    ) craigslist ON true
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
         WHEN f.removed_ad THEN 'ended'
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
$function$;
