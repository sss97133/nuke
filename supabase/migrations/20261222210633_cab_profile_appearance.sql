-- Use the already verified retained close in the profile.
-- No change to valuation, financial folds, permissions, stored testimony or source queues.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='10s';
DO $patch$
DECLARE
  definition text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  original constant text := $original$price AS (
  SELECT p.price_kind, p.price_amount, p.price_as_of, p.price_live, p.platform, p.source_url,
         lower(regexp_replace(coalesce(p.platform, ''), '[_\-\s]+', '', 'g')) IN
           ('craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite') AS classified
  FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p
  WHERE p.price_kind IN ('sold', 'bid', 'ask') AND p.price_amount > 0
  LIMIT 1
),
$original$;
  qualified constant text := 'prior_'||original||$qualified$-- cab_appearance_v1. Look only at the two retained writer receipts.
-- No free-text matches, fallback VIN join, inference from timers or reordering
-- of other sales. Recheck both event ledgers and the exact listing witness.
cab_candidate AS MATERIALIZED (
  SELECT x.id, x.vehicle_id, x.source_listing_id AS lot, x.source_url AS url, x.event_status,
         x.ended_at, x.final_price, x.metadata->'repeat_anchor' AS anchor,
         x.metadata->>'repeat_snapshot_id' AS snapshot_id, x.metadata->>'html_sha256' AS digest,
         x.metadata->'episode_supersessions'->-1 AS correction, x.metadata->>'auction_observation_id' AS ob,
         x.metadata->'clock_locked_by_supersession' AS guard, x.extracted_at,
         x.sold_at, x.current_price, x.high_bid, x.sale_outcome
  FROM public.vehicle_events x
  WHERE x.vehicle_id=p_vehicle_id AND x.source_platform='cars_and_bids' AND x.event_type='auction'
    AND x.extraction_source='carsandbids_snapshot' AND x.extraction_method='dom_parse'
    AND x.extractor_version='extract-cars-and-bids-core:3'
    AND ((x.event_status='sold' AND x.metadata ? 'repeat_anchor') OR
         (x.event_status='cancelled' AND x.metadata ? 'episode_supersessions'))
    AND x.duplicate_of_event_id IS NULL AND x.merged_from_vehicle_id IS NULL AND x.sale_truth_role IS NULL
    AND x.identity_check IS NULL AND coalesce(cardinality(x.source_suspect),0)=0
    AND x.price_basis_conflict IS NOT TRUE AND x.price_verification IS NULL
    AND x.metadata->>'withdrawn_at' IS NULL AND x.metadata->>'post_auction_sale' IS NULL
    AND coalesce(x.currency_code,'USD')='USD' AND coalesce(x.high_bid_currency,'USD')='USD'
    AND x.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
    AND split_part(x.source_url,'/',5)=x.source_listing_id AND coalesce(x.lot_number,x.source_listing_id)=x.source_listing_id
    AND x.extracted_at<=now()
  LIMIT 2
),
cab_read AS MATERIALIZED (
  SELECT e.*, a.id AS auction_id, a.raw_data, a.winning_bid, a.high_bid AS closing_bid, a.auction_end_date,
         o.id AS observation_id, o.structured_data, o.observed_at, o.extraction_metadata->'raw'->>'html_sha256' AS observed_sha,
         e.correction->'source' AS witness, parent.listing_url, parent.discovery_url,
         parent.sale_price, parent.sale_status, parent.auction_status, parent.auction_outcome, parent.high_bid AS vehicle_bid
  FROM cab_candidate e JOIN public.vehicles parent ON parent.id=e.vehicle_id
  JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id
    AND a.source='cars_and_bids' AND a.source_listing_id=e.lot AND a.source_url=e.url AND coalesce(a.lot_number,e.lot)=e.lot
    AND a.outcome=e.event_status AND a.price_basis_conflict IS NOT TRUE AND coalesce(a.currency_code,'USD')='USD'
  JOIN public.vehicle_observations o ON o.id=CASE
    WHEN e.event_status='sold' AND pg_input_is_valid(e.ob,'uuid') THEN e.ob::uuid
    WHEN e.event_status='cancelled' AND pg_input_is_valid(e.correction#>>'{source,listing_observation_id}','uuid')
      THEN (e.correction#>>'{source,listing_observation_id}')::uuid END
    AND o.vehicle_id=e.vehicle_id AND o.kind='listing' AND o.source_identifier=e.lot AND o.source_url=e.url
    AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
  WHERE (SELECT count(*) FROM cab_candidate)=1
    AND parent.is_public IS TRUE AND parent.status='active' AND parent.listing_kind='vehicle'
    AND parent.deleted_at IS NULL AND parent.merged_into_vehicle_id IS NULL
    AND parent.is_for_sale IS NOT TRUE AND coalesce(parent.asking_price,0)=0
    AND o.observed_at<=e.extracted_at AND a.raw_data->>'post_auction_sale' IS NULL
    AND NOT EXISTS (SELECT FROM header_form)
    AND NOT EXISTS (SELECT FROM public.auction_events_canonical other
                    WHERE other.vehicle_id=e.vehicle_id AND other.id<>a.id
                      AND (e.event_status='cancelled' OR other.source_listing_id=e.lot OR other.source_url IN (e.url,e.url||'/')
                           OR other.id::text IS DISTINCT FROM e.anchor->>'auction_id'))
    AND NOT EXISTS (SELECT FROM public.vehicle_events other
                    WHERE other.vehicle_id=e.vehicle_id AND other.id<>e.id
                      AND (e.event_status='cancelled' OR other.source_listing_id=e.lot OR other.source_url IN (e.url,e.url||'/')
                           OR (other.id::text IS DISTINCT FROM e.anchor->>'event_id'
                               AND NOT coalesce(other.id::text=e.anchor->>'duplicate_event_id'
                                   AND other.duplicate_of_event_id::text=e.anchor->>'event_id'
                                   AND other.sale_truth_role='duplicate',false))))
),
cab_sale AS (
  SELECT c.final_price, c.ended_at, c.url
  FROM cab_read c
  JOIN public.vehicle_events old ON old.vehicle_id=c.vehicle_id AND old.id::text=c.anchor->>'event_id'
  JOIN public.auction_events_canonical sale ON sale.vehicle_id=c.vehicle_id AND sale.id::text=c.anchor->>'auction_id'
  WHERE c.event_status='sold' AND c.raw_data->>'repeat_event_id'=c.id::text
    AND c.snapshot_id ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.anchor->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.snapshot_id<>c.anchor->>'snapshot_id' AND c.anchor->>'html_sha256' ~ '^[0-9a-f]{64}$'
    AND c.digest ~ '^[0-9a-f]{64}$' AND c.observed_sha=c.digest
    AND c.observed_at=CASE WHEN pg_input_is_valid(c.raw_data->>'snapshot_fetched_at','timestamptz')
                   THEN (c.raw_data->>'snapshot_fetched_at')::timestamptz END
    AND c.ended_at<c.observed_at AND c.ended_at=c.sold_at AND c.ended_at=c.auction_end_date
    AND c.final_price>0 AND c.final_price=trunc(c.final_price) AND c.sale_outcome IS NULL
    AND c.final_price=c.current_price AND c.final_price=c.winning_bid AND c.final_price=c.closing_bid
    AND coalesce(c.high_bid,c.final_price)=c.final_price
    AND c.structured_data->>'sale_status'='sold' AND c.structured_data->'sale_price'=to_jsonb(c.final_price)
    AND old.event_type='auction' AND old.ended_at<c.ended_at AND old.ended_at=sale.auction_end_date
    AND old.duplicate_of_event_id IS NULL AND old.merged_from_vehicle_id IS NULL
    AND old.identity_check IS NULL AND coalesce(cardinality(old.source_suspect),0)=0
    AND old.sale_truth_role IS DISTINCT FROM 'duplicate' AND old.metadata->>'withdrawn_at' IS NULL
    AND old.price_basis_conflict IS NOT TRUE AND sale.price_basis_conflict IS NOT TRUE
    AND old.source_url=c.listing_url AND old.source_url=sale.source_url AND old.source_platform=sale.source
    AND sale.source_listing_id=c.anchor->>'listing_id' AND old.source_url<>c.url
    AND ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
          AND split_part(old.source_url,'/',5)=sale.source_listing_id)
      OR (old.source_platform='bat' AND old.source_url='https://'||old.source_listing_id
          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'))
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND ((old.event_status='sold' AND sale.outcome='sold' AND c.sale_status='sold'
          AND old.sold_at=old.ended_at AND old.final_price=sale.winning_bid AND c.sale_price=sale.winning_bid
          AND EXISTS (SELECT FROM prior_price p WHERE p.price_kind='sold' AND p.price_live IS NOT TRUE
            AND p.source_url=old.source_url AND NOT p.classified
            AND p.platform IN ('cars-and-bids','cars_and_bids','carsandbids','bat','bringatrailer')
            AND p.price_amount=sale.winning_bid AND p.price_as_of=date_trunc('day',old.ended_at)))
      OR (old.event_status='ended' AND sale.outcome='reserve_not_met' AND c.sale_status='ended'
          AND old.sold_at IS NULL AND old.final_price IS NULL AND sale.winning_bid IS NULL AND c.sale_price IS NULL
          AND old.current_price=sale.high_bid AND c.vehicle_bid=sale.high_bid AND c.auction_outcome='reserve_not_met'
          AND NOT EXISTS (SELECT FROM prior_price p WHERE p.price_kind<>'bid' OR p.price_live IS TRUE
                          OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid)))
),
cab_cancelled AS (
  SELECT jsonb_build_object(
    'version','auction_header_v1','form','auction_result_context','appearance_id',c.id,'price_scope','withheld',
    'evidence',jsonb_build_object('source_url',c.url,'source_listing_id',c.lot,
        'observation_id',c.observation_id,'source_checked_at',c.observed_at),
    'items',jsonb_build_array(jsonb_build_object(
        'key','auction_state','origin','vehicle_events.event_status','status','source_reported',
        'value',jsonb_build_object('reported','cancelled','result_kind','cancelled'),
        'action',jsonb_build_object('kind','source_listing','url',c.url)))) AS doc
  FROM cab_read c
  WHERE c.event_status='cancelled' AND c.listing_url=c.url AND lower(c.discovery_url)=lower(c.url)
    AND c.sale_status='ended' AND c.auction_status='ended' AND c.auction_outcome IS NULL
    AND c.sale_price IS NULL AND c.vehicle_bid IS NULL AND NOT EXISTS (SELECT FROM prior_price)
    AND c.final_price IS NULL AND c.current_price IS NULL AND c.high_bid IS NULL
    AND c.sold_at IS NULL AND c.sale_outcome IS NULL AND c.winning_bid IS NULL AND c.closing_bid IS NULL
    AND c.guard->>'writer'='supersede_vehicle_event_episode' AND c.guard->'fields' ? 'event_status'
    AND c.guard->>'superseded_row_id'=c.correction->>'superseded_row_id'
    AND c.witness->>'type'='listing_page_snapshot' AND c.witness->>'basis'='cab_cancelled_recommendation_v1'
    AND c.witness->>'sha256' ~ '^[0-9a-f]{64}$'
    AND c.witness->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.witness->>'lot'=c.lot AND c.witness->>'ref'=c.url
    -- Supersession deliberately assigns a new event ID. The citation
    -- points at the retired event, while the lot row remains the same.
    AND c.correction->>'writer'='supersede_vehicle_event_episode'
    AND c.correction#>>'{corrections,event_status,replacement}'=c.event_status
    AND c.correction#>'{corrections,current_price,replacement}'='null'::jsonb
    AND c.correction->>'supersedes_event_id'=c.witness->>'vehicle_event_id'
    AND c.id::text<>c.witness->>'vehicle_event_id' AND c.witness->>'lot_row_id'=c.auction_id::text
    AND c.correction#>>'{citation_match,snapshot,snapshot_id}'=c.witness->>'snapshot_id'
    AND c.correction#>>'{citation_match,lot_row,lot_row_id}'=c.auction_id::text
    AND c.observed_at=CASE WHEN pg_input_is_valid(c.witness->>'observed_at','timestamptz')
                   THEN (c.witness->>'observed_at')::timestamptz END
),
-- Keep one price in the existing currency, trust and source formatter.
price AS (
  SELECT 'sold'::text AS price_kind, c.final_price AS price_amount, date_trunc('day',c.ended_at) AS price_as_of,
         false AS price_live, 'cars_and_bids'::text AS platform, c.url AS source_url, false AS classified
    FROM cab_sale c
  UNION ALL
  SELECT * FROM prior_price WHERE NOT EXISTS (SELECT FROM cab_sale)
),
$qualified$;
  base_header constant text := $base$'header_form', (SELECT doc FROM header_form)$base$;
  next_header constant text := $next$'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))$next$;
  old_price constant text := original;
  new_price constant text := qualified;
BEGIN
  IF (SELECT prosecdef OR provolatile<>'s' FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure)
    THEN RAISE EXCEPTION 'Profile execution contract changed'; END IF;
  IF strpos(definition,new_price)>0 AND strpos(definition,next_header)>0 THEN RETURN; END IF;
  IF length(definition)-length(replace(definition,base_header,''))<>length(base_header)
      OR length(definition)-length(replace(definition,old_price,''))<>length(old_price)
      OR strpos(definition,'cab_appearance_v1')>0
    THEN RAISE EXCEPTION 'Recheck the profile price and appearance projections'; END IF;
  EXECUTE replace(replace(definition,old_price,new_price),base_header,next_header);
END
$patch$;
COMMIT;
