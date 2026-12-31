-- Exercise the real same-vehicle marker and the reviewed correction with
-- synthetic projections in an empty database. No live lookup or source media.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
 END IF;
END $$;
SET TIME ZONE 'UTC';
\set migration `cat supabase/migrations/20261223082617_bj_reviewed_catalog_aliases.sql`
SELECT 'WITH reviewed('||split_part(split_part(:'migration','WITH reviewed(',2),E'\nSELECT p.*, s.fetched_at',1) AS manifest \gset
CREATE TABLE cases AS :manifest
SELECT r.*, replace(listing,'https://','https://www.') www FROM reviewed r;
DO $$ BEGIN ASSERT (SELECT count(*) FROM cases)=2; END $$;

CREATE TABLE parents AS
SELECT CASE WHEN retired_row THEN retired ELSE vehicle END id, true is_public,
       CASE WHEN retired_row THEN 'merged' ELSE stage END status,
       CASE WHEN retired_row THEN now() END deleted_at, CASE WHEN retired_row THEN vehicle END merged_into_vehicle_id,
       NULL::uuid owner_id,NULL::uuid user_id,NULL::uuid uploaded_by,'vehicle' listing_kind,NULL::text vin,
       model_year as year,make,model,'barrett-jackson' source,'barrett-jackson' canonical_platform,
       'sold' canonical_outcome,'sold' auction_outcome,CASE WHEN stage='active' THEN 'sold' ELSE 'available' END sale_status,
       amount sale_price,amount canonical_sold_price,was sale_date,CASE WHEN stage='pending' THEN amount END sold_price,
       CASE WHEN stage='active' THEN amount END high_bid,CASE WHEN stage='active' THEN amount END winning_bid,
       NULL::numeric bat_sold_price,NULL::date bat_sale_date,NULL::text sale_price_fx_source,NULL::text sale_price_fx_provider,
       NULL::numeric sale_price_fx_rate,NULL::date sale_price_fx_date,NULL::numeric sale_price_usd,
       NULL::text sale_price_currency,false is_for_sale,NULL::text auction_end_date,NULL::text auction_status,
       NULL::numeric asking_price,'{}'::jsonb provenance_metadata,
       CASE WHEN NOT retired_row OR lot='969' THEN listing END listing_url,
       CASE WHEN (retired_row AND lot='463') OR (NOT retired_row AND lot='969') THEN www END discovery_url
FROM cases CROSS JOIN (VALUES(false),(true)) t(retired_row);
ALTER TABLE parents ADD PRIMARY KEY(id);
CREATE VIEW vehicles AS SELECT * FROM parents;
CREATE TABLE vehicle_merge_proposals AS SELECT proposal id, vehicle primary_vehicle_id, retired duplicate_vehicle_id,
 'merged' status, now()-interval '1 hour' merged_at,NULL::timestamptz unmerged_at,
 '{"method":"merge_into_primary_batch"}'::jsonb merge_journal FROM cases;
CREATE TABLE pages AS SELECT snapshot id,'barrett-jackson' platform,true success,200 http_status,digest html_sha256,
  listing listing_url, ran+interval '1 day' fetched_at,
  jsonb_build_object('vehicle_matched',true,'vehicle_id',retired) metadata FROM cases;
CREATE VIEW listing_page_snapshots AS SELECT * FROM pages;
CREATE TABLE readings AS SELECT sale_result id,vehicle vehicle_id,'755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid source_id,
 'sale_result' kind,'backfill-sale-results' extraction_method,false is_superseded,www source_url,
 jsonb_build_object('sale_price',amount) structured_data,NULL::uuid auction_event_id FROM cases;
CREATE VIEW vehicle_observations AS SELECT * FROM readings;
CREATE TABLE episodes AS
SELECT CASE WHEN copy THEN duplicate_event ELSE primary_event END id,vehicle vehicle_id,'barrettjackson' source_platform,
 CASE WHEN copy THEN primary_event END duplicate_of_event_id,CASE WHEN copy THEN 'duplicate' END sale_truth_role,
 CASE WHEN copy THEN listing ELSE www END source_url,dated::timestamptz sold_at,lot lot_number,
 jsonb_build_object('lot_number',lot) metadata,'sold' event_status,'sold' sale_outcome,'auction' event_type,amount final_price,
 'USD' currency_code,NULL::text price_kind,NULL::text identity_check,NULL::boolean price_basis_conflict,
 NULL::text[] source_suspect,NULL::text price_verification
FROM cases CROSS JOIN (VALUES(false),(true)) t(copy);
CREATE VIEW vehicle_events AS SELECT * FROM episodes;
CREATE TABLE lots AS
SELECT CASE WHEN alias_row THEN placeholder ELSE priced END id,vehicle vehicle_id,'barrett-jackson' source,'sold' outcome,
 'USD' currency_code,NULL::uuid duplicate_of,CASE WHEN alias_row THEN www ELSE listing END source_url,
 listing canonical_listing_url,dated::timestamptz auction_end_date,now() created_at,
 CASE WHEN alias_row THEN item ELSE lot END lot_number,CASE WHEN NOT alias_row THEN amount END winning_bid,
 CASE WHEN NOT alias_row THEN amount END gross_price,NULL::numeric high_bid,NULL::numeric hammer_price,
 NULL::text broadcast_video_url,NULL::text broadcast_video_id,NULL::text broadcast_clip_url,
 NULL::numeric broadcast_timestamp_start,NULL::numeric broadcast_timestamp_end,NULL::uuid broadcast_evidence_last_observation_id,
 NULL::jsonb raw_data,NULL::int comments_count,NULL::int total_bids,
 CASE WHEN alias_row=(lot='463') THEN retired END merged_from_vehicle_id
FROM cases CROSS JOIN (VALUES(false),(true)) t(alias_row);
CREATE VIEW auction_events AS SELECT * FROM lots;
CREATE VIEW auction_events_canonical AS SELECT * FROM lots WHERE duplicate_of IS NULL;
CREATE TABLE auction_event_duplicate_mark(event_id uuid,duplicate_of uuid,vehicle_id uuid REFERENCES parents(id),source text,
 canonical_listing_url text,run_id text,retired_at timestamptz,retired_reason text,retired_run_id text);
CREATE TABLE vehicle_listing_photo_summary_queue(vehicle_id uuid REFERENCES parents(id) primary key,run_id text);
CREATE TABLE vehicle_image_listing_links AS SELECT a.id auction_event_id,a.source_url listing_url,'high' confidence,
 'bj_item_id' method,NULL::timestamptz retired_at FROM lots a JOIN cases c ON c.vehicle=a.vehicle_id
 CROSS JOIN LATERAL generate_series(1,c.photos);
CREATE TABLE vehicle_listing_photo_summary AS SELECT vehicle vehicle_id,listing listing_key,photos n_high,
 photos n_photos,NULL::timestamptz retired_at FROM cases;
CREATE TABLE auction_comments(auction_event_id uuid);
CREATE TABLE external_auction_bids(auction_event_id uuid);
CREATE TABLE auction_event_links(from_auction_event_id uuid,to_auction_event_id uuid);
CREATE TABLE deal_jackets(vehicle_id uuid REFERENCES parents(id));
CREATE TABLE vehicle_listing_identity_conflicts(vehicle_id uuid REFERENCES parents(id),retired_at timestamptz);
CREATE TABLE field_evidence(vehicle_id uuid REFERENCES parents(id),status text,field_name text,proposed_value text);
CREATE FUNCTION public.canonical_listing_url(u text) RETURNS text LANGUAGE sql AS $$ SELECT replace(u,'https://www.','https://') $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(v uuid,amt numeric) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_sold_event_source(v uuid,amt numeric) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('url',source_url) FROM episodes WHERE vehicle_id=v AND duplicate_of_event_id IS NULL AND final_price=amt $$;

-- Use the checked-in ranking, mark, queue and reversal implementations.
\set owner `cat supabase/migrations/20261028120900_canonical_listing_url_duplicates.sql`
SELECT 'create or replace function public.mark_listing_duplicates_v1('||
  split_part(split_part(:'owner','create or replace function public.mark_listing_duplicates_v1(',2),
   'create or replace function public.vehicle_image_listing_resolved(',1) AS writers \gset
:writers

-- The date writer double accepts only a cited change against the expected day.
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(batch jsonb,who text,reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
 v uuid:=(batch#>>'{0,vehicle_id}')::uuid;
 src jsonb:=batch#>'{0,source}';
 fields jsonb:=batch#>'{0,corrections}';
BEGIN
 ASSERT jsonb_array_length(batch)=1 AND who='agent' AND length(reason)>0;
 ASSERT EXISTS (SELECT FROM cases WHERE vehicle=v AND src->>'ref'=listing AND src->>'html_sha256'=digest
    AND src->>'snapshot_id'=snapshot::text AND src->>'lot_number'=lot AND src->>'sale_result_observation'=sale_result::text
    AND src->>'event_id'=primary_event::text AND src->>'auction_id'=priced::text AND src->>'run_day'=ran::text
    AND src->>'alias_run'='bj_docket_alias_20261223_'||item
    AND fields=jsonb_build_object('sale_date',jsonb_build_object('expected',was,'value',ran)));
 UPDATE parents SET sale_date=(fields#>>'{sale_date,value}')::date,
   provenance_metadata=jsonb_build_object('sale_provenance_corrections',jsonb_build_array(
     jsonb_build_object('field','sale_date','original',sale_date,'corrected',fields#>>'{sale_date,value}','source',src)))
 WHERE id=v AND sale_date=(fields#>>'{sale_date,expected}')::date;
 ASSERT FOUND;
 RETURN '{"ok":true,"vehicles_corrected":1,"fields_corrected":1,"stale":[],"missing":[],"superseded":[]}'::jsonb;
END $$;
CREATE FUNCTION pg_temp.no_mark() RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 ASSERT NOT EXISTS (SELECT FROM auction_event_duplicate_mark);
 ASSERT NOT EXISTS (SELECT FROM vehicle_listing_photo_summary_queue);
 ASSERT NOT EXISTS (SELECT FROM lots WHERE duplicate_of IS NOT NULL);
 ASSERT NOT EXISTS (SELECT FROM parents WHERE provenance_metadata<>'{}'::jsonb);
END $$;

UPDATE lots SET high_bid=19000 WHERE lot_number='279946';
UPDATE pages SET metadata=metadata||'{"withdrawn_at":"later"}' WHERE id=(SELECT snapshot FROM cases WHERE lot='463');
\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
SELECT pg_temp.no_mark();
UPDATE lots SET high_bid=NULL;
UPDATE pages SET metadata=metadata-'withdrawn_at';

UPDATE lots SET broadcast_video_id='other_clip1' WHERE lot_number='277877';
UPDATE episodes SET final_price=1 WHERE lot_number='969' AND duplicate_of_event_id IS NOT NULL;
\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
SELECT pg_temp.no_mark();
UPDATE lots SET broadcast_video_id=NULL;
UPDATE episodes e SET final_price=c.amount FROM cases c WHERE e.vehicle_id=c.vehicle;

UPDATE readings SET is_superseded=true WHERE vehicle_id=(SELECT vehicle FROM cases WHERE lot='969');
UPDATE vehicle_listing_photo_summary SET n_photos=0 WHERE n_photos=36;
\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
SELECT pg_temp.no_mark();
UPDATE readings SET is_superseded=false;
UPDATE vehicle_listing_photo_summary SET n_photos=n_high;

\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
DO $$ BEGIN
 ASSERT (SELECT count(*) FROM vehicle_listing_photo_summary_queue)=2;
 ASSERT (SELECT count(*) FROM auction_event_duplicate_mark)=2;
 ASSERT (SELECT count(*) FROM lots)=4;
 ASSERT (SELECT count(*) FROM episodes)=4;
 ASSERT (SELECT count(*) FROM vehicle_image_listing_links)=94;
 ASSERT (SELECT count(*) FROM auction_events_canonical a JOIN cases c ON a.id=c.priced AND a.lot_number=c.lot)=2;
 ASSERT (SELECT count(*) FROM lots a JOIN cases c ON a.id=c.placeholder AND a.duplicate_of=c.priced)=2;
 ASSERT (SELECT count(*) FROM parents v JOIN cases c ON v.id=c.vehicle WHERE v.sale_date=c.ran
   AND v.sale_price=c.amount AND v.vin IS NULL AND jsonb_array_length(v.provenance_metadata->'sale_provenance_corrections')=1)=2;
 ASSERT public.revert_listing_duplicates_v1('bj_docket_alias_20261223_279946','fixture')=1;
 ASSERT (SELECT count(*) FROM auction_events_canonical)=3;
END $$;
-- Reversing the mark cannot make the correction run again.
UPDATE parents v SET sale_date=c.was,provenance_metadata='{}' FROM cases c WHERE v.id=c.vehicle AND c.lot='969';
\ir ../migrations/20261223082617_bj_reviewed_catalog_aliases.sql
DO $$ BEGIN
 ASSERT (SELECT count(*) FROM auction_event_duplicate_mark)=2;
 ASSERT (SELECT count(*) FROM auction_events_canonical)=3;
END $$;
