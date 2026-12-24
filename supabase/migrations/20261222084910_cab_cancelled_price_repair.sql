-- Two retained listings showed Auction Canceled. Their original extract
-- carried a price from a recommendation instead. Keep the observations,
-- real discussion and individual bids. Only the incorrect claims change.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';

-- Match the whole episode and the pending field claim before taking action.
-- Later evidence, ownership, prior correction or a changed capture holds it.
CREATE OR REPLACE FUNCTION pg_temp.correct_cancelled_lot_prices(p_manifest jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp AS $apply$
DECLARE
  item record;
  applied integer := 0;
  cite jsonb;
  receipt jsonb;
  new_episode uuid;
  reason constant text := 'Cars & Bids cancelled the auction. The extracted price belonged to a different listing in the recommendations.';
BEGIN
  IF (jsonb_typeof(p_manifest)='array' AND jsonb_array_length(p_manifest) BETWEEN 1 AND 2) IS NOT TRUE
  THEN RAISE EXCEPTION 'Expected one or two reviewed auction receipts'; END IF;
  IF NOT EXISTS (SELECT FROM pg_index i WHERE i.indexrelid=to_regclass('public.idx_hammer_predictions_external_listing_id')
      AND i.indrelid='public.hammer_predictions'::regclass AND i.indisvalid AND i.indisready)
  THEN RAISE EXCEPTION 'Missing prediction reference index for supersession'; END IF;
  IF md5(pg_get_functiondef('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure))<>'7e1b54acb29e032aa0ee67db9bb811b2'
  THEN RAISE EXCEPTION 'Review changed episode writer before correcting cancellation prices'; END IF;

  FOR item IN
    SELECT x.*,a.source_url AS url,a.updated_at AS last_update,p.fetched_at,o.observed_at,
           v.image_count,v.vin
      FROM jsonb_to_recordset(p_manifest) x(lot text,vehicle uuid,auction uuid,event_id uuid,
            observation uuid,snapshot uuid,sha text,price integer,comments integer,bids integer,evidence uuid,other_lot text)
      JOIN public.vehicles v ON v.id=x.vehicle
      JOIN public.auction_events a ON a.id=x.auction AND a.vehicle_id=v.id
      JOIN public.vehicle_events e ON e.id=x.event_id AND e.vehicle_id=v.id
      JOIN public.vehicle_observations o ON o.id=x.observation AND o.vehicle_id=v.id
      JOIN public.observation_sources s ON s.id=o.source_id AND s.slug='cars-and-bids'
      JOIN public.field_evidence f ON f.id=x.evidence AND f.vehicle_id=v.id
      JOIN public.listing_page_snapshots p ON p.id=x.snapshot
     WHERE a.source='cars_and_bids' AND a.source_listing_id=x.lot
       AND a.source_url LIKE 'https://carsandbids.com/auctions/'||x.lot||'/%'
       AND a.outcome='pending' AND a.auction_end_date IS NULL AND a.total_bids IS NULL
       AND a.starting_bid IS NULL AND a.reserve_disclosed IS FALSE
       AND a.high_bid=x.price AND a.high_bidder IS NULL AND a.winning_bid IS NULL AND a.winning_bidder IS NULL
       AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
       AND a.price_basis IS NULL AND a.price_kind IS NULL AND a.hammer_price IS NULL AND a.gross_price IS NULL
       AND a.raw_data->>'reserve_status'='unknown'
       AND NOT a.raw_data ?| ARRAY['live_stream','post_auction_sale','cab_cancelled_recommendation_v1']
       AND v.listing_url=a.source_url AND lower(rtrim(v.discovery_url,'/'))=lower(a.source_url)
       AND v.status='active' AND v.is_public AND v.listing_kind='vehicle'
       AND v.merged_into_vehicle_id IS NULL AND v.deleted_at IS NULL
       AND v.sale_status='available' AND v.auction_status='ended' AND v.auction_outcome IS NULL
       AND v.reserve_status IS NULL AND v.high_bid=x.price AND v.bid_count IS NULL
       AND v.auction_end_date IS NULL AND v.sale_date IS NULL AND v.asking_price IS NULL
       AND v.sold_price IS NULL AND v.sale_price IS NULL AND v.winning_bid IS NULL
       AND v.current_value IS NULL AND v.bat_sold_price IS NULL AND v.bat_auction_url IS NULL
       AND v.owner_id IS NULL AND v.user_id IS NULL AND v.created_by_user_id IS NULL
       AND v.imported_by IS NULL AND v.uploaded_by IS NULL AND v.ownership_verified IS NOT TRUE
       AND NOT EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
                        WHERE q->>'field' IN ('sale_status','reserve_status','auction_outcome','sale_price','high_bid'))
       AND NOT EXISTS (SELECT FROM public.vehicle_ownerships u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.ownership_verifications u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_user_permissions u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_documents d WHERE d.vehicle_id=v.id)
       AND e.source_url=a.source_url AND e.source_platform=a.source AND e.source_listing_id=x.lot
       AND e.event_status='ended' AND e.event_type='auction' AND e.current_price=x.price
       AND e.sold_at IS NULL AND e.ended_at IS NULL AND e.final_price IS NULL AND e.high_bid IS NULL
       AND e.buyer_identifier IS NULL AND e.buyer_external_identity_id IS NULL AND e.sale_outcome IS NULL
       AND e.price_basis IS NULL AND e.sale_truth_role IS NULL AND e.bid_count=0
       AND e.hammer_price IS NULL AND e.gross_price IS NULL AND e.price_kind IS NULL
       AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL
       AND e.extraction_source='carsandbids_snapshot' AND e.extractor_version='extract-cars-and-bids-core:3'
       AND NOT e.metadata ?| ARRAY['post_auction_sale','clock_locked_by_supersession','episode_supersessions']
       AND o.source_url=a.source_url AND o.source_identifier=x.lot AND o.kind='listing'
       AND o.source_vehicle_event_id IS NULL AND (o.auction_event_id IS NULL OR o.auction_event_id=x.auction)
       AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
       AND o.structured_data->>'auction_status'='ended' AND o.structured_data->>'high_bid'=x.price::text
       AND o.structured_data->>'sale_price' IS NULL AND o.structured_data->>'auction_outcome' IS NULL
       AND (o.extraction_metadata#>>'{raw,source_captured_at}')::timestamptz=o.observed_at
       AND f.field_name='high_bid' AND f.source_type='cars-and-bids' AND f.proposed_value=x.price::text
       AND f.status='pending' AND f.assigned_at IS NULL AND f.derived_from IS NULL
       AND (f.contradicting_signals IS NULL OR f.contradicting_signals='[]'::jsonb)
       AND f.extraction_context='dom_parse via observation-writer:1.0.0'
       AND NOT EXISTS (SELECT FROM public.field_evidence alt WHERE alt.vehicle_id=v.id
                        AND alt.field_name IN ('sale_price','high_bid','sale_status','winning_bid')
                        AND alt.id<>f.id AND alt.status NOT IN ('rejected','superseded'))
       AND p.platform='carsandbids' AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl'
       AND p.listing_url IN (a.source_url,a.source_url||'/') AND p.html_sha256=x.sha
       AND encode(sha256(convert_to(p.html,'UTF8')),'hex')=x.sha
       AND v.created_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
       AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
       AND f.extracted_at BETWEEN o.observed_at AND o.observed_at+interval '2 seconds'
       AND a.scraped_at BETWEEN p.fetched_at AND p.fetched_at+interval '30 seconds'
       AND strpos(p.html,a.source_url||'#"')>0
       AND strpos(p.html,'<span class="value">Auction Canceled</span>')>0
       AND strpos(p.html,'<div class="bid-value">Canceled</div>')>0
       AND strpos(p.html,'href="https://carsandbids.com/auctions/'||x.other_lot||'/')>0
       AND NOT EXISTS (SELECT FROM public.listing_page_snapshots alt
                        WHERE alt.listing_url IN (a.source_url,a.source_url||'/') AND alt.success
                          AND alt.id<>p.id AND alt.fetched_at>=p.fetched_at)
       AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.vehicle_id=v.id AND alt.id<>a.id)
       AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.source=a.source
                        AND alt.source_url IN (a.source_url,a.source_url||'/') AND alt.id<>a.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.vehicle_id=v.id AND alt.id<>e.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.source_platform=e.source_platform
                        AND alt.source_listing_id=x.lot AND alt.id<>e.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_observations alt WHERE alt.source_identifier=x.lot
                        AND alt.kind='listing' AND alt.source_id=o.source_id AND NOT alt.is_superseded AND alt.id<>o.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_observations alt WHERE alt.vehicle_id=v.id
                        AND alt.kind='listing' AND NOT alt.is_superseded AND alt.id<>o.id)
       AND (SELECT count(*)=x.comments AND count(c.source_comment_id)=x.comments
                   AND count(c.bid_amount)=x.bids AND coalesce(max(c.bid_amount),0)<x.price
              FROM public.auction_comments c WHERE c.vehicle_id=v.id AND c.auction_event_id=a.id)
       AND (SELECT count(*)=x.bids AND coalesce(max(b.bid_amount),0)<x.price
              FROM public.external_auction_bids b WHERE b.vehicle_id=v.id AND b.auction_event_id=a.id AND b.superseded_by IS NULL)
       AND NOT EXISTS (SELECT FROM public.classified_asks_live z WHERE z.event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.listing_papers z WHERE z.sell_event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.reported_spend_statements z WHERE z.sell_event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.reported_spend_statements z WHERE z.since_event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_event_listing_mileage z WHERE z.vehicle_event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_events z WHERE z.duplicate_of_event_id=e.id)
       AND NOT EXISTS (SELECT FROM public.external_auction_bids z WHERE z.external_listing_id=e.id)
     ORDER BY v.id
     FOR UPDATE OF v,a,e,f FOR SHARE OF p,o,s
  LOOP
    cite := jsonb_build_object(
      'type','listing_page_snapshot','ref',item.url,'basis','cab_cancelled_recommendation_v1',
      'run_id','cab_cancelled_20261222','lot',item.lot,'lot_row_id',item.auction,
      'snapshot_id',item.snapshot,'sha256',item.sha,'captured_at',item.fetched_at,
      'vehicle_event_id',item.event_id,'listing_observation_id',item.observation,
      'observed_at',item.observed_at,'field_evidence_id',item.evidence,
      'other_lot',item.other_lot,'previous_high_bid',item.price,'previous_outcome','pending',
      'previous_updated_at',item.last_update,'reviewed_at',now());

    -- This is the mutable auction projection. The prior amount, outcome,
    -- source and clock stay on the same row. The episode writer below
    -- independently checks both marks and the other car's exact price.
    UPDATE public.auction_events SET outcome='cancelled',high_bid=NULL,updated_at=now(),
        raw_data=raw_data||jsonb_build_object('cab_cancelled_recommendation_v1',cite)
      WHERE id=item.auction AND outcome='pending' AND high_bid=item.price
        AND updated_at IS NOT DISTINCT FROM item.last_update;
    IF NOT FOUND THEN RAISE EXCEPTION 'Auction changed: %',item.lot; END IF;

    receipt := public.supersede_vehicle_event_episode(item.event_id,
       jsonb_build_object('event_status',jsonb_build_object('expected','ended','value','cancelled'),
                          'current_price',jsonb_build_object('expected',item.price,'value',NULL)),
       cite,reason);
    IF (receipt->>'status'='superseded') IS NOT TRUE THEN
      RAISE EXCEPTION 'Episode correction refused for %: %',item.lot,receipt->>'status';
    END IF;
    new_episode := (receipt->>'replacement_event_id')::uuid;
    cite := cite || jsonb_build_object('replacement_event_id',new_episode,
                                        'superseded_row_id',receipt->'superseded_row_id');

    receipt := public.correct_field_evidence(ARRAY[item.evidence],'rejected',cite,'agent');
    IF (receipt @> '{"ok":true,"changed":1,"already":0,"status":"rejected"}'::jsonb) IS NOT TRUE
    THEN RAISE EXCEPTION 'Pending claim changed: %',item.lot; END IF;

    receipt := public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object(
       'vehicle_id',item.vehicle,'source',cite,'corrections',jsonb_build_object(
         'sale_status',jsonb_build_object('expected','available','value','ended'),
         'high_bid',jsonb_build_object('expected',item.price,'value',NULL)))), 'agent',reason);
    IF (receipt @> '{"ok":true,"vehicles_corrected":1,"fields_corrected":2,"stale":[],"missing":[],"superseded":[]}'::jsonb) IS NOT TRUE
    THEN RAISE EXCEPTION 'Vehicle correction refused: %',item.lot; END IF;

    IF NOT EXISTS (
      SELECT FROM public.vehicles v
        JOIN public.auction_events a ON a.id=item.auction AND a.vehicle_id=v.id AND a.source_url=item.url
        JOIN public.vehicle_events e ON e.id=new_episode AND e.vehicle_id=v.id AND e.source_url=item.url
        JOIN public.vehicle_observations o ON o.id=item.observation AND o.vehicle_id=v.id AND NOT o.is_superseded
        JOIN public.field_evidence f ON f.id=item.evidence AND f.vehicle_id=v.id
        JOIN public.superseded_rows h ON h.row_id=item.event_id AND h.source_table='vehicle_events'
                                       AND h.source->>'replacement_event_id'=new_episode::text
       WHERE v.id=item.vehicle AND v.sale_status='ended' AND v.auction_status='ended'
         AND v.high_bid IS NULL AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.winning_bid IS NULL
         AND v.auction_end_date IS NULL AND v.sale_date IS NULL AND v.listing_url=item.url
         AND v.vin IS NOT DISTINCT FROM item.vin AND v.image_count IS NOT DISTINCT FROM item.image_count
         AND EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
                      WHERE q->>'field'='high_bid' AND q->>'original'=item.price::text
                        AND q->'corrected'='null'::jsonb AND q#>>'{source,sha256}'=item.sha)
         AND a.outcome='cancelled' AND a.high_bid IS NULL AND a.winning_bid IS NULL
         AND a.raw_data#>>'{cab_cancelled_recommendation_v1,sha256}'=item.sha
         AND e.event_status='cancelled' AND e.current_price IS NULL AND e.final_price IS NULL
         AND e.sold_at IS NULL AND e.ended_at IS NULL AND e.source_listing_id=item.lot
         AND h.row_data->>'event_status'='ended' AND (h.row_data->>'current_price')::numeric=item.price
         AND h.source->>'sha256'=item.sha AND h.restored_at IS NULL
         AND o.structured_data->>'high_bid'=item.price::text AND o.observed_at=item.observed_at
         AND f.status='rejected' AND f.proposed_value=item.price::text
         AND f.contradicting_signals#>>'{-1,source,sha256}'=item.sha
         AND (SELECT count(*)=item.comments AND count(c.bid_amount)=item.bids FROM public.auction_comments c
               WHERE c.auction_event_id=a.id AND c.vehicle_id=v.id)
         AND (SELECT count(*)=item.bids FROM public.external_auction_bids b
               WHERE b.auction_event_id=a.id AND b.vehicle_id=v.id AND b.superseded_by IS NULL))
    THEN RAISE EXCEPTION 'Incomplete or inconsistent correction: %',item.lot; END IF;
    applied := applied + 1;
  END LOOP;
  RETURN applied;
END $apply$;

WITH pinned(lot,vehicle,auction,event_id,observation,snapshot,sha,price,comments,bids,evidence,other_lot) AS (VALUES
  ('rGoP7gPE','d3589fd3-81cd-404c-b561-aac7bbf14c54'::uuid,'a24502a6-7273-49e1-8d7c-391e88ed4c8d'::uuid,'5b6b2cd4-adca-440d-8ffe-f8cfc35832d6'::uuid,
   '20ea45fb-6f57-4ce5-9184-90d3d464561c'::uuid,'04440e88-a247-4cac-947a-fe855a9f3cac'::uuid,'01c07456ceb56cc3b5ae1339b19f6c82c0413b5efb2ff250407f23b99af5a03c',
   30000,19,9,'6f88435a-fbf5-4fe4-9b5b-bcde02e92d18'::uuid,'3oyR80q2'),
  ('rwyp0zWZ','e14fad17-88b1-4116-a853-c3c63f920852'::uuid,'30972d07-2309-4a4b-a8ab-2424996b79cd'::uuid,'33203936-55e4-4d0e-9103-f3f4639ba8a1'::uuid,
   'b9d34c77-4f4e-4535-a8a8-acfefe62aca4'::uuid,'efa2be3f-c2e6-43c4-aaa5-309c26926025'::uuid,'bf07da95ae14012957f72a14ba8d0e425b5e4f9f5cec3c290bba77262b9c2f52',
   33000,7,0,'a7d18849-ebb0-41f7-ba42-8b5c54e06f53'::uuid,'3R6WOxGN'))
SELECT pg_temp.correct_cancelled_lot_prices(jsonb_agg(to_jsonb(x))) FROM pinned x;

COMMIT;
