-- Exercise the reviewed keys with fictional serials in a disposable database.
-- The unmodified migration must first refuse every one of them. Then change
-- only the serial digests in a private copy and exercise the other guards.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
 END IF;
END $$;
SET TIME ZONE 'UTC';
\set migration `cat supabase/migrations/20261223071327_bj_retained_sale_days.sql`
SELECT 'WITH reviewed('||split_part(split_part(:'migration','WITH reviewed(',2),E'\nSELECT p.*, s.fetched_at',1) AS manifest \gset
CREATE TABLE cases AS
:manifest
SELECT r.*, 'DEMO'||lot AS serial, 'ok' AS fault,
       'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1950-chevrolet-3100-custom-pickup-271988' AS earlier,
       'https://barrett-jackson.com/palm-beach-2008/docket/vehicle/1956-ford-thunderbird-convertible-63904' AS other
FROM reviewed r WHERE lot IN ('676.1','715','778','818.1');
DO $$ BEGIN ASSERT (SELECT count(*) FROM cases)=4; END $$;

CREATE TABLE parents AS
SELECT vehicle id, true is_public, profile_state status,NULL::timestamptz deleted_at,NULL::uuid merged_into_vehicle_id,
       NULL::uuid owner_id,NULL::uuid user_id,NULL::uuid uploaded_by,'vehicle' listing_kind,serial vin,
       'barrett-jackson' source,'barrett-jackson' canonical_platform,'sold' canonical_outcome,'sold' auction_outcome,
       CASE WHEN profile_state='pending' THEN 'available' ELSE 'sold' END sale_status,
       previous sale_price,previous::numeric canonical_sold_price,was sale_date,
       CASE WHEN profile_state='pending' THEN previous END sold_price,NULL::numeric bat_sold_price,
       NULL::date bat_sale_date,NULL::text sale_price_fx_source,NULL::text sale_price_fx_provider,
       NULL::numeric sale_price_fx_rate,NULL::date sale_price_fx_date,NULL::numeric sale_price_usd,
       NULL::text sale_price_currency,false is_for_sale,NULL::text auction_end_date,NULL::text auction_status,
       NULL::numeric asking_price,NULL::text reserve_status,
       CASE WHEN lot='715' THEN 159500 ELSE amount END high_bid,
       CASE WHEN lot='715' THEN 159500 ELSE amount END winning_bid,
       CASE WHEN lot='676.1' THEN other WHEN lot='715' THEN earlier ELSE url END listing_url,url discovery_url,
       1956 AS year,'Example' make,'Demo' model,'{"existing":"kept"}'::jsonb provenance_metadata FROM cases;
CREATE VIEW public.vehicles AS SELECT * FROM parents;
CREATE TABLE pages AS
 SELECT snapshot id,'barrett-jackson' platform,true success,200 http_status,
   digest html_sha256,url listing_url,(ran+2)::timestamptz fetched_at,
   '{"vehicle_id":"b3875ac6-7fff-4a54-bd88-c5ebeaed0844"}'::jsonb AS metadata FROM cases
 UNION ALL SELECT '6372777b-1580-4641-a0e1-f56a7b4f9ac1','barrett-jackson',true,200,
  '09359bceee80ecd251da850921d59b9a78bac23681f9353d6be212ffa8ebb10e',other,
  '2026-07-12 00:00+00','{}' FROM cases WHERE lot='676.1';
CREATE VIEW public.listing_page_snapshots AS SELECT * FROM pages;
CREATE TABLE records AS
 SELECT observation id,vehicle vehicle_id,'listing' kind,'755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid source_id,
   'retained_native_fields_v1' extraction_method,false is_superseded, NULL::text content_hash,
   'retained-native-fields:'||snapshot||':publisher-style-v2' source_identifier,
   CASE WHEN lot='715' THEN earlier ELSE url END source_url,jsonb_build_object('source_capture_sha256',digest) structured_data
 FROM cases
 UNION ALL SELECT '919ef63e-e643-4962-9491-c02803a1ae32',vehicle,'sale_result',NULL,'html_parse',false,
  '883fe90bc3f2605b0c96c3252decb3d8e154a2e5e603b5b569d78a0723416a80',NULL,url,
  '{"sale_price":99000,"sale_status":"sold","auction_outcome":"sold"}' FROM cases WHERE lot='676.1'
 UNION ALL SELECT '482518ba-17c0-4701-adea-1e91bea78c46',vehicle,'sale_result',NULL,'backfill-sale-results',false,
  NULL,NULL,other,'{"sale_price":27000}' FROM cases WHERE lot='676.1';
CREATE VIEW public.vehicle_observations AS SELECT * FROM records;
CREATE TABLE episodes AS
 SELECT episode id,vehicle vehicle_id, 'barrettjackson' source_platform,'auction' event_type,NULL::uuid duplicate_of_event_id,
  'sold' event_status,'sold' sale_outcome,amount final_price,'USD' currency_code,url source_url,
  episode_day::timestamptz sold_at,CASE WHEN lot<>'818.1' THEN lot END lot_number,NULL::text price_kind,
  NULL::text AS identity_check,false price_basis_conflict,NULL::text[] source_suspect,
  NULL::text price_verification,NULL::text sale_truth_role FROM cases
 UNION ALL SELECT '9f0c2964-f8ba-4bc2-99e8-cd35c22c3f76',vehicle,'barrettjackson','auction',NULL,
  'sold','sold',159500,'USD',earlier,'2024-01-20 00:00+00','1324.1',NULL,NULL,false,NULL,NULL,NULL
 FROM cases WHERE lot='715';
CREATE VIEW public.vehicle_events AS SELECT * FROM episodes;
CREATE VIEW public.auction_events AS
 SELECT auction id,vehicle vehicle_id,'barrett-jackson' source,'sold' outcome,NULL::uuid duplicate_of,
   CASE WHEN fault='bid' THEN amount+1 ELSE amount END winning_bid,lot lot_number,url source_url FROM cases;
CREATE VIEW public.vehicle_listing_identity_conflicts AS
 SELECT vehicle vehicle_id,'listing_url' url_field,other url,'page_vin_on_other_vehicle' conflict_kind,serial record_vin,
   'DIFFERENT' page_vin,CASE WHEN fault='resolved' THEN now() END retired_at FROM cases WHERE lot='676.1';
CREATE TABLE claims AS
 SELECT 'ff50b4cf-69aa-4696-a240-ccbcf448be62'::uuid id,vehicle vehicle_id,'sale_price' field_name,'27000' proposed_value,
  'barrett-jackson_listing' source_type,'accepted' status,NULL::text assigned_by,NULL::uuid document_id,
  '[]'::jsonb supporting_signals,'[]'::jsonb contradicting_signals FROM cases WHERE lot='676.1'
 UNION ALL SELECT 'd4498869-0274-4b0d-a30d-99b284b6317c',vehicle,'sale_price','99000','barrett-jackson','pending',
  NULL,NULL,jsonb_build_array(jsonb_build_object('url',url)),'[]' FROM cases WHERE lot='676.1';
CREATE VIEW public.field_evidence AS SELECT * FROM claims;
CREATE FUNCTION public.canonical_listing_url(u text) RETURNS text LANGUAGE sql AS $$ SELECT u $$;
CREATE FUNCTION public.retained_native_listing_source(o public.vehicle_observations) RETURNS boolean LANGUAGE sql AS $$
 SELECT fault<>'custody' FROM cases WHERE observation=o.id $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(v uuid,p numeric) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_sold_event_source(v uuid,p numeric) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('url',source_url) FROM episodes WHERE vehicle_id=v AND final_price=p $$;

-- Narrow test doubles exercise the writer signatures, expected prior
-- values, citations and postconditions without bringing in unrelated jobs.
CREATE FUNCTION public.correct_field_evidence(ids uuid[],s text,src jsonb,who text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
 ASSERT s='superseded' AND who='agent' AND src->>'lot_number'='676.1' AND array_length(ids,1)=1;
 UPDATE claims SET status=s,contradicting_signals=jsonb_build_array(jsonb_build_object(
   'correction',jsonb_build_object('from_status',status),'source',src))
 WHERE id=ANY(ids) AND status='accepted' AND proposed_value='27000';
 ASSERT FOUND;
 RETURN '{"ok":true,"changed":1,"already":0,"status":"superseded"}';
END $$;
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(batch jsonb,who text,reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
 v uuid:=(batch#>>'{0,vehicle_id}')::uuid;
 src jsonb:=batch#>'{0,source}';
 fields jsonb:=batch#>'{0,corrections}';
 journal jsonb;
BEGIN
 ASSERT jsonb_array_length(batch)=1 AND who='agent' AND length(reason)>0;
 ASSERT EXISTS (SELECT FROM cases WHERE vehicle=v AND src->>'ref'=url AND src->>'html_sha256'=digest
    AND src->>'snapshot_id'=snapshot::text AND src->>'lot_number'=lot AND src->>'run_day'=ran::text
    AND src->>'event_id'=episode::text AND src->>'auction_id'=auction::text
    AND (fields ? 'sale_price')=(lot='676.1') AND fields ? 'sale_date');
 ASSERT NOT EXISTS (SELECT FROM parents p CROSS JOIN jsonb_each(fields) z
    WHERE p.id=v AND to_jsonb(p)->z.key IS DISTINCT FROM z.value->'expected');
 SELECT jsonb_agg(jsonb_build_object('field',key,'original',value->'expected','corrected',value->'value','source',src))
 INTO journal FROM jsonb_each(fields);
 UPDATE parents SET sale_date=(fields#>>'{sale_date,value}')::date,
   sale_price=coalesce((fields#>>'{sale_price,value}')::int,sale_price),
   canonical_sold_price=coalesce((fields#>>'{sale_price,value}')::int,sale_price),
   provenance_metadata=provenance_metadata||jsonb_build_object('sale_provenance_corrections',journal) WHERE id=v;
 RETURN jsonb_build_object('ok',true,'vehicles_corrected',1,'fields_corrected',jsonb_array_length(journal),
    'stale','[]'::jsonb,'missing','[]'::jsonb,'superseded','[]'::jsonb);
END $$;

CREATE TABLE untouched AS SELECT * FROM parents;
CREATE TABLE untouched_claims AS SELECT * FROM claims;
CREATE FUNCTION pg_temp.assert_untouched() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 ASSERT NOT EXISTS ((TABLE parents EXCEPT ALL TABLE untouched) UNION ALL (TABLE untouched EXCEPT ALL TABLE parents));
 ASSERT NOT EXISTS ((TABLE claims EXCEPT ALL TABLE untouched_claims) UNION ALL (TABLE untouched_claims EXCEPT ALL TABLE claims));
END $$;
\ir ../migrations/20261223071327_bj_retained_sale_days.sql
SELECT pg_temp.assert_untouched();

WITH RECURSIVE replacements(i,before,after) AS (
  SELECT row_number() OVER (ORDER BY lot),serial_sha,encode(sha256(convert_to(serial,'UTF8')),'hex') FROM cases
  UNION ALL SELECT 5,'4ea35df9335b3ea2ae93cbe820b0ebbd0f9fc82d60a4a88bcc4a297fa3cbeca3',
    encode(sha256(convert_to('DIFFERENT','UTF8')),'hex')
), scripts(i,s) AS (
  SELECT 0::bigint,:'migration'::text
  UNION ALL SELECT r.i,replace(s,r.before,r.after) FROM replacements r JOIN scripts t ON t.i+1=r.i
)
SELECT s AS examples FROM scripts WHERE i=5 \gset

UPDATE cases SET fault=CASE lot WHEN '676.1' THEN 'resolved' WHEN '715' THEN 'custody' ELSE 'bid' END;
:examples
SELECT pg_temp.assert_untouched();
UPDATE cases SET fault='ok';
UPDATE pages SET html_sha256='different' WHERE id IN (SELECT snapshot FROM cases WHERE lot='818.1');
UPDATE records SET is_superseded=true WHERE id='919ef63e-e643-4962-9491-c02803a1ae32';
UPDATE episodes SET sale_outcome='no_sale' WHERE id IN (SELECT episode FROM cases WHERE lot IN ('778','715'));
:examples
SELECT pg_temp.assert_untouched();
UPDATE pages p SET html_sha256=c.digest FROM cases c WHERE p.id=c.snapshot;
UPDATE records SET is_superseded=false;
UPDATE episodes SET sale_outcome='sold';
UPDATE parents p SET owner_id=id WHERE id IN (SELECT vehicle FROM cases WHERE lot='778');
UPDATE parents p SET sale_date=p.sale_date+1 WHERE id IN (SELECT vehicle FROM cases WHERE lot='715');
UPDATE parents p SET sale_price=sale_price+1 WHERE id IN (SELECT vehicle FROM cases WHERE lot='818.1');
UPDATE claims SET assigned_by='reviewer' WHERE status='accepted';
:examples
UPDATE parents p SET owner_id=NULL WHERE owner_id=id;
UPDATE parents p SET sale_date=p.sale_date-1 WHERE id IN (SELECT vehicle FROM cases WHERE lot='715');
UPDATE parents p SET sale_price=sale_price-1 WHERE id IN (SELECT vehicle FROM cases WHERE lot='818.1');
UPDATE claims SET assigned_by=NULL WHERE status='accepted';
SELECT pg_temp.assert_untouched();
CREATE TABLE initial_events AS SELECT * FROM episodes;
:examples
CREATE TABLE first_result AS SELECT * FROM parents;
CREATE TABLE first_claims AS SELECT * FROM claims;
:examples
DO $$ BEGIN
 ASSERT NOT EXISTS ((TABLE parents EXCEPT ALL TABLE first_result) UNION ALL (TABLE first_result EXCEPT ALL TABLE parents));
 ASSERT NOT EXISTS ((TABLE claims EXCEPT ALL TABLE first_claims) UNION ALL (TABLE first_claims EXCEPT ALL TABLE claims));
 ASSERT NOT EXISTS ((TABLE episodes EXCEPT ALL TABLE initial_events) UNION ALL (TABLE initial_events EXCEPT ALL TABLE episodes));
 ASSERT (SELECT count(*) FROM parents p JOIN cases c ON c.vehicle=p.id
   WHERE sale_date=ran AND sale_price=amount AND provenance_metadata->>'existing'='kept'
     AND jsonb_array_length(provenance_metadata->'sale_provenance_corrections')=CASE WHEN c.lot='676.1' THEN 2 ELSE 1 END)=4;
 ASSERT (SELECT count(*) FROM parents WHERE sale_date='2024-10-12' AND sale_price=99000)=1;
 ASSERT (SELECT count(*) FROM parents WHERE sale_date='2025-04-26' AND sale_price=291500 AND high_bid=159500)=1;
 ASSERT (SELECT count(*) FROM parents WHERE sale_date='2024-04-20' AND sale_status='available' AND sold_price=88000)=1;
 ASSERT (SELECT count(*) FROM claims WHERE status='superseded' AND proposed_value='27000')=1;
 ASSERT (SELECT count(*) FROM claims WHERE status='pending' AND proposed_value='99000')=1;
END $$;

-- A return to the old value cannot reactivate the original batch.
UPDATE parents p SET sale_date=c.was FROM cases c WHERE p.id=c.vehicle AND c.lot='715';
:examples
DO $$ BEGIN
 ASSERT EXISTS (SELECT FROM parents WHERE sale_date='2024-01-20' AND sale_price=291500
   AND jsonb_array_length(provenance_metadata->'sale_provenance_corrections')=1);
END $$;
