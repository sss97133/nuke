-- Close only the three pinned, public repeat captures from the control cohort.
-- The old reserve miss and the three fixed-price advertisements remain unchanged.
-- No permanent objects, testimony writes or worker dispatch.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
SET LOCAL timezone='UTC';
DO $repair$
DECLARE
  r record;
  counts jsonb;
  result jsonb;
  before_change jsonb;
  whole integer:=0;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.resolve_revision_item(uuid,text,jsonb)'::regprocedure
                 AND md5(prosrc)='d7b733e38e3dbab9918927daf2789905') THEN
    RAISE EXCEPTION 'Revision resolver changed since review'; END IF;
  FOR r IN
  WITH reviewed(lot,result,amount,comments,bids,photos,shared,ads,ask) AS (
    VALUES
      ('3BgOmgbz','sold',13100,57,49,66,66,0,NULL::integer),
      ('KVaeeo40','reserve_not_met',31500,8,11,103,0,1,45995),
      ('rG55BLzd','reserve_not_met',32500,30,6,86,0,2,47000)
  ), pending AS MATERIALIZED (
    SELECT q.id, q.listing_url, q.vehicle_id, q.snapshot_id, q.raw_data, q.revision_missing, q.revision_reason,
           q.revision_detail, q.error_message, q.processed_at, q.updated_at, q.next_action,
           q.revision_detail->'cab_control_retry_receipt_v1' first_receipt, q.revision_detail->'repeat_pin' pin,
           review.*
    FROM reviewed review
    JOIN public.import_queue q ON split_part(q.listing_url,'/',5)=review.lot
    JOIN public.source_targets t ON t.id=CASE WHEN q.raw_data->>'target_id' ~ '^[0-9]{1,18}$'
            THEN (q.raw_data->>'target_id')::bigint END
      AND t.source_slug='cars-and-bids' AND rtrim(t.listing_url,'/')=q.listing_url
    WHERE q.source_id='960d1c7f-f711-4f95-9eb5-8e57833f7e0a'
      AND q.created_at >= '2026-12-21 19:00+00' AND q.created_at < '2026-12-22 01:00+00'
      AND q.extractor_version='carsandbids-targets:1' AND q.revision_source='extract-cars-and-bids-core'
      AND q.revision_detail#>>'{cab_control_miss_v1,recorded_at}'='2026-12-22T00:36:43.549434+00:00'
      AND q.revision_detail#>>'{cab_control_miss_v1,queue_id}'=q.id::text
      AND q.revision_detail#>>'{cab_control_retry_receipt_v1,listing_url}'=q.listing_url
      AND q.revision_reason='unlinked_capture' AND q.status='revision' AND q.next_action='wait'
      AND q.locked_by IS NULL AND q.locked_at IS NULL AND q.outcome IS NULL AND q.outcome_at IS NULL
      AND q.outcome_detail IS NULL AND NOT q.revision_detail?'cab_retained_resolution_v1'
      AND q.raw_data-'target_id'=coalesce(q.revision_detail#>'{cab_control_retry_receipt_v1,completeness}','{}'::jsonb)
      AND q.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
      AND q.revision_missing=ARRAY['landing','repeat_sale']
    ORDER BY q.id
    FOR UPDATE OF q SKIP LOCKED
  ), bound AS MATERIALIZED (
    SELECT q.*, e.vehicle_id car, e.id evt, a.id auction, o.id ob, e.ended_at, s.id snap, s.html_sha256 digest, s.fetched_at,
           o.extraction_metadata#>'{raw,import_metadata,shared_gallery}' overlap_receipt, e.metadata->'repeat_anchor' anchor,
           v.vin AS serial, v.listing_url AS parent_url, e.metadata->'classified_anchors' AS classified
    FROM pending q
    JOIN public.vehicle_events e ON e.source_platform='cars_and_bids' AND e.source_listing_id=q.lot
      AND e.source_url=q.listing_url AND e.event_status=q.result AND e.event_type='auction'
    JOIN public.vehicles v ON v.id=e.vehicle_id AND v.is_public AND v.listing_kind='vehicle'
      AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    JOIN public.auction_events a ON a.source=e.source_platform AND a.source_listing_id=q.lot AND a.source_url=q.listing_url
      AND a.vehicle_id=e.vehicle_id AND a.outcome=q.result AND a.auction_end_date=e.ended_at
      AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL AND a.price_basis_conflict IS NOT TRUE
    JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(e.metadata->>'auction_observation_id','uuid')
            THEN (e.metadata->>'auction_observation_id')::uuid END
      AND o.vehicle_id=e.vehicle_id AND o.kind='listing' AND o.source_identifier=q.lot AND o.source_url=q.listing_url
      AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
    JOIN public.listing_page_snapshots s ON s.id=q.snapshot_id
      AND s.listing_url IN (q.listing_url,q.listing_url||'/') AND s.success AND s.http_status=200
      AND s.platform='carsandbids' AND s.fetch_method='firecrawl'
    WHERE e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
      AND e.extractor_version='extract-cars-and-bids-core:3' AND e.duplicate_of_event_id IS NULL
      AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL AND e.identity_check IS NULL
      AND coalesce(cardinality(e.source_suspect),0)=0 AND e.price_verification IS NULL AND e.price_basis_conflict IS NOT TRUE
      AND e.metadata->>'withdrawn_at' IS NULL AND e.sale_outcome IS NULL
      AND e.metadata->'post_auction_sale' IS NOT DISTINCT FROM a.raw_data->'post_auction_sale'
      AND e.ended_at<s.fetched_at AND o.observed_at<=e.extracted_at AND e.extracted_at<=now()
      AND e.bid_count=q.bids AND e.comment_count=q.comments AND a.total_bids=q.bids
      AND a.raw_data->>'comments_claimed'=q.comments::text AND a.raw_data->>'photos_claimed'=q.photos::text
      AND a.raw_data->>'bids_claimed'=q.bids::text AND e.current_price=q.amount AND a.high_bid=q.amount
      AND o.structured_data->>'listing_url'=q.listing_url
      AND ((q.result='sold' AND e.final_price=q.amount AND e.sold_at=e.ended_at AND a.winning_bid=q.amount
           AND o.structured_data->>'sale_status'='sold' AND o.structured_data->'sale_price'=to_jsonb(q.amount))
        OR (q.result='reserve_not_met' AND e.final_price IS NULL AND e.sold_at IS NULL AND a.winning_bid IS NULL
           AND o.structured_data->>'sale_status'='not_sold' AND o.structured_data->'high_bid'=to_jsonb(q.amount)))
      AND q.first_receipt->>'kind'='failed' AND q.vehicle_id IS NULL AND o.observed_at=s.fetched_at
      AND e.metadata->>'html_sha256'=s.html_sha256 AND o.extraction_metadata#>>'{raw,html_sha256}'=s.html_sha256
      AND s.fetched_at=CASE WHEN pg_input_is_valid(a.raw_data->>'snapshot_fetched_at','timestamptz')
          THEN (a.raw_data->>'snapshot_fetched_at')::timestamptz END
      AND e.metadata->>'repeat_snapshot_id'=s.id::text AND a.raw_data->>'repeat_event_id'=e.id::text
      AND q.pin=jsonb_build_object('vehicle_id',v.id,'snapshot_id',s.id,'html_sha256',s.html_sha256)
      AND NOT EXISTS (SELECT FROM public.vehicle_events x WHERE x.source_platform=e.source_platform
                        AND x.source_listing_id=q.lot AND x.id<>e.id)
      AND NOT EXISTS (SELECT FROM public.auction_events x WHERE x.source_url=q.listing_url AND x.id<>a.id)
      AND NOT EXISTS (SELECT FROM public.vehicle_observations x WHERE x.vehicle_id=v.id AND x.kind='listing'
                        AND x.source_identifier=q.lot AND x.id<>o.id AND x.is_superseded IS FALSE)
      AND EXISTS (SELECT FROM public.lot_quality_signal l WHERE l.event_id=e.id AND l.method='cab_seller_type_label')
      AND length(s.html)>0 AND encode(sha256(convert_to(s.html,'UTF8')),'hex')=s.html_sha256
      -- The new result belongs to a public, unclaimed car. Its parent
      -- still points to the earlier close or to a separate fixed-price ad.
      AND v.owner_id IS NULL AND v.owner_shop_id IS NULL AND v.user_id IS NULL AND v.uploaded_by IS NULL
      AND v.created_by_user_id IS NULL AND v.ownership_verified IS NOT TRUE AND v.is_for_sale IS NOT TRUE
      AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.winning_bid IS NULL
      AND e.metadata->>'post_auction_sale' IS NULL AND e.metadata->>'seed_snapshot_id' IS NULL
      AND ((q.shared>0 AND v.status='active' AND v.sale_status='not_sold' AND v.high_bid=9000
          AND v.auction_status='ended' AND v.auction_outcome='reserve_not_met' AND v.asking_price IS NULL
          AND v.year=1979 AND length(v.vin)=13 AND o.structured_data->>'vin' IS NULL
          AND o.extraction_metadata#>>'{raw,import_metadata,printed_chassis}'=v.vin
          AND e.metadata->'classified_anchors' IS NULL
          AND e.metadata#>>'{repeat_anchor,listing_id}'='KVmlaqmx')
        OR (q.shared=0 AND v.status='discovered' AND v.sale_status='available'
          AND v.high_bid IS NULL AND v.auction_status IS NULL AND v.auction_outcome IS NULL
          AND v.asking_price=q.ask AND length(v.vin)=17 AND o.structured_data->>'vin'=v.vin
          AND e.metadata->'repeat_anchor' IS NULL
          AND e.metadata->'classified_anchors'=o.extraction_metadata#>'{raw,import_metadata,classified_anchors}'
          AND jsonb_typeof(e.metadata->'classified_anchors')='array'))
  ), paired AS MATERIALIZED (
    SELECT b.* FROM bound b
    WHERE (SELECT count(*) FROM public.vehicle_events x WHERE x.vehicle_id=b.car AND x.id<>b.evt)=greatest(b.ads,1)
      AND (SELECT count(*) FROM public.auction_events x WHERE x.vehicle_id=b.car AND x.id<>b.auction)
          =CASE WHEN b.ads=0 THEN 1 ELSE 0 END
      AND CASE WHEN b.ads=0 THEN EXISTS (
        SELECT FROM public.vehicle_events z
        JOIN public.auction_events a0 ON a0.vehicle_id=z.vehicle_id AND a0.id::text=b.anchor->>'auction_id'
           AND a0.source=z.source_platform AND a0.source_listing_id=z.source_listing_id AND a0.source_url=z.source_url
           AND a0.outcome='reserve_not_met' AND a0.high_bid=z.high_bid AND a0.auction_end_date=z.ended_at
           AND a0.winning_bid IS NULL AND a0.duplicate_of IS NULL AND a0.price_basis_conflict IS NOT TRUE
        JOIN public.listing_page_snapshots s0 ON s0.id=CASE WHEN pg_input_is_valid(b.anchor->>'snapshot_id','uuid')
               THEN (b.anchor->>'snapshot_id')::uuid END AND s0.listing_url IN (z.source_url,z.source_url||'/')
           AND s0.success AND s0.http_status=200 AND s0.platform='carsandbids' AND s0.fetch_method='firecrawl'
           AND s0.html_sha256=b.anchor->>'html_sha256' AND s0.fetched_at>z.ended_at
           AND length(s0.html)>0 AND encode(sha256(convert_to(s0.html,'UTF8')),'hex')=s0.html_sha256
        WHERE z.vehicle_id=b.car AND z.id::text=b.anchor->>'event_id' AND z.source_url=b.parent_url
          AND z.source_platform='cars_and_bids' AND z.source_listing_id=b.anchor->>'listing_id'
          AND z.event_status='reserve_not_met' AND z.sale_outcome='bid_to' AND z.high_bid=z.current_price
          AND z.high_bid=9000 AND z.sold_at IS NULL AND z.final_price IS NULL AND z.ended_at<b.ended_at
          AND z.price_basis_conflict IS NOT TRUE AND z.metadata->>'withdrawn_at' IS NULL
          AND z.duplicate_of_event_id IS NULL AND z.merged_from_vehicle_id IS NULL)
      ELSE jsonb_array_length(b.classified)=b.ads AND (
        SELECT count(*)=b.ads AND count(DISTINCT z.id)=b.ads AND count(DISTINCT z.source_listing_id)=b.ads
          AND count(*) FILTER (WHERE b.parent_url='https://ebay.com/itm/'||z.source_listing_id AND z.current_price=b.ask)=1
        FROM jsonb_array_elements(b.classified) x(pin)
        JOIN public.vehicle_events z ON z.vehicle_id=b.car AND z.id::text=pin->>'event_id'
          AND z.source_platform='ebay_motors' AND z.event_type='listing' AND z.source_listing_id=pin->>'listing_id'
          AND z.source_url='https://www.ebay.com/itm/'||z.source_listing_id AND z.event_status IN ('active','ended')
          AND z.metadata->>'price_kind'='buy_it_now' AND z.currency_code='USD' AND z.current_price>0
          AND z.metadata->>'listing_vin'=b.serial AND z.metadata->>'snapshot_id'=pin->>'snapshot_id'
          AND z.metadata->>'observation_id'=pin->>'observation_id' AND z.high_bid IS NULL
          AND z.final_price IS NULL AND z.sold_at IS NULL AND z.sale_outcome IS NULL AND z.sale_truth_role IS NULL
          AND z.duplicate_of_event_id IS NULL AND z.merged_from_vehicle_id IS NULL AND z.identity_check IS NULL
          AND z.metadata->>'withdrawn_at' IS NULL AND z.price_basis_conflict IS NOT TRUE
        JOIN public.listing_page_snapshots s0 ON s0.id=CASE WHEN pg_input_is_valid(pin->>'snapshot_id','uuid')
                THEN (pin->>'snapshot_id')::uuid END AND s0.listing_url=z.source_url
          AND s0.success AND s0.http_status=200 AND s0.platform=z.source_platform AND s0.fetch_method='ebay_browse_getItem'
          AND s0.html_sha256=pin->>'html_sha256' AND length(s0.html)>0
          AND encode(sha256(convert_to(s0.html,'UTF8')),'hex')=s0.html_sha256
        JOIN public.vehicle_observations o0 ON o0.id=CASE WHEN pg_input_is_valid(pin->>'observation_id','uuid')
              THEN (pin->>'observation_id')::uuid END AND o0.vehicle_id=b.car AND o0.is_superseded IS FALSE
          AND o0.source_url=z.source_url AND o0.source_identifier=z.source_listing_id AND o0.kind='listing'
          AND o0.extraction_method='ebay_browse_api_v1' AND o0.observed_at=s0.fetched_at
          AND o0.structured_data->>'vin'=b.serial AND o0.extraction_metadata#>>'{raw,snapshot_id}'=s0.id::text
          AND o0.extraction_metadata#>>'{raw,price,kind}'='buy_it_now'
          AND o0.extraction_metadata#>'{raw,price,amount}'=to_jsonb(z.current_price)
      ) END
  ), measured AS MATERIALIZED (
    SELECT b.*, thread.*, linked.*, direct.photos_here, shared.photos_reused
    FROM paired b
    CROSS JOIN LATERAL (
      SELECT count(*) FILTER(WHERE c.bid_amount IS NULL) messages, count(*) FILTER(WHERE c.bid_amount IS NOT NULL) bid_rows,
             count(DISTINCT c.source_comment_id) distinct_items
      FROM public.auction_comments c WHERE c.vehicle_id=b.car AND c.auction_event_id=b.auction
    ) thread
    CROSS JOIN LATERAL (
      SELECT count(*) active_bids, count(DISTINCT z.source_comment_id) FILTER(WHERE c.id IS NOT NULL) matched_bids,
             max(z.bid_amount) peak
      FROM public.external_auction_bids z LEFT JOIN public.auction_comments c ON c.id=z.auction_comment_id
        AND c.vehicle_id=z.vehicle_id AND c.auction_event_id=z.auction_event_id
        AND c.source_comment_id=z.source_comment_id AND c.bid_amount=z.bid_amount
      WHERE z.vehicle_id=b.car AND z.auction_event_id=b.auction AND z.superseded_by IS NULL
    ) linked
    CROSS JOIN LATERAL (
      -- Never rescan this gallery once per shared position. An ineligible
      -- duplicate still rules out a claim that its only link is on the other page.
      SELECT count(DISTINCT i.image_url) FILTER (WHERE public.vehicle_image_gallery_eligible(i)
                 AND i.superseded_by IS NULL) photos_here,
        coalesce(array_agg(i.image_url) FILTER (WHERE b.shared>0 AND i.image_url IS NOT NULL),
                 ARRAY[]::text[]) seen
      FROM public.vehicle_images i
      WHERE i.vehicle_id=b.car AND i.exif_data->>'source_url'=b.listing_url
    ) direct
    -- On a relist, each photo might already belong to a different dated
    -- gallery of this same car. Only count the exact double-page witness.
    CROSS JOIN LATERAL (
      SELECT CASE WHEN count(*)=count(DISTINCT i.image_url) AND count(*)=count(DISTINCT pos.sequence)
          AND count(*)=count(DISTINCT pos.counterpart_sequence) THEN count(*) ELSE -1 END photos_reused
      FROM jsonb_to_recordset(CASE WHEN jsonb_typeof(b.overlap_receipt->'images')='array'
                                 THEN b.overlap_receipt->'images' ELSE '[]' END)
          pos(image_id text,url text,sequence text,counterpart_sequence text)
      JOIN public.vehicle_images i ON i.id=CASE WHEN pg_input_is_valid(pos.image_id,'uuid') THEN pos.image_id::uuid END
         AND i.vehicle_id=b.car AND i.image_url=pos.url AND i.superseded_by IS NULL AND public.vehicle_image_gallery_eligible(i)
      JOIN public.vehicle_events other ON other.id=CASE WHEN pg_input_is_valid(b.anchor->>'event_id','uuid')
                  THEN (b.anchor->>'event_id')::uuid END AND other.vehicle_id=b.car AND other.source_url<>b.listing_url
         AND other.source_url=i.exif_data->>'source_url' AND other.source_url=b.overlap_receipt#>>'{counterpart,url}'
         AND other.source_platform='cars_and_bids' AND other.source_listing_id=b.anchor->>'listing_id'
         AND other.duplicate_of_event_id IS NULL AND other.metadata->>'withdrawn_at' IS NULL
      WHERE b.shared>0 AND b.overlap_receipt->>'method'='cab_gallery_appearances_v1'
        AND b.overlap_receipt->>'snapshot_id'=b.snap::text AND (b.overlap_receipt->'counterpart')-'url'=b.anchor
        AND pos.sequence ~ '^[1-9][0-9]{0,4}$' AND pos.counterpart_sequence ~ '^[1-9][0-9]{0,4}$'
        AND i.image_url<>ALL(direct.seen)
    ) shared
  ), checked AS (
    SELECT m.* FROM measured m
    WHERE messages=comments AND bid_rows=bids AND messages+bid_rows=distinct_items
      AND active_bids=bids AND matched_bids=bids AND peak=amount
      AND photos_reused=shared AND photos_here+photos_reused=photos
      AND CASE WHEN shared=0 THEN overlap_receipt IS NULL
               WHEN jsonb_typeof(overlap_receipt->'images')='array' THEN jsonb_array_length(overlap_receipt->'images')=shared
               ELSE false END
  )
  SELECT * FROM checked ORDER BY id
  LOOP
    counts:=jsonb_build_object('comments_claimed',r.comments,'bids_claimed',r.bids,'photos_claimed',r.photos,
      'comments_parsed',r.comments,'bids_parsed',r.bids,
      'comments_landed',r.comments,'bids_landed',r.bids,'photos_landed',r.photos);
    result:=jsonb_build_object(
      'method','cab_paired_appearance_v1','checked_at',now(),'queue_id',r.id,'listing_url',r.listing_url,
      'vehicle_id',r.car,'snapshot_id',r.snap,'html_sha256',r.digest,'captured_at',r.fetched_at,
      'observation_id',r.ob,'vehicle_event_id',r.evt,'auction_event_id',r.auction,'ended_at',r.ended_at,
      'outcome',r.result,'amount',r.amount,'completeness',counts,'shared_photos',r.shared,
      'flagged_comments',0,'status','verified','missing',ARRAY[]::text[],
      'paired_evidence',coalesce(r.anchor,r.classified));
    before_change:=jsonb_build_object('raw_data',r.raw_data,'vehicle_id',r.vehicle_id,'snapshot_id',r.snapshot_id,
      'revision_missing',r.revision_missing,'revision_reason',r.revision_reason,'error_message',r.error_message,
      'processed_at',r.processed_at,'next_action',r.next_action,'updated_at',r.updated_at);
    UPDATE public.import_queue SET vehicle_id=r.car, snapshot_id=r.snap,
      processed_at=now(), updated_at=now(), raw_data=r.raw_data||counts,
      revision_detail=r.revision_detail||jsonb_build_object('cab_retained_resolution_v1',
         jsonb_build_object('before',before_change,'receipt',result)),
      revision_missing=ARRAY[]::text[], error_message=NULL
    WHERE id=r.id AND status='revision' AND outcome IS NULL AND locked_by IS NULL AND locked_at IS NULL
      AND revision_detail=r.revision_detail AND updated_at IS NOT DISTINCT FROM r.updated_at;
    IF NOT FOUND THEN RAISE EXCEPTION 'Retained receipt changed for %',r.lot; END IF;
    PERFORM public.resolve_revision_item(r.id,'landed_whole',result);
    whole:=whole+1;
  END LOOP;
  RAISE NOTICE 'Cars & Bids paired appearances checked, % complete',whole;
END
$repair$;
COMMIT;
