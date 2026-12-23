-- A verified C&B appearance supplies the result. Keep the failed earlier bid
-- or recorded eBay asks accessible as separate, independently sourced amounts.
-- No price fact, listing, vehicle, grant or valuation changes.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  before_body text;
  next_body text;
  previous_acl aclitem[];
  previous_config text[];
  marker constant text := $mark$  relist_head := relist_doc#>'{sections,0}';
$mark$;
  addition constant text := $change$  -- cab_paired_result_v1. Only consider an otherwise unqualified old bid
  -- or fixed ask. Retain the previous profile if any part is missing.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND relist_head#>>'{price,unit}'='USD' AND relist_head#>>'{price,source,kind}'='listing'
       AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL
       AND ((relist_head#>>'{price,source,method}'='bid' AND relist_head->>'priceLabel'='High bid'
           AND relist_head#>>'{price,source,url}' ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$')
         OR (relist_head#>>'{price,source,method}'='ask' AND relist_head->>'priceLabel'='Asking'
           AND relist_head#>>'{price,observed_at}' IS NULL
           AND relist_head#>>'{price,source,url}' ~ '^https://ebay[.]com/itm/[0-9]{12}$')) THEN
    IF EXISTS (SELECT FROM public.vehicle_events e WHERE e.vehicle_id=p_vehicle_id AND e.source_platform='cars_and_bids'
       AND e.extraction_source='carsandbids_snapshot' AND e.metadata ? 'repeat_snapshot_id') THEN
      relist_change := (
        WITH candidate AS MATERIALIZED (
          -- A C&B page tied to this exact public car and an existing dated
          -- record. An eBay ask and a previous failed bid are separate evidence.
          SELECT v.id car,v.vin,v.listing_url parent_url,e.id appearance,e.source_url url,e.source_listing_id lot,
            e.event_status status,e.ended_at,e.current_price amount,e.ended_at AT TIME ZONE 'America/New_York' local_end,
            e.metadata->'repeat_anchor' earlier,e.metadata->'classified_anchors' ads,
            a.id auction,o.id witness,o.observed_at,
            (SELECT count(*) FROM public.vehicle_events z WHERE z.vehicle_id=v.id AND z.id<>e.id) others,
            (SELECT count(*) FROM public.auction_events_canonical z WHERE z.vehicle_id=v.id AND z.id<>a.id) auctions
          FROM public.vehicles v
          JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_platform='cars_and_bids' AND e.event_type='auction'
          JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id AND a.source=e.source_platform
            AND a.source_url=e.source_url AND a.source_listing_id=e.source_listing_id
            AND coalesce(a.lot_number,e.source_listing_id)=e.source_listing_id AND a.auction_end_date=e.ended_at
            AND a.outcome=e.event_status AND a.raw_data->>'repeat_event_id'=e.id::text
          JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(e.metadata->>'auction_observation_id','uuid')
               THEN (e.metadata->>'auction_observation_id')::uuid END AND o.vehicle_id=v.id
            AND o.kind='listing' AND o.source_url=e.source_url AND o.source_identifier=e.source_listing_id
            AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
            AND public.observation_is_public(o.kind,o.structured_data)
          WHERE v.id=p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
            AND v.listing_kind='vehicle' AND v.is_for_sale IS NOT TRUE AND v.ownership_verified IS NOT TRUE
            AND v.user_id IS NULL AND v.owner_id IS NULL AND v.uploaded_by IS NULL
            AND v.owner_shop_id IS NULL AND v.created_by_user_id IS NULL
            AND v.sale_price IS NULL AND v.sale_date IS NULL AND v.sold_price IS NULL AND v.winning_bid IS NULL
            AND v.listing_url=relist_head#>>'{price,source,url}'
            AND e.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
            AND e.source_url<>v.listing_url AND e.source_listing_id=split_part(e.source_url,'/',5)
            AND coalesce(e.lot_number,e.source_listing_id)=e.source_listing_id
            AND e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
            AND e.extractor_version='extract-cars-and-bids-core:3' AND e.duplicate_of_event_id IS NULL
            AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL AND e.identity_check IS NULL
            AND coalesce(cardinality(e.source_suspect),0)=0 AND e.price_verification IS NULL AND e.sale_outcome IS NULL
            AND e.price_basis_conflict IS NOT TRUE AND a.price_basis_conflict IS NOT TRUE
            AND e.metadata->>'withdrawn_at' IS NULL AND e.metadata->'episode_supersessions' IS NULL
            AND e.metadata->>'post_auction_sale' IS NULL AND a.raw_data->>'post_auction_sale' IS NULL
            AND e.metadata->>'repeat_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND e.metadata->>'html_sha256' ~ '^[0-9a-f]{64}$'
            AND e.metadata->>'html_sha256'=o.extraction_metadata#>>'{raw,html_sha256}'
            AND o.observed_at=CASE WHEN pg_input_is_valid(a.raw_data->>'snapshot_fetched_at','timestamptz')
                                 THEN (a.raw_data->>'snapshot_fetched_at')::timestamptz END
            AND o.structured_data->>'listing_url'=e.source_url AND o.structured_data->>'year'=v.year::text
            AND e.ended_at<o.observed_at AND o.observed_at<=e.extracted_at AND e.extracted_at<=now()
            AND coalesce(e.currency_code,'USD')='USD' AND coalesce(e.high_bid_currency,'USD')='USD'
            AND coalesce(a.currency_code,'USD')='USD' AND e.current_price=a.high_bid
            AND e.current_price BETWEEN 1 AND 999999999999 AND e.current_price=trunc(e.current_price)
            AND coalesce(e.high_bid,e.current_price)=e.current_price
            AND ((e.event_status='sold' AND e.final_price=e.current_price AND e.sold_at=e.ended_at
                AND a.winning_bid=e.current_price AND o.structured_data->>'sale_status'='sold'
                AND o.structured_data->'sale_price'=to_jsonb(e.current_price)
                AND v.status='active' AND v.sale_status='not_sold' AND v.auction_status='ended'
                AND v.auction_outcome='reserve_not_met' AND v.asking_price IS NULL AND v.year<1981
                AND v.vin ~ '^[A-Z0-9]{8,16}$' AND o.structured_data->>'vin' IS NULL
                AND o.extraction_metadata#>>'{raw,import_metadata,printed_chassis}'=v.vin
                AND e.metadata->'classified_anchors' IS NULL AND e.metadata->'repeat_anchor' IS NOT NULL
                AND e.metadata#>>'{repeat_anchor,snapshot_id}'<>e.metadata->>'repeat_snapshot_id'
                AND o.extraction_metadata#>>'{raw,import_metadata,shared_gallery,method}'='cab_gallery_appearances_v1'
                AND o.extraction_metadata#>>'{raw,import_metadata,shared_gallery,snapshot_id}'=e.metadata->>'repeat_snapshot_id'
                AND o.extraction_metadata#>'{raw,import_metadata,shared_gallery,counterpart}'=
                    (e.metadata->'repeat_anchor')||jsonb_build_object('url',v.listing_url)
                AND relist_head#>>'{price,source,method}'='bid' AND relist_head#>'{price,value}'=to_jsonb(v.high_bid))
              OR (e.event_status='reserve_not_met' AND e.final_price IS NULL AND e.sold_at IS NULL
                AND a.winning_bid IS NULL AND o.structured_data->>'sale_status'='not_sold'
                AND o.structured_data->'high_bid'=to_jsonb(e.current_price)
                AND v.status='discovered' AND v.sale_status='available' AND v.high_bid IS NULL
                AND v.auction_status IS NULL AND v.auction_outcome IS NULL AND length(v.vin)=17
                AND o.structured_data->>'vin'=v.vin AND e.metadata->'repeat_anchor' IS NULL
                AND e.metadata->'classified_anchors'=o.extraction_metadata#>'{raw,import_metadata,classified_anchors}'
                AND relist_head#>>'{price,source,method}'='ask' AND relist_head#>'{price,value}'=to_jsonb(v.asking_price)))
          LIMIT 2
        ), earlier_bid AS (
          SELECT b.appearance, z.id,z.ended_at seen, z.current_price value,z.source_url, z.source_listing_id
          FROM candidate b
          JOIN public.vehicle_events z ON z.vehicle_id=b.car AND z.id::text=b.earlier->>'event_id'
          JOIN public.auction_events_canonical a ON a.vehicle_id=b.car AND a.id::text=b.earlier->>'auction_id'
            AND a.source=z.source_platform AND a.source_listing_id=z.source_listing_id AND a.source_url=z.source_url
            AND a.auction_end_date=z.ended_at AND a.outcome='reserve_not_met' AND a.winning_bid IS NULL
            AND a.high_bid=z.high_bid AND coalesce(a.currency_code,'USD')='USD' AND a.price_basis_conflict IS NOT TRUE
            AND a.raw_data->>'post_auction_sale' IS NULL
          WHERE b.status='sold' AND b.others=1 AND b.auctions=1
            AND b.earlier->>'html_sha256' ~ '^[a-f0-9]{64}$'
            AND b.earlier->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND z.event_type='auction' AND z.source_platform='cars_and_bids' AND z.source_url=b.parent_url
            AND z.source_listing_id=b.earlier->>'listing_id' AND z.source_listing_id<>b.lot
            AND z.source_listing_id=split_part(z.source_url,'/',5)
            AND z.event_status='reserve_not_met' AND z.sale_outcome='bid_to' AND z.ended_at<b.ended_at
            AND z.sold_at IS NULL AND z.final_price IS NULL AND z.high_bid=z.current_price
            AND z.current_price BETWEEN 1 AND 999999999999 AND z.current_price=trunc(z.current_price)
            AND z.duplicate_of_event_id IS NULL AND z.merged_from_vehicle_id IS NULL AND z.sale_truth_role IS NULL
            AND z.identity_check IS NULL AND coalesce(cardinality(z.source_suspect),0)=0 AND z.price_verification IS NULL
            AND z.price_basis_conflict IS NOT TRUE AND z.metadata->>'withdrawn_at' IS NULL
            AND z.metadata->>'post_auction_sale' IS NULL AND z.metadata->'episode_supersessions' IS NULL
            AND z.currency_code='USD' AND coalesce(z.high_bid_currency,'USD')='USD'
            AND relist_head#>'{price,value}'=to_jsonb(z.current_price)
            AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',z.ended_at))
        ), ad_pin AS (
          SELECT b.appearance,b.car,b.vin,b.parent_url,b.ended_at,b.others,p.pin
          FROM candidate b CROSS JOIN LATERAL jsonb_array_elements(
            CASE WHEN jsonb_typeof(b.ads)='array' THEN b.ads ELSE '[]' END) p(pin)
          WHERE b.status='reserve_not_met' AND b.auctions=0 AND b.others IN (1,2)
            AND CASE WHEN jsonb_typeof(b.ads)='array' THEN jsonb_array_length(b.ads)=b.others END
        ), fixed AS (
          SELECT b.appearance,z.id,z.source_url,z.source_listing_id,z.current_price value,o.id witness,o.observed_at seen,
            b.parent_url='https://ebay.com/itm/'||z.source_listing_id AND relist_head#>'{price,value}'=to_jsonb(z.current_price) AS matches
          FROM ad_pin b
          JOIN public.vehicle_events z ON z.vehicle_id=b.car AND z.id::text=b.pin->>'event_id'
            AND z.event_type='listing' AND z.source_platform='ebay_motors' AND z.source_listing_id=b.pin->>'listing_id'
            AND z.source_listing_id ~ '^[0-9]{12}$' AND z.source_url='https://www.ebay.com/itm/'||z.source_listing_id
          JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(b.pin->>'observation_id','uuid')
                THEN (b.pin->>'observation_id')::uuid END AND o.vehicle_id=b.car
            AND o.source_url=z.source_url AND o.source_identifier=z.source_listing_id AND o.kind='listing'
            AND o.extraction_method='ebay_browse_api_v1' AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
            AND public.observation_is_public(o.kind,o.structured_data)
          CROSS JOIN LATERAL (VALUES(
            CASE WHEN pg_input_is_valid(z.metadata->>'listing_posted_at','timestamptz')
              THEN (z.metadata->>'listing_posted_at')::timestamptz END,
            CASE WHEN pg_input_is_valid(z.metadata->>'listing_ends_at','timestamptz')
              THEN (z.metadata->>'listing_ends_at')::timestamptz END,
            o.extraction_metadata->'raw'
          )) t(posted,expires,raw)
          WHERE z.current_price BETWEEN 1 AND 999999999999 AND z.current_price=trunc(z.current_price)
            AND z.currency_code='USD' AND z.high_bid IS NULL AND z.sale_outcome IS NULL
            AND z.final_price IS NULL AND z.sold_at IS NULL AND coalesce(z.bid_count,0)=0
            AND z.duplicate_of_event_id IS NULL AND z.merged_from_vehicle_id IS NULL AND z.sale_truth_role IS NULL
            AND z.identity_check IS NULL AND coalesce(cardinality(z.source_suspect),0)=0 AND z.price_verification IS NULL
            AND z.price_basis_conflict IS NOT TRUE AND z.metadata->>'withdrawn_at' IS NULL
            AND z.metadata->>'post_auction_sale' IS NULL AND z.metadata->'episode_supersessions' IS NULL
            AND z.metadata->>'price_kind'='buy_it_now' AND z.metadata->>'currency'='USD'
            AND z.metadata->'buying_options' IN ('["FIXED_PRICE"]'::jsonb,'["FIXED_PRICE","BEST_OFFER"]'::jsonb)
            AND z.metadata->>'listing_vin'=b.vin AND o.structured_data->>'vin'=b.vin
            AND z.metadata->>'item_id'='v1|'||z.source_listing_id||'|0' AND raw->>'item_id'=z.metadata->>'item_id'
            AND z.metadata->>'observation_id'=o.id::text AND z.metadata->>'snapshot_id'=b.pin->>'snapshot_id'
            AND b.pin->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND b.pin->>'html_sha256' ~ '^[0-9a-f]{64}$' AND raw->>'snapshot_id'=b.pin->>'snapshot_id'
            AND raw#>>'{price,kind}'='buy_it_now' AND raw#>>'{price,currency}'='USD'
            AND raw#>'{price,amount}'=to_jsonb(z.current_price) AND raw#>>'{listing_vin,vin}'=b.vin
            AND raw->>'listing_posted_at'=z.metadata->>'listing_posted_at'
            AND raw->>'listing_ends_at'=z.metadata->>'listing_ends_at'
            -- An elapsed advertised end is only a guard against a current offer.
            -- Never derive a sale, an actual close or an asking date from it.
            AND posted<expires AND expires<now() AND posted<=o.observed_at AND o.observed_at<=now()
            AND ((z.event_status='ended' AND z.ended_at>=expires AND z.ended_at<=now() AND expires<b.ended_at AND o.observed_at<b.ended_at)
              OR (z.event_status='active' AND z.ended_at IS NULL AND b.ended_at<posted AND o.observed_at<expires))
        ), appearances AS (
          SELECT appearance, jsonb_build_array(jsonb_build_object(
            'key','earlier_bid','origin','cars_and_bids','status','source_reported','appearance_id',id,
            'value',jsonb_build_object('reported','reserve_not_met','at',seen,
               'on',(seen AT TIME ZONE 'America/New_York')::date,'amount',value,'currency','USD'),
            'action',jsonb_build_object('kind','source_listing','url',source_url))) AS history
          FROM earlier_bid
          UNION ALL
          SELECT f.appearance, jsonb_agg(jsonb_build_object(
            'key','observed_ask','origin','ebay_motors','status','source_reported','appearance_id',f.id,
            'value',jsonb_build_object('reported','buy_it_now','at',f.seen,'on',(f.seen AT TIME ZONE 'UTC')::date,
               'amount',f.value,'currency','USD'),
            'action',jsonb_build_object('kind','source_listing','url',f.source_url)) ORDER BY f.seen DESC)
          FROM fixed f JOIN candidate b ON b.appearance=f.appearance
          GROUP BY f.appearance,b.others
          HAVING count(*)=b.others AND count(DISTINCT f.id)=b.others AND count(DISTINCT f.witness)=b.others
            AND count(DISTINCT f.source_listing_id)=b.others AND count(DISTINCT f.seen)=b.others
            AND count(*) FILTER(WHERE f.matches)=1
        )
        SELECT jsonb_build_object(
          'price',jsonb_build_object('value',c.amount,'unit','USD','observed_at',c.ended_at,
            'trust',CASE WHEN c.status='sold' THEN 0.9 ELSE 0.7 END,
            'source',jsonb_build_object('kind','listing','label','Cars & Bids','url',c.url,
              'method',CASE WHEN c.status='sold' THEN 'sold' ELSE 'bid' END)),
          'priceLabel',CASE WHEN c.status='sold' THEN 'Last recorded sale' ELSE 'High bid' END,
          'header_form',jsonb_build_object('version','auction_header_v1','form','auction_result_context',
            'appearance_id',c.appearance,'price_scope','appearance_only',
            'evidence',jsonb_build_object('vehicle_id',c.car,'source_url',c.url,'source_listing_id',c.lot,
              'observation_id',c.witness,'auction_event_id',c.auction,'source_checked_at',c.observed_at),
            'items',jsonb_build_array(jsonb_build_object(
              'key','auction_state','origin','carsandbids_snapshot','status','source_reported',
              'value',jsonb_build_object('reported',c.status,'result_kind',c.status,'at',c.ended_at,'on',c.local_end::date,
                'amount',c.amount,'currency','USD'),
              'action',jsonb_build_object('kind','source_listing','url',c.url)))||a.history))
        FROM candidate c JOIN appearances a USING(appearance)
        WHERE (SELECT count(*) FROM candidate)=1 AND (SELECT count(*) FROM appearances)=1
      );
      IF relist_change IS NOT NULL THEN
        RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
      END IF;
    END IF;
  END IF;
  -- end_cab_paired_result_v1.
$change$;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
  FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prokind='f';
  IF length(definition)-length(replace(definition,before_body,''))<>length(before_body) OR
     length(before_body)-length(replace(before_body,marker,''))<>length(marker)
    THEN RAISE EXCEPTION 'Profile reader has no unique insertion point'; END IF;
  IF strpos(before_body,marker||addition)>0 THEN RETURN; END IF;
  IF strpos(before_body,'-- cab_paired_result_v1.')>0 OR strpos(before_body,'-- bat_relisted_close_v1.')=0
     OR strpos(before_body,'-- cab_appearance_v1.')=0 OR strpos(before_body,'/* cab_agreement_v1 */')=0
     OR strpos(before_body,$a$'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))$a$)=0
    THEN RAISE EXCEPTION 'Recheck the installed auction reader before adding the paired result'; END IF;
  next_body := replace(before_body,marker,marker||addition);
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected profile signature change'; END IF;
END
$patch$;
COMMIT;
