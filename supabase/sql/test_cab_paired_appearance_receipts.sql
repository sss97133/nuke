-- PG17, empty disposable database only. Exercise the exact migration against
-- synthetic control receipts, two earlier auction rows and three fixed asks.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.import_queue') IS NOT NULL THEN RAISE EXCEPTION 'Needs an empty contract database'; END IF;
END $$;
SET timezone='UTC';
CREATE TABLE lots AS
SELECT m.*,gen_random_uuid() qid,gen_random_uuid() car,gen_random_uuid() evt,gen_random_uuid() auction,
  gen_random_uuid() ob,gen_random_uuid() snap,gen_random_uuid() other_event,gen_random_uuid() old_snap,
  gen_random_uuid() prior_sale, 'mock earlier auction' prior_html,
  'https://carsandbids.com/auctions/'||lot||'/example' url, 'https://carsandbids.com/auctions/KVmlaqmx/example' other_url,
  timestamptz '2024-10-15 12:00Z' ended,timestamptz '2024-11-15 12:00Z' fetched,
  'mock capture for '||lot html,repeat('T',CASE WHEN shared>0 THEN 13 ELSE 17 END) serial,
  row_number() OVER () target
FROM (VALUES
    ('3BgOmgbz','sold',13100,57,49,66,66,0,NULL::integer),
    ('KVaeeo40','reserve_not_met',31500,8,11,103,0,1,45995),
    ('rG55BLzd','reserve_not_met',32500,30,6,86,0,2,47000),
    ('Control1','reserve_not_met',32500,30,6,86,0,2,47000)
) m(lot,result,amount,comments,bids,photos,shared,ads,ask);
CREATE TABLE listings AS
SELECT a.*, 'https://www.ebay.com/itm/'||item page,encode(sha256(convert_to(body,'UTF8')),'hex') hash
FROM (SELECT lot,car,serial,n,gen_random_uuid() ad,gen_random_uuid() archive,gen_random_uuid() witness,
  lpad(target::text||n,12,'2') item, 'mock fixed ask '||lot||n body, ask-(n-1)*2000 price,
  fetched-interval '1 day' at_time
  FROM lots CROSS JOIN LATERAL generate_series(1,ads) n) a;
CREATE VIEW sample AS
  SELECT *,encode(sha256(convert_to(html,'UTF8')),'hex') digest,
    CASE WHEN shared>0 THEN jsonb_build_object('event_id',other_event,'auction_id',prior_sale,'snapshot_id',old_snap,
      'html_sha256',encode(sha256(convert_to(prior_html,'UTF8')),'hex'),'listing_id','KVmlaqmx') END anchor,
    (SELECT jsonb_agg(jsonb_build_object('event_id',ad,'snapshot_id',archive,'observation_id',witness,
      'html_sha256',hash,'listing_id',item) ORDER BY n) FROM listings t WHERE t.car=l.car) classified,
    CASE WHEN shared>0 THEN other_url ELSE 'https://ebay.com/itm/'||(SELECT item FROM listings t WHERE t.car=l.car AND n=1) END parent
  FROM lots l;
CREATE VIEW source_targets AS SELECT target id,'cars-and-bids' source_slug,url listing_url FROM sample;
CREATE TABLE import_queue AS
SELECT qid id,'960d1c7f-f711-4f95-9eb5-8e57833f7e0a'::uuid source_id,timestamptz '2026-12-21 20:00+00' created_at,
  'carsandbids-targets:1' extractor_version,'extract-cars-and-bids-core' revision_source,'revision' status,
  'unlinked_capture' revision_reason,'wait' next_action,'first error' error_message,url listing_url,NULL::text locked_by,
  NULL::timestamptz locked_at,NULL::text outcome,NULL::jsonb outcome_detail,NULL::timestamptz outcome_at,
  fetched processed_at,fetched updated_at,snap snapshot_id,NULL::uuid vehicle_id,
  ARRAY['landing','repeat_sale'] revision_missing,
  jsonb_build_object('target_id',target) raw_data,
  jsonb_build_object('cab_control_miss_v1',jsonb_build_object('queue_id',qid,'recorded_at','2026-12-22T00:36:43.549434+00:00'),
    'cab_control_retry_receipt_v1',jsonb_build_object('listing_url',url)||'{"kind":"failed"}'::jsonb,
    'repeat_pin',jsonb_build_object('vehicle_id',car,'html_sha256',digest,'snapshot_id',snap))
  revision_detail FROM sample;
ALTER TABLE public.import_queue ADD PRIMARY KEY(id);
CREATE TABLE original AS SELECT * FROM public.import_queue;
CREATE OR REPLACE FUNCTION public.resolve_revision_item(p_id uuid, p_outcome text, p_detail jsonb DEFAULT '{}'::jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF p_outcome NOT IN ('landed_whole','non_vehicle','dead_page','duplicate_of') THEN
    RAISE EXCEPTION 'resolve_revision_item: outcome % is not landed_whole, non_vehicle, dead_page or duplicate_of', p_outcome;
  END IF;
  UPDATE public.import_queue SET
    status = CASE WHEN p_outcome = 'landed_whole' THEN 'complete' ELSE 'resolved' END,
    outcome = p_outcome, outcome_at = now(), outcome_detail = p_detail,
    locked_by = NULL, locked_at = NULL, updated_at = now()
  WHERE id = p_id;
END $$;

CREATE FUNCTION defect(lot text,kind text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('fixture.'||kind,true)=lot,false)
$$;
CREATE VIEW vehicles AS SELECT car id,true is_public,CASE WHEN ads>0 THEN 'discovered' ELSE 'active' END status,
  'vehicle' listing_kind,NULL::timestamptz deleted_at,NULL::uuid merged_into_vehicle_id,
  NULL::uuid owner_id,NULL::uuid user_id,NULL::uuid uploaded_by,NULL::uuid created_by_user_id,NULL::uuid owner_shop_id,
  defect(lot,'owner') ownership_verified,false is_for_sale,NULL::int sale_price,NULL::int sold_price,NULL::int winning_bid,
  CASE WHEN ads>0 THEN 'available' ELSE 'not_sold' END sale_status,CASE WHEN ads=0 THEN 9000 END high_bid,
  CASE WHEN ads=0 THEN 'ended' END auction_status,CASE WHEN ads=0 THEN 'reserve_not_met' END auction_outcome,
  ask+defect(lot,'stale')::int asking_price,CASE WHEN ads=0 THEN 1979 ELSE 2008 END AS year,serial vin,parent listing_url
  FROM sample;
CREATE VIEW vehicle_events AS
  SELECT evt id,car vehicle_id,'cars_and_bids' source_platform,lot source_listing_id,url source_url,result event_status,
    'auction' event_type,ended ended_at,CASE WHEN result='sold' THEN ended END sold_at,
    amount current_price,CASE WHEN result='sold' THEN amount END final_price,bids bid_count,comments comment_count,
    fetched+interval '8s' extracted_at,'carsandbids_snapshot' extraction_source,'dom_parse' extraction_method,
    'extract-cars-and-bids-core:3' extractor_version,NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id,
    NULL::text sale_truth_role,NULL::text identity_check,NULL::text[] source_suspect,NULL::text price_verification,
    NULL::text sale_outcome,false price_basis_conflict,
    jsonb_strip_nulls(jsonb_build_object('auction_observation_id',ob,'html_sha256',digest,'repeat_snapshot_id',snap,
      'repeat_anchor',anchor,'classified_anchors',classified))
      || CASE WHEN defect(lot,'withdrawn') THEN '{"withdrawn_at":"later"}' ELSE '{}' END::jsonb metadata,
    NULL::int high_bid,'USD' currency_code
  FROM sample
  UNION ALL
  SELECT other_event,car,'cars_and_bids','KVmlaqmx',other_url,'reserve_not_met','auction',ended-interval '2 months',
    NULL,9000,NULL,10,20,fetched,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,
    CASE WHEN NOT defect(lot,'sale') THEN 'bid_to' END,false,'{}',9000,'USD' FROM sample WHERE ads=0
  UNION ALL
  SELECT ad,car,'ebay_motors',item,page,CASE WHEN n=1 THEN 'active' ELSE 'ended' END,'listing',NULL,NULL,price,NULL,
    0,0,at_time,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,false,
    jsonb_build_object('price_kind','buy_it_now','listing_vin',serial,'snapshot_id',archive,'observation_id',witness),
    CASE WHEN defect(lot,'auction') THEN price END,'USD'
  FROM listings WHERE NOT (defect(lot,'missing') AND n=2);
CREATE VIEW auction_events AS
  SELECT auction id,car vehicle_id,'cars_and_bids' source,lot source_listing_id,url source_url,result outcome,ended auction_end_date,
    NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id,false price_basis_conflict,bids total_bids,
    amount high_bid,CASE WHEN result='sold' THEN amount END winning_bid,
    jsonb_build_object('comments_claimed',comments,'bids_claimed',bids,'photos_claimed',photos,'snapshot_fetched_at',fetched,
      'repeat_event_id',evt) raw_data FROM sample
  UNION ALL
  SELECT prior_sale,car,'cars_and_bids','KVmlaqmx',other_url,'reserve_not_met',ended-interval '2 months',
         NULL,NULL,false,10,9000,NULL,'{}' FROM sample WHERE ads=0;
CREATE VIEW listing_page_snapshots AS
  SELECT snap id,url listing_url,true success,200 http_status,'carsandbids' platform,'firecrawl' fetch_method,fetched fetched_at,
    html||CASE WHEN defect(lot,'altered') THEN '!' ELSE '' END html,digest html_sha256 FROM sample
  UNION ALL
  SELECT old_snap,other_url,true,200,'carsandbids','firecrawl',ended-interval '1 month',prior_html,
    anchor->>'html_sha256' FROM sample WHERE ads=0
  UNION ALL
  SELECT archive,page,true,200,'ebay_motors','ebay_browse_getItem',at_time,
    body||CASE WHEN defect(lot,'changed_ad') THEN '!' ELSE '' END,hash FROM listings;
CREATE VIEW lot_quality_signal AS SELECT evt event_id,'cab_seller_type_label' method FROM sample;
CREATE VIEW vehicle_images AS
  SELECT md5(lot||n)::uuid id,car vehicle_id,'https://example.test/'||n image_url,NULL::uuid superseded_by,
    jsonb_build_object('source_url',CASE WHEN n<=shared THEN other_url ELSE url END) exif_data,
    NOT (n=1 AND defect(lot,'photo')) eligible FROM sample CROSS JOIN LATERAL generate_series(1,photos) n
  UNION ALL
  SELECT md5(lot||'held')::uuid,car,'https://example.test/1',NULL::uuid,
    jsonb_build_object('source_url',url),false
    FROM sample WHERE shared>0 AND defect(lot,'same_page');
CREATE FUNCTION vehicle_image_gallery_eligible(vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT ($1).eligible $$;
CREATE VIEW vehicle_observations AS
  SELECT ob id,car vehicle_id,'listing' kind,lot source_identifier,url source_url,'dom_parse' extraction_method,
    defect(lot,'superseded') is_superseded,fetched observed_at,
    jsonb_build_object('vin',CASE WHEN ads>0 OR defect(lot,'modern') THEN serial END,'listing_url',url,'sale_status',CASE WHEN result='sold' THEN 'sold' ELSE 'not_sold' END,
      CASE WHEN result='sold' THEN 'sale_price' ELSE 'high_bid' END,amount) structured_data,
    jsonb_build_object('raw',jsonb_build_object('html_sha256',digest,'import_metadata',CASE WHEN shared=0 THEN
      jsonb_build_object('classified_anchors',CASE WHEN NOT defect(lot,'unbound') THEN classified END) ELSE
      jsonb_build_object('printed_chassis',serial,'shared_gallery',jsonb_build_object('method','cab_gallery_appearances_v1','snapshot_id',snap,
        'counterpart',anchor||jsonb_build_object('url',other_url),'images',
        (SELECT jsonb_agg(jsonb_build_object('image_id',md5(lot||n)::uuid,'url','https://example.test/'||n,
          'sequence',n,'counterpart_sequence',shared+1-n)) FROM generate_series(1,shared) n))) END)) extraction_metadata
  FROM sample
  UNION ALL
  SELECT witness,car,'listing',item,page,'ebay_browse_api_v1',defect(lot,'revoked'),at_time,
    jsonb_build_object('vin',serial),
    jsonb_build_object('raw',jsonb_build_object('snapshot_id',archive,'price',jsonb_build_object(
      'kind','buy_it_now','amount',price+defect(lot,'ad_price')::int))) FROM listings;
CREATE VIEW auction_comments AS
  SELECT md5(lot||n)::uuid id,car vehicle_id,auction auction_event_id,n::text source_comment_id,
    CASE WHEN n<=bids THEN amount+1-n END bid_amount FROM sample CROSS JOIN LATERAL generate_series(1,comments+bids) n;
CREATE VIEW external_auction_bids AS
  SELECT id auction_comment_id,vehicle_id,auction_event_id,
    CASE WHEN defect(source_listing_id,'orphan') AND source_comment_id='1' THEN 'other' ELSE source_comment_id END source_comment_id,
    bid_amount,NULL::uuid superseded_by FROM auction_comments c JOIN
    (SELECT car,lot source_listing_id FROM sample) s ON s.car=c.vehicle_id WHERE c.bid_amount IS NOT NULL;
-- Each failure layer must hold all three receipts. The fourth lot is
-- intentionally outside the manifest and remains a revision throughout.
UPDATE import_queue SET locked_by='worker' WHERE listing_url LIKE '%/3BgOmgbz/%';
UPDATE import_queue SET next_action='relink' WHERE listing_url LIKE '%/KVaeeo40/%';
UPDATE import_queue SET revision_missing=ARRAY['different'] WHERE listing_url LIKE '%/rG55BLzd/%';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM import_queue WHERE outcome IS NOT NULL); END $$;
UPDATE import_queue q SET locked_by=o.locked_by,next_action=o.next_action,revision_missing=o.revision_missing
FROM original o WHERE q.id=o.id;
SET fixture.modern='3BgOmgbz';
SET fixture.auction='KVaeeo40';
SET fixture.missing='rG55BLzd';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM import_queue EXCEPT SELECT * FROM original); END $$;
RESET fixture.modern;
RESET fixture.auction;
RESET fixture.missing;
SET fixture.sale='3BgOmgbz';
SET fixture.changed_ad='KVaeeo40';
SET fixture.revoked='rG55BLzd';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM import_queue EXCEPT SELECT * FROM original); END $$;
RESET fixture.sale;
RESET fixture.changed_ad;
RESET fixture.revoked;
SET fixture.same_page='3BgOmgbz';
SET fixture.ad_price='KVaeeo40';
SET fixture.unbound='rG55BLzd';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM import_queue EXCEPT SELECT * FROM original); END $$;
RESET fixture.same_page;
RESET fixture.ad_price;
RESET fixture.unbound;
SET fixture.photo='3BgOmgbz';
SET fixture.owner='KVaeeo40';
SET fixture.orphan='rG55BLzd';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM import_queue EXCEPT SELECT * FROM original); END $$;
RESET fixture.photo;
RESET fixture.owner;
RESET fixture.orphan;
SET fixture.withdrawn='3BgOmgbz';
SET fixture.superseded='KVaeeo40';
SET fixture.stale='rG55BLzd';
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM import_queue EXCEPT SELECT * FROM original); END $$;
RESET fixture.withdrawn;
RESET fixture.superseded;
RESET fixture.stale;
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
CREATE TABLE first_read AS SELECT * FROM import_queue;
\ir ../migrations/20261223012523_cab_paired_appearance_receipts.sql
DO $$ DECLARE
  r record;
  receipt jsonb;
BEGIN
  ASSERT NOT EXISTS (SELECT * FROM first_read EXCEPT SELECT * FROM import_queue);
  ASSERT (SELECT count(*) FROM import_queue WHERE status='complete' AND outcome='landed_whole')=3;
  ASSERT EXISTS (SELECT FROM import_queue WHERE listing_url LIKE '%/Control1/%' AND status='revision' AND outcome IS NULL);
  FOR r IN SELECT q.*,s.shared,s.car,s.snap,s.comments,s.bids,s.photos,s.anchor,s.classified FROM import_queue q
        JOIN sample s ON q.id=s.qid WHERE s.lot<>'Control1' LOOP
    receipt:=r.revision_detail#>'{cab_retained_resolution_v1,receipt}';
    ASSERT r.vehicle_id=r.car AND r.snapshot_id=r.snap AND receipt->'shared_photos'=to_jsonb(r.shared);
    ASSERT r.revision_detail?'cab_control_retry_receipt_v1' AND r.raw_data?'target_id';
    ASSERT r.raw_data->'photos_landed'=to_jsonb(r.photos) AND r.raw_data->'comments_landed'=to_jsonb(r.comments)
       AND r.raw_data->'bids_landed'=to_jsonb(r.bids);
    ASSERT receipt->'paired_evidence'=coalesce(r.anchor,r.classified);
    ASSERT receipt=r.outcome_detail AND r.revision_missing='{}' AND r.error_message IS NULL;
  END LOOP;
END $$;
-- Unrelated receipts and subsequent edits must survive both rollbacks.
\ir ../rollbacks/20261222215301_cab_retained_revision_receipts_down.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM first_read EXCEPT SELECT * FROM import_queue); END $$;
UPDATE import_queue SET updated_at=updated_at+interval '1 second' WHERE listing_url LIKE '%/rG55BLzd/%';
\ir ../rollbacks/20261223012523_cab_paired_appearance_receipts_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM import_queue WHERE outcome='landed_whole')=1;
  ASSERT NOT EXISTS (SELECT FROM import_queue q JOIN original o USING(id) WHERE q.listing_url NOT LIKE '%/rG55BLzd/%'
        AND (to_jsonb(q)-'updated_at') IS DISTINCT FROM (to_jsonb(o)-'updated_at'));
END $$;
