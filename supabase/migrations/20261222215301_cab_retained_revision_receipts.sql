-- Reconcile a reviewed set of control-miss revisions with the retained writer's receipts.
-- No worker impersonation or new dispatch. Keep the prior failure and the new evidence.
-- Queue outcome changes go through the existing resolver. No testimony changes.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
SET LOCAL timezone='UTC';
-- Each statement sees at most four reviewed lots in deterministic order.
-- Keep one transaction for all receipts, including on any timeout.
CREATE FUNCTION pg_temp.check_retained_revision_page(first_item integer)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $repair$
DECLARE
  r record;
  why text;
  missing text[];
  counts jsonb;
  result jsonb;
  before_change jsonb;
  whole integer:=0;
  held integer:=0;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.resolve_revision_item(uuid,text,jsonb)'::regprocedure
                 AND md5(prosrc)='d7b733e38e3dbab9918927daf2789905') THEN
    RAISE EXCEPTION 'Revision resolver changed since review'; END IF;
  -- Skip unrelated, locked, previously reconciled and changed rows. The expected
  -- counts below were read from each retained page. A manifest is never itself a receipt.
  FOR r IN
  WITH reviewed(lot,reason,result,amount,comments,bids,photos,read_comments,read_bids,read_photos,shared,flagged) AS (
    VALUES
      ('30QQXkpM','thin_landing','sold',69000,78,16,93,77,16,93,0,1),
      ('35bdwmxJ','thin_landing','sold',13999,27,47,201,27,47,201,0,0),
      ('37MXPnA0','unlinked_capture','sold',31251,51,54,97,51,54,97,94,0),
      ('37vEen7D','thin_landing','sold',25500,27,46,100,26,46,100,0,1),
      ('3BDORDp4','unlinked_capture','sold',7700,22,20,83,22,20,83,0,0),
      ('3ODqgVVY','other','reserve_not_met',12850,30,30,87,30,30,87,0,0),
      ('3g40wWB1','other','sold',5700,40,25,98,40,25,98,0,0),
      ('3g5V1X78','thin_landing','reserve_not_met',17000,59,17,241,58,17,241,0,1),
      ('3gA04kAb','unlinked_capture','sold',4700,17,19,164,17,19,164,0,0),
      ('3oOy4oDV','thin_landing','sold',76000,26,24,123,25,24,123,0,1),
      ('3ojmnMNa','other','sold',17000,4,31,87,4,31,87,0,0),
      ('3oll7q8o','other','reserve_not_met',10977,61,40,45,61,40,45,0,0),
      ('3qWX7x2z','thin_landing','reserve_not_met',15950,19,29,70,18,29,70,0,1),
      ('3vAla65M','thin_landing','reserve_not_met',13000,18,18,89,18,18,89,0,0),
      ('3vM4NaqB','thin_landing','reserve_not_met',284000,56,33,225,56,33,225,0,0),
      ('3y78GQVR','thin_landing','reserve_not_met',7800,58,30,146,57,30,146,0,1),
      ('3yZdAbQM','thin_landing','reserve_not_met',401000,47,41,125,47,41,125,0,0),
      ('3znexQ4d','other','sold',43000,40,35,86,40,35,86,0,0),
      ('925XPVEE','other','sold',80500,30,15,120,30,15,120,0,0),
      ('92LNJEN4','other','sold',10700,23,44,106,23,44,106,0,0),
      ('92qa4L7x','unlinked_capture','sold',3200,33,24,85,33,24,85,0,0),
      ('98q8q0Mv','other','sold',48750,45,16,91,45,16,91,0,0),
      ('9AmzMG59','other','reserve_not_met',29250,15,19,83,15,19,83,0,0),
      ('9WdlRMy1','other','reserve_not_met',13250,17,27,145,17,27,145,0,0),
      ('9WdmXxvV','other','sold',10500,35,49,117,35,49,117,0,0),
      ('9X2vk7Oj','thin_landing','sold',4355,21,22,149,20,22,149,0,1),
      ('9Xqvl77l','thin_landing','reserve_not_met',17500,35,30,109,34,30,109,0,1),
      ('9Xx4YB8g','other','sold',45000,28,8,114,28,8,114,0,0),
      ('9aYoDZjo','other','sold',70000,18,29,121,18,29,121,0,0),
      ('9lEXY4qM','other','reserve_not_met',20500,75,54,125,75,54,125,0,0),
      ('9lRg2z5Z','other','sold',20500,33,16,76,33,16,76,0,0),
      ('9ledL0aG','other','sold',35000,21,17,99,21,17,99,0,0),
      ('9nd2OvJB','thin_landing','sold',8295,61,49,83,60,49,83,0,1),
      ('9nv2Pap9','other','sold',38500,17,45,158,17,45,158,0,0),
      ('K144kmo0','other','sold',9500,59,25,144,59,25,144,0,0),
      ('K1GbxYw7','unlinked_capture','sold',6400,26,33,70,26,33,70,0,0),
      ('K1ZbAdXj','thin_landing','sold',38750,77,58,93,77,58,93,0,0),
      ('K1wbGdRd','thin_landing','sold',5650,14,12,145,14,12,143,0,0),
      ('KDLz80jG','other','reserve_not_met',17000,24,42,177,24,42,177,0,0),
      ('KV82AVl9','thin_landing','reserve_not_met',21500,46,26,252,45,26,252,0,1),
      ('KVDnQBMz','thin_landing','reserve_not_met',32500,46,58,223,44,58,223,0,2),
      ('KVWelojz','thin_landing','sold',45000,117,30,119,105,30,119,0,12),
      ('KYbka2Qw','other','sold',34500,30,30,105,30,30,105,0,0),
      ('KYxky20v','thin_landing','sold',10899,27,31,35,27,31,34,0,0),
      ('KZQPYvpG','unlinked_capture','sold',47672,35,81,127,35,81,127,0,0),
      ('KdADNgzv','other','reserve_not_met',21000,59,19,116,59,19,116,0,0),
      ('Km1wlegY','other','sold',67500,13,37,123,13,37,123,0,0),
      ('KmNwmemN','other','reserve_not_met',22000,36,35,123,36,35,123,0,0),
      ('KmYJJDGd','other','sold',30300,32,56,179,32,56,179,0,0),
      ('KmYbxGbY','other','sold',32650,25,27,85,25,27,85,0,0),
      ('KmoJGD2e','other','sold',93500,58,54,152,58,54,152,0,0),
      ('rGMbd1vN','thin_landing','sold',5600,43,9,59,20,0,59,0,0),
      ('rGzbwW2o','thin_landing','reserve_not_met',50000,11,51,150,11,51,150,0,0),
      ('rJAGq2Pz','thin_landing','reserve_not_met',11350,22,23,96,21,23,96,0,1),
      ('rJoYwmNw','thin_landing','sold',7300,26,57,110,25,57,110,0,1),
      ('rNAYp8B4','other','sold',10100,6,7,56,6,7,56,0,0),
      ('rbjEZ6Dy','thin_landing','reserve_not_met',114400,78,38,196,76,38,196,0,2),
      ('rjRV5Ax7','other','reserve_not_met',23500,22,29,185,22,29,185,0,0),
      ('rjqpDB8o','other','reserve_not_met',26999,35,41,76,33,41,76,0,2),
      ('rkQ2YqbL','unlinked_capture','sold',7100,30,23,65,30,23,65,0,0),
      ('rkVPNz4b','other','sold',110000,54,33,103,54,33,103,0,0),
      ('rkp2gzXQ','other','reserve_not_met',30000,30,27,179,30,27,179,0,0),
      ('rwOoRWlp','other','reserve_not_met',56017,22,35,55,22,35,55,0,0),
      ('rweoNWbM','thin_landing','reserve_not_met',28828,41,35,110,40,35,110,0,1),
      ('rxAvzdQz','thin_landing','sold',40250,46,38,136,45,38,136,0,1),
      ('rxQnW84W','thin_landing','sold',4088,72,11,59,71,11,59,0,1),
      ('rxRvld0V','thin_landing','sold',11500,43,54,162,42,54,162,0,1),
      ('rxeBjLB9','parser_gap','sold',251033,206,100,198,205,100,198,0,1)
  ), pending AS MATERIALIZED (
    SELECT q.id, q.listing_url, q.vehicle_id, q.snapshot_id, q.raw_data, q.revision_missing, q.revision_reason,
           q.revision_detail, q.error_message, q.processed_at, q.updated_at, q.next_action,
           q.revision_detail->'cab_control_retry_receipt_v1' first_receipt, q.revision_detail->'repeat_pin' pin,
           review.*
    FROM (SELECT * FROM reviewed ORDER BY lot COLLATE "C" LIMIT 4 OFFSET first_item) review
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
      AND q.revision_reason=review.reason AND q.status='revision' AND q.next_action='wait'
      AND q.locked_by IS NULL AND q.locked_at IS NULL AND q.outcome IS NULL AND q.outcome_at IS NULL
      AND q.outcome_detail IS NULL AND NOT q.revision_detail?'cab_retained_resolution_v1'
      AND q.raw_data-'target_id'=coalesce(q.revision_detail#>'{cab_control_retry_receipt_v1,completeness}','{}'::jsonb)
      AND q.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
      AND cardinality(q.revision_missing)>0 AND q.revision_missing <@ CASE review.reason
        WHEN 'thin_landing' THEN ARRAY['comments','bids','photos']
        WHEN 'unlinked_capture' THEN ARRAY['landing','repeat_sale']
        ELSE ARRAY['landing'] END
    ORDER BY q.id
    FOR UPDATE OF q SKIP LOCKED
  ), bound AS MATERIALIZED (
    SELECT q.*, e.vehicle_id car, e.id evt, a.id auction, o.id ob, e.ended_at, s.id snap, s.html_sha256 digest, s.fetched_at,
           o.extraction_metadata#>'{raw,import_metadata,shared_gallery}' overlap_receipt, e.metadata->'repeat_anchor' anchor
    FROM pending q
    JOIN public.vehicle_events e ON e.source_platform='cars_and_bids' AND e.source_listing_id=q.lot
      AND e.source_url=q.listing_url AND e.event_status=q.result AND e.event_type='auction'
    JOIN public.vehicles v ON v.id=e.vehicle_id AND v.is_public AND v.status='active' AND v.listing_kind='vehicle'
      AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    JOIN public.auction_events a ON a.source=e.source_platform AND a.source_listing_id=q.lot AND a.source_url=q.listing_url
      AND a.vehicle_id=e.vehicle_id AND a.outcome=q.result AND a.auction_end_date=e.ended_at
      AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL AND a.price_basis_conflict IS NOT TRUE
    CROSS JOIN LATERAL (VALUES(
      coalesce(q.first_receipt->>'observation_id',e.metadata->>'auction_observation_id'),
      coalesce(e.metadata->>'seed_snapshot_id',e.metadata->>'repeat_snapshot_id',q.snapshot_id::text)
    )) k(oid,sid)
    JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(k.oid,'uuid') THEN k.oid::uuid END
      AND o.vehicle_id=e.vehicle_id AND o.kind='listing' AND o.source_identifier=q.lot AND o.source_url=q.listing_url
      AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
    JOIN public.listing_page_snapshots s ON s.id=CASE WHEN pg_input_is_valid(k.sid,'uuid') THEN k.sid::uuid END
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
      AND ((q.reason='thin_landing' AND q.first_receipt->>'kind'='landed' AND q.vehicle_id=e.vehicle_id
            AND q.first_receipt->>'vehicle_id'=e.vehicle_id::text AND q.first_receipt->>'outcome'=q.result
            AND q.first_receipt->>'snapshot_id'=s.id::text AND q.snapshot_id=s.id
            AND o.observed_at BETWEEN s.fetched_at AND s.fetched_at+interval '6 seconds')
        OR (q.first_receipt->>'kind'='failed' AND q.vehicle_id IS NULL
            AND e.metadata->>'auction_observation_id'=o.id::text AND o.observed_at=s.fetched_at
            AND e.metadata->>'html_sha256'=s.html_sha256 AND o.extraction_metadata#>>'{raw,html_sha256}'=s.html_sha256
            AND s.fetched_at=CASE WHEN pg_input_is_valid(a.raw_data->>'snapshot_fetched_at','timestamptz')
                THEN (a.raw_data->>'snapshot_fetched_at')::timestamptz END
            AND ((q.reason IN ('other','parser_gap') AND q.snapshot_id IS NULL AND e.metadata->>'seed_snapshot_id'=s.id::text
                  AND a.raw_data->>'seed_event_id'=e.id::text AND a.raw_data->>'seed_snapshot_id'=s.id::text)
              OR (q.reason='unlinked_capture' AND q.snapshot_id=s.id AND e.metadata->>'repeat_snapshot_id'=s.id::text
                  AND a.raw_data->>'repeat_event_id'=e.id::text AND q.pin->>'vehicle_id'=e.vehicle_id::text
                  AND q.pin->>'snapshot_id'=s.id::text AND q.pin->>'html_sha256'=s.html_sha256))))
      AND NOT EXISTS (SELECT FROM public.vehicle_events x WHERE x.source_platform=e.source_platform
                        AND x.source_listing_id=q.lot AND x.id<>e.id)
      AND NOT EXISTS (SELECT FROM public.auction_events x WHERE x.source_url=q.listing_url AND x.id<>a.id)
      AND NOT EXISTS (SELECT FROM public.vehicle_observations x WHERE x.vehicle_id=v.id AND x.kind='listing'
                        AND x.source_identifier=q.lot AND x.id<>o.id AND x.is_superseded IS FALSE)
      AND EXISTS (SELECT FROM public.lot_quality_signal l WHERE l.event_id=e.id AND l.method='cab_seller_type_label')
      AND length(s.html)>0 AND encode(sha256(convert_to(s.html,'UTF8')),'hex')=s.html_sha256
      AND (q.flagged=0 OR length(s.html)-length(replace(s.html,'class="flagged-comment"',''))=
                           q.flagged*length('class="flagged-comment"'))
  ), measured AS MATERIALIZED (
    SELECT b.*, thread.*, linked.*, direct.photos_here, shared.photos_reused
    FROM bound b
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
    WHERE messages=read_comments AND bid_rows=read_bids AND messages+bid_rows=distinct_items
      AND active_bids=bid_rows AND matched_bids=active_bids AND (peak=amount OR (peak IS NULL AND read_bids=0))
      AND photos_reused=shared AND photos_here+photos_reused=read_photos
      AND CASE WHEN shared=0 THEN overlap_receipt IS NULL
               WHEN jsonb_typeof(overlap_receipt->'images')='array' THEN jsonb_array_length(overlap_receipt->'images')=shared
               ELSE false END
      AND comments>=read_comments+flagged AND bids>=read_bids AND photos>=read_photos
      AND comments>=0 AND photos>0 AND bids>0 AND amount>0
  )
  SELECT * FROM checked ORDER BY id
  LOOP
    missing:=array_remove(ARRAY[
      CASE WHEN r.read_bids<>r.bids THEN 'bids' END,
      CASE WHEN r.read_comments<>r.comments THEN 'comments' END,
      CASE WHEN r.read_photos<>r.photos THEN 'photos' END
    ],NULL);
    why:=CASE
      WHEN cardinality(missing)=0 THEN 'verified'
      WHEN r.flagged>0 AND r.read_comments+r.flagged=r.comments AND missing=ARRAY['comments'] THEN 'moderated_comments'
      WHEN r.lot='K1wbGdRd' AND missing=ARRAY['photos'] THEN 'repeated_photo_positions'
      WHEN r.lot='KYxky20v' AND missing=ARRAY['photos'] THEN 'foreign_photo'
      WHEN r.lot='rGMbd1vN' AND missing=ARRAY['bids','comments'] THEN 'thread_preview'
    END;
    IF why IS NULL THEN RAISE EXCEPTION 'Unexpected retained count gap for %',r.lot; END IF;
    counts:=jsonb_build_object('comments_claimed',r.comments,'bids_claimed',r.bids,'photos_claimed',r.photos,
      'comments_parsed',r.read_comments,'bids_parsed',r.read_bids,
      'comments_landed',r.read_comments,'bids_landed',r.read_bids,'photos_landed',r.read_photos);
    result:=jsonb_build_object(
      'method','cab_retained_resolution_v1','checked_at',now(),'queue_id',r.id,'listing_url',r.listing_url,
      'vehicle_id',r.car,'snapshot_id',r.snap,'html_sha256',r.digest,'captured_at',r.fetched_at,
      'observation_id',r.ob,'vehicle_event_id',r.evt,'auction_event_id',r.auction,'ended_at',r.ended_at,
      'outcome',r.result,'amount',r.amount,'completeness',counts,'shared_photos',r.shared,
      'flagged_comments',r.flagged,'status',why,'missing',missing);
    before_change:=jsonb_build_object('raw_data',r.raw_data,'vehicle_id',r.vehicle_id,'snapshot_id',r.snapshot_id,
      'revision_missing',r.revision_missing,'revision_reason',r.revision_reason,'error_message',r.error_message,
      'processed_at',r.processed_at,'next_action',r.next_action,'updated_at',r.updated_at);
    UPDATE public.import_queue SET vehicle_id=r.car, snapshot_id=r.snap,
      processed_at=now(), updated_at=now(), raw_data=r.raw_data||counts,
      revision_detail=r.revision_detail||jsonb_build_object('cab_retained_resolution_v1',
         jsonb_build_object('before',before_change,'receipt',result)),
      revision_missing=missing,
      revision_reason=CASE WHEN cardinality(missing)=0 THEN r.revision_reason ELSE 'thin_landing' END,
      error_message=CASE WHEN cardinality(missing)>0 THEN 'Retained C&B auction: '||why ELSE NULL END
    WHERE id=r.id AND status='revision' AND outcome IS NULL AND locked_by IS NULL AND locked_at IS NULL
      AND revision_detail=r.revision_detail AND updated_at IS NOT DISTINCT FROM r.updated_at;
    IF NOT FOUND THEN RAISE EXCEPTION 'Retained receipt changed for %',r.lot; END IF;
    IF cardinality(missing)=0 THEN
      PERFORM public.resolve_revision_item(r.id,'landed_whole',result);
      whole:=whole+1;
    ELSE
      held:=held+1;
    END IF;
  END LOOP;
  RAISE NOTICE 'Cars & Bids from offset %, % whole and % with explicit gaps',first_item,whole,held;
END
$repair$;

-- Limit the input before matching queue rows. Skipping a lease, resolving
-- a record or finding changed evidence never moves the next page.
SELECT pg_temp.check_retained_revision_page(0);
SELECT pg_temp.check_retained_revision_page(4);
SELECT pg_temp.check_retained_revision_page(8);
SELECT pg_temp.check_retained_revision_page(12);
SELECT pg_temp.check_retained_revision_page(16);
SELECT pg_temp.check_retained_revision_page(20);
SELECT pg_temp.check_retained_revision_page(24);
SELECT pg_temp.check_retained_revision_page(28);
SELECT pg_temp.check_retained_revision_page(32);
SELECT pg_temp.check_retained_revision_page(36);
SELECT pg_temp.check_retained_revision_page(40);
SELECT pg_temp.check_retained_revision_page(44);
SELECT pg_temp.check_retained_revision_page(48);
SELECT pg_temp.check_retained_revision_page(52);
SELECT pg_temp.check_retained_revision_page(56);
SELECT pg_temp.check_retained_revision_page(60);
SELECT pg_temp.check_retained_revision_page(64);
DROP FUNCTION pg_temp.check_retained_revision_page(integer);
COMMIT;
