-- PG17 contract. Build an artificial control cohort in an empty database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.import_queue') IS NOT NULL THEN RAISE EXCEPTION 'Needs an empty contract database'; END IF;
END $$;
SET timezone='UTC';
CREATE TABLE lots AS
SELECT m.*,gen_random_uuid() qid,gen_random_uuid() car,gen_random_uuid() evt,gen_random_uuid() auction,
  gen_random_uuid() ob,gen_random_uuid() snap,gen_random_uuid() other_event,gen_random_uuid() old_snap,
  'https://carsandbids.com/auctions/'||lot||'/example' url, 'https://carsandbids.com/auctions/Another2/example' other_url,
  timestamptz '2024-10-15 12:00Z' ended,timestamptz '2024-11-15 12:00Z' fetched,
  'mock capture for '||lot||repeat(' class="flagged-comment"',flagged) html,
  reason='thin_landing' thin,reason='unlinked_capture' paired,row_number() OVER () target
FROM (VALUES
    ('37MXPnA0','unlinked_capture','sold',31251,51,54,97,51,54,97,94,0),
    ('3qWX7x2z','thin_landing','reserve_not_met',15950,19,29,70,18,29,70,0,1),
    ('3vAla65M','thin_landing','reserve_not_met',13000,18,18,89,18,18,89,0,0),
    ('K1wbGdRd','thin_landing','sold',5650,14,12,145,14,12,143,0,0),
    ('KYxky20v','thin_landing','sold',10899,27,31,35,27,31,34,0,0),
    ('rGMbd1vN','thin_landing','sold',5600,43,9,59,20,0,59,0,0),
    ('rNAYp8B4','other','sold',10100,6,7,56,6,7,56,0,0),
    ('rkQ2YqbL','unlinked_capture','sold',7100,30,23,65,30,23,65,0,0)
) m(lot,reason,result,amount,c,b,p,comments,bids,photos,shared,flagged);
CREATE VIEW sample AS
  SELECT *,encode(sha256(convert_to(html,'UTF8')),'hex') digest,
    jsonb_build_object('event_id',other_event,'snapshot_id',old_snap,'html_sha256',repeat('c',64),'listing_id','Another2') anchor
  FROM lots;
CREATE VIEW source_targets AS SELECT target id,'cars-and-bids' source_slug,url listing_url FROM sample;
CREATE TABLE import_queue AS
SELECT qid id,'960d1c7f-f711-4f95-9eb5-8e57833f7e0a'::uuid source_id,timestamptz '2026-12-21 20:00+00' created_at,
  'carsandbids-targets:1' extractor_version,'extract-cars-and-bids-core' revision_source,'revision' status,
  reason revision_reason,'wait' next_action,'first error' error_message,url listing_url,NULL::text locked_by,
  NULL::timestamptz locked_at,NULL::text outcome,NULL::jsonb outcome_detail,NULL::timestamptz outcome_at,
  fetched processed_at,fetched updated_at,CASE WHEN thin OR paired THEN snap END snapshot_id,CASE WHEN thin THEN car END vehicle_id,
  CASE WHEN thin THEN ARRAY['comments'] WHEN paired THEN ARRAY['landing','repeat_sale'] ELSE ARRAY['landing'] END revision_missing,
  jsonb_build_object('target_id',target) raw_data,
  jsonb_build_object('cab_control_miss_v1',jsonb_build_object('queue_id',qid,'recorded_at','2026-12-22T00:36:43.549434+00:00'),
    'cab_control_retry_receipt_v1',jsonb_build_object('listing_url',url)||CASE WHEN thin THEN jsonb_build_object(
        'kind','landed','vehicle_id',car,'snapshot_id',snap,'observation_id',ob,'outcome',result) ELSE '{"kind":"failed"}' END,
    'repeat_pin',CASE WHEN paired THEN jsonb_build_object('vehicle_id',car,'html_sha256',digest,'snapshot_id',snap) END)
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
CREATE VIEW vehicles AS SELECT car id,true is_public,'active' status,'vehicle' listing_kind,NULL::timestamptz deleted_at,
  NULL::uuid merged_into_vehicle_id FROM sample;
CREATE VIEW vehicle_events AS
  SELECT CASE WHEN side=1 THEN evt ELSE other_event END id,car vehicle_id,'cars_and_bids' source_platform,
    CASE WHEN side=1 THEN lot ELSE 'Another2' END source_listing_id,CASE WHEN side=1 THEN url ELSE other_url END source_url,
    result event_status,'auction' event_type,ended ended_at,CASE WHEN result='sold' THEN ended END sold_at,
    amount current_price,CASE WHEN result='sold' THEN amount END final_price,b bid_count,c comment_count,fetched+interval '8s' extracted_at,
    'carsandbids_snapshot' extraction_source,'dom_parse' extraction_method,'extract-cars-and-bids-core:3' extractor_version,
    NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id,NULL::text sale_truth_role,NULL::text identity_check,
    NULL::text[] source_suspect,NULL::text price_verification,NULL::text sale_outcome,false price_basis_conflict,
    (CASE WHEN thin THEN '{}' ELSE jsonb_build_object('auction_observation_id',ob,'html_sha256',digest,
       CASE WHEN paired THEN 'repeat_snapshot_id' ELSE 'seed_snapshot_id' END,snap,'repeat_anchor',anchor) END)
      || CASE WHEN defect(lot,'withdrawn') THEN '{"withdrawn_at":"later"}' ELSE '{}' END::jsonb metadata
  FROM sample CROSS JOIN LATERAL generate_series(1,CASE WHEN shared>0 THEN 2 ELSE 1 END) side;
CREATE VIEW auction_events AS
  SELECT auction id,car vehicle_id,'cars_and_bids' source,lot source_listing_id,url source_url,result outcome,ended auction_end_date,
    NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id,false price_basis_conflict,b total_bids,
    amount high_bid,CASE WHEN result='sold' THEN amount END winning_bid,
    jsonb_build_object('comments_claimed',c,'bids_claimed',b,'photos_claimed',p,'snapshot_fetched_at',fetched,
      'seed_snapshot_id',snap,'seed_event_id',evt,'repeat_event_id',evt) raw_data FROM sample;
CREATE VIEW listing_page_snapshots AS
  SELECT snap id,url listing_url,true success,200 http_status,'carsandbids' platform,'firecrawl' fetch_method,fetched fetched_at,
    html||CASE WHEN defect(lot,'altered') THEN '!' ELSE '' END html,digest html_sha256 FROM sample;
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
    defect(lot,'superseded') is_superseded,fetched+CASE WHEN thin THEN interval '2s' ELSE interval '0s' END observed_at,
    jsonb_build_object('listing_url',url,'sale_status',CASE WHEN result='sold' THEN 'sold' ELSE 'not_sold' END,
      CASE WHEN result='sold' THEN 'sale_price' ELSE 'high_bid' END,amount) structured_data,
    jsonb_build_object('raw',jsonb_build_object('html_sha256',digest,'import_metadata',CASE WHEN shared=0 THEN '{}' ELSE
      jsonb_build_object('shared_gallery',jsonb_build_object('method','cab_gallery_appearances_v1','snapshot_id',snap,
        'counterpart',anchor||jsonb_build_object('url',other_url),'images',
        (SELECT jsonb_agg(jsonb_build_object('image_id',md5(lot||n)::uuid,'url','https://example.test/'||n,
          'sequence',n,'counterpart_sequence',shared+1-n)) FROM generate_series(1,shared) n))) END)) extraction_metadata
  FROM sample;
CREATE VIEW auction_comments AS
  SELECT md5(lot||n)::uuid id,car vehicle_id,auction auction_event_id,n::text source_comment_id,
    CASE WHEN n<=bids THEN amount+1-n END bid_amount FROM sample CROSS JOIN LATERAL generate_series(1,comments+bids) n;
CREATE VIEW external_auction_bids AS
  SELECT id auction_comment_id,vehicle_id,auction_event_id,
    CASE WHEN defect(source_listing_id,'orphan') AND source_comment_id='1' THEN 'other' ELSE source_comment_id END source_comment_id,
    bid_amount,NULL::uuid superseded_by FROM auction_comments c JOIN
    (SELECT car,lot source_listing_id FROM sample) s ON s.car=c.vehicle_id WHERE c.bid_amount IS NOT NULL;

-- Stale queue ownership, changed testimony and bad linkage cannot close a revision.
UPDATE import_queue SET locked_by='worker' WHERE listing_url LIKE '%/K1wbGdRd/%';
UPDATE import_queue SET next_action='relink' WHERE listing_url LIKE '%/rGMbd1vN/%';
UPDATE import_queue SET revision_missing=ARRAY['other'] WHERE listing_url LIKE '%/KYxky20v/%';
SET fixture.altered='rNAYp8B4';
SET fixture.photo='37MXPnA0';
SET fixture.orphan='rkQ2YqbL';
SET fixture.superseded='3vAla65M';
SET fixture.withdrawn='3qWX7x2z';
\ir ../migrations/20261222215301_cab_retained_revision_receipts.sql
DO $$ BEGIN
  ASSERT NOT EXISTS(SELECT FROM import_queue WHERE outcome IS NOT NULL OR revision_detail?'cab_retained_resolution_v1');
END $$;
-- A retired or otherwise ineligible row on this page is still a direct
-- link. It cannot be counted a second time via the counterpart.
RESET fixture.photo;
SET fixture.same_page='37MXPnA0';
\ir ../migrations/20261222215301_cab_retained_revision_receipts.sql
DO $batch$ BEGIN
  ASSERT NOT EXISTS(SELECT FROM import_queue WHERE outcome IS NOT NULL OR revision_detail?'cab_retained_resolution_v1');
  ASSERT to_regprocedure('pg_temp.check_retained_revision_page(integer)') IS NULL;
END $batch$;
RESET fixture.same_page;
UPDATE import_queue q SET locked_by=o.locked_by,next_action=o.next_action,revision_missing=o.revision_missing
  FROM original o WHERE o.id=q.id;
RESET fixture.altered;
RESET fixture.orphan;
RESET fixture.superseded;
RESET fixture.withdrawn;
\ir ../migrations/20261222215301_cab_retained_revision_receipts.sql
CREATE TABLE first_read AS SELECT * FROM import_queue;
\ir ../migrations/20261222215301_cab_retained_revision_receipts.sql
DO $$ DECLARE
  r record;
  receipt jsonb;
BEGIN
  ASSERT NOT EXISTS (SELECT * FROM first_read EXCEPT SELECT * FROM import_queue);
  ASSERT (SELECT count(*) FROM import_queue WHERE status='complete' AND outcome='landed_whole')=4;
  ASSERT (SELECT count(*) FROM import_queue WHERE status='revision' AND outcome IS NULL)=4;
  FOR r IN SELECT q.*,s.lot,s.shared,s.car,s.snap,s.comments,s.bids,s.photos,s.c,s.b,s.p FROM import_queue q
        JOIN sample s ON q.id=s.qid LOOP
    receipt:=r.revision_detail#>'{cab_retained_resolution_v1,receipt}';
    ASSERT r.vehicle_id=r.car AND r.snapshot_id=r.snap AND receipt->'shared_photos'=to_jsonb(r.shared);
    ASSERT r.revision_detail?'cab_control_retry_receipt_v1' AND r.raw_data?'target_id';
    ASSERT r.raw_data->'photos_landed'=to_jsonb(r.photos) AND r.raw_data->'comments_landed'=to_jsonb(r.comments)
       AND r.raw_data->'bids_landed'=to_jsonb(r.bids);
    IF r.c=r.comments AND r.b=r.bids AND r.p=r.photos THEN
      ASSERT receipt=r.outcome_detail AND r.revision_missing='{}' AND r.error_message IS NULL;
    ELSE
      ASSERT receipt->>'status'=CASE r.lot WHEN '3qWX7x2z' THEN 'moderated_comments'
        WHEN 'K1wbGdRd' THEN 'repeated_photo_positions' WHEN 'KYxky20v' THEN 'foreign_photo'
        WHEN 'rGMbd1vN' THEN 'thread_preview' END;
      ASSERT cardinality(r.revision_missing)>0 AND r.outcome_at IS NULL AND r.next_action='wait';
    END IF;
  END LOOP;
END $$;
-- Do not unwind a row another worker has advanced.
UPDATE import_queue SET updated_at=updated_at+interval '1 second' WHERE listing_url LIKE '%/rkQ2YqbL/%';
\ir ../rollbacks/20261222215301_cab_retained_revision_receipts_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM import_queue WHERE outcome='landed_whole')=1;
  ASSERT NOT EXISTS (SELECT FROM import_queue q JOIN original o USING(id) WHERE q.listing_url NOT LIKE '%/rkQ2YqbL/%'
        AND (to_jsonb(q)-'updated_at') IS DISTINCT FROM (to_jsonb(o)-'updated_at'));
END $$;
