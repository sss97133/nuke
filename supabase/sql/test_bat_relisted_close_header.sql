-- Exercise the exact anonymous projection in an empty PostgreSQL 17 database.
-- This uses only synthetic views. No change to a real car, reader or account.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION flaw(s text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.relist',true) = s $$;
CREATE FUNCTION won() RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.closed',true)='sold' $$;
CREATE FUNCTION lot() RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'https://bringatrailer.com/listing/1988-test-car-3'::text $$;
CREATE FUNCTION closed_at() RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
  SELECT timestamptz '2024-06-01T20:00:00Z' $$;
CREATE FUNCTION vehicle_listing_state(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN flaw('active_listing') THEN '{"status":"active"}'::jsonb END $$;
CREATE FUNCTION observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT NOT flaw('private_message') $$;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,
   CASE WHEN n='car' OR flaw('tracker_vin') THEN 'EXAMPLE-CHASSIS' END vin,
   NOT flaw('private_'||n) is_public,'active'::text status,'vehicle'::text listing_kind,
   CASE WHEN flaw('deleted_'||n) THEN closed_at() END deleted_at,
   CASE WHEN flaw('merged_'||n) THEN md5('merged')::uuid END merged_into_vehicle_id,
   CASE WHEN n='watch' THEN lot() ELSE 'https://auction.example.test/old' END listing_url,NULL::text discovery_url,
   CASE WHEN n='watch' AND flaw('changed_year') THEN 1989 ELSE 1988 END AS year,'Example'::text make,
   NULL::uuid user_id,CASE WHEN flaw('owner_'||n) THEN md5('owner')::uuid END owner_id,
   NULL::uuid uploaded_by,NULL::uuid owner_shop_id,NULL::uuid created_by_user_id,false ownership_verified,
   false is_for_sale,NULL::numeric asking_price,CASE WHEN n='car' THEN 24000 ELSE 23800 END high_bid,
   CASE WHEN n='car' THEN CASE WHEN won() THEN 24000 ELSE 19500 END END sale_price,
   NULL::numeric sold_price,NULL::numeric winning_bid,
   CASE WHEN n='watch' THEN 'auction_live' ELSE 'sold' END sale_status,'active'::text auction_status,
   CASE WHEN n='car' THEN CASE WHEN flaw('outcome') THEN 'cancelled' ELSE 'sold' END END auction_outcome,
   CASE WHEN n='car' THEN CASE WHEN won() OR flaw('later_sale') THEN date '2024-06-01' ELSE date '2023-06-01' END
        WHEN flaw('tracker_sale') THEN current_date END sale_date,
   CASE WHEN n='car' AND NOT flaw('finish') THEN '2024-06-01T20:00:00Z' ELSE '2024-06-01T19:50:00Z' END auction_end_date,
   jsonb_build_object('platform','bringatrailer','source','bat_auctions_page','external_id',
       CASE WHEN flaw('changed_native') THEN '55556' ELSE '55555' END) origin_metadata
 FROM (VALUES ('car'),('watch')) s(n);
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,CASE n WHEN 'other' THEN md5('another') WHEN 'watch' THEN md5('watch') ELSE md5('car') END::uuid vehicle_id,
   CASE WHEN n='prior' THEN 'earlier_venue' ELSE 'bat' END source_platform,
   'auction'::text event_type,CASE WHEN n='prior' OR won() THEN 'sold' ELSE 'ended' END event_status,
   CASE WHEN n='prior' THEN closed_at()-interval '1 year' WHEN n='later' THEN closed_at()+interval '1 day' ELSE closed_at() END ended_at,
   CASE n WHEN 'prior' THEN 'https://auction.example.test/old' WHEN 'later' THEN lot()||'-4' ELSE lot() END source_url,
   substr(lot(),9) source_listing_id,NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id,
   NULL::text sale_truth_role,NULL::text[] source_suspect,CASE WHEN flaw('rejected') THEN 'mismatch' END identity_check,
   CASE WHEN flaw('withdrawn_'||n) THEN '{"withdrawn_at":"2024-08-03"}'::jsonb ELSE '{}'::jsonb END metadata,
   NULL::text sale_outcome,CASE WHEN flaw('currency') THEN 'CAD' END currency_code,false price_basis_conflict,
   CASE n WHEN 'prior' THEN 19500 ELSE 24000 END current_price,NULL::numeric high_bid,9 bid_count,
   CASE WHEN n='prior' THEN 19500 WHEN won() THEN 24000 END final_price,
   CASE WHEN n='prior' THEN closed_at()-interval '1 year' WHEN won() THEN closed_at() END sold_at
 FROM (VALUES ('prior'),('current'),('later'),('other'),('watch')) events(n)
 WHERE n IN ('prior','current') OR flaw('episode_'||n);
CREATE VIEW auction_events WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,md5(CASE WHEN n='competing' THEN 'other' ELSE 'car' END)::uuid vehicle_id,
  'bat'::text source,lot() source_url,closed_at() auction_end_date,
  CASE WHEN won() THEN 'sold' ELSE 'reserve_not_met' END outcome,24000::numeric high_bid,
  CASE WHEN won() OR flaw('conflict') THEN 24000 END winning_bid,CASE WHEN flaw('count') THEN 8 ELSE 9 END total_bids,
  NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id,NULL::text currency_code,flaw('basis') price_basis_conflict,
  CASE WHEN flaw('subsequent') THEN '{"post_auction_sale":{"price":21000}}'::jsonb ELSE '{}'::jsonb END raw_data
 FROM (VALUES ('result'),('competing')) x(n) WHERE n='result' OR flaw('second_result');
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS SELECT * FROM auction_events;
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,md5('car')::uuid vehicle_id,closed_at() observed_at,'sale_result'::text kind,lot() source_url,
  '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid source_id, 'bat_public_live_v1'::text extraction_method,
  flaw('retired') is_superseded,CASE WHEN flaw('replacement') THEN md5('new')::uuid END superseded_by,
  repeat('a',64) content_hash,
  'public-live:55555:comment-added:comment:888888:'||repeat('a',64) source_identifier,
  jsonb_build_object('monitor_vehicle_id',CASE WHEN flaw('wrong_monitor') THEN 'not-an-id' ELSE md5('watch')::uuid::text END,
    'binding_resolved_by','lot_slug','binding','bat_auctions_page','native_post_id',55555,'source_url_match',true) vehicle_match_signals,
  jsonb_build_object('clock_basis','native_comment_timestamp','native_post_id',55555,
    'received_at',CASE WHEN flaw('bad_time') THEN 'no timestamp' ELSE '2024-06-01T20:00:05Z' END,
    'public_live_frame',jsonb_build_object('event','comment-added','data',jsonb_build_object('post_id',55555,
      'comment',jsonb_build_object('post',55555,'id',888888,'type','bat-bid-reserve',
        'approved',CASE WHEN flaw('unapproved') THEN 0 ELSE 1 END,'wasEdited',flaw('edited'),
        'timestamp',CASE WHEN flaw('wrong_clock') THEN 1717271998 ELSE 1717272000 END,
        'content',CASE WHEN flaw('unknown_currency') THEN 'Reserve not met on 6/1/24 at $24,000'
          WHEN flaw('before_close') THEN 'Reserve not met on 05/31/24 at USD $24,000'
          WHEN flaw('wrong_amount') THEN 'Reserve not met on 06/01/24 at USD $24,100'
          WHEN won() THEN 'Sold on 06/01/24 for USD $24,000.00 to example'
          ELSE 'Reserve not met on 06/01/24 at USD $24,000' END)))) structured_data
 FROM (VALUES ('witness'),('another')) src(n) WHERE n='witness' OR flaw('tie');
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $body$
BEGIN
  RETURN (
WITH header_form AS (SELECT '{"form":"reserved"}'::jsonb doc WHERE flaw('reserved')),
cab_sale AS (SELECT 1 WHERE false),cab_cancelled AS (SELECT '{}'::jsonb doc WHERE false),
price AS ( /* cab_appearance_v1 */
 SELECT CASE WHEN p_vehicle_id=md5('watch')::uuid THEN 'bid' ELSE 'sold' END AS price_kind,
   false classified,CASE WHEN p_vehicle_id=md5('watch')::uuid THEN 23800 WHEN won() THEN 24000 ELSE 19500 END price_amount,
   CASE WHEN p_vehicle_id=md5('watch')::uuid OR won() THEN lot() ELSE 'https://auction.example.test/old' END url
),
price_claim AS (
 SELECT jsonb_build_object('unit','USD','value',price_amount,'observed_at','2023-06-01T00:00:00Z',
  'source',jsonb_build_object('url',url,'kind','listing','method',price_kind)) AS claim,'original'::text label FROM price
),
shown AS (SELECT 1)
SELECT jsonb_build_object('vehicle_id',p_vehicle_id,'sections',jsonb_build_array(jsonb_build_object(
    'kind','masthead','listing',public.vehicle_listing_state(p_vehicle_id),
    'price',(SELECT c.claim FROM price_claim c CROSS JOIN price p),
    'priceLabel',(SELECT label FROM price_claim),
    'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))),jsonb_build_object('kind','strip')))
  );
END;
$body$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,auction_events_canonical,auction_events,vehicle_events,vehicle_observations TO anon;
SELECT set_config('test.definition',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
SET ROLE anon;
SET test.relist='ok';
SET test.closed='reserve_not_met';
DO $contract$
DECLARE
  key text;
  v text;
  doc jsonb;
BEGIN
  FOREACH v IN ARRAY ARRAY['car','watch'] LOOP
    doc:=vehicle_profile_read(md5(v)::uuid)#>'{sections,0}';
    ASSERT doc#>>'{price,value}'='24000' AND doc#>>'{price,source,method}'='bid'
        AND doc#>>'{price,source,url}'=lot() AND doc->>'priceLabel'='High bid',doc::text;
    ASSERT doc#>>'{header_form,items,0,value,result_kind}'='reserve_not_met';
    ASSERT vehicle_profile_read(md5(v)::uuid)#>>'{sections,1,kind}'='strip';
    ASSERT doc#>>'{header_form,evidence,vehicle_id}'=md5('car')::uuid::text;
    ASSERT doc#>>'{header_form,evidence,tracker_id}'=md5('watch')::uuid::text;
    ASSERT doc#>>'{header_form,items,0,value,on}'='2024-06-01';
    ASSERT doc#>>'{header_form,items,0,action,url}'=lot();
    IF v='car' THEN ASSERT doc#>>'{header_form,prior_sale,value}'='19500';
    ELSE ASSERT doc#>'{header_form,prior_sale}' IS NULL; END IF;
  END LOOP;
  FOREACH key IN ARRAY ARRAY['tracker_vin','private_car','private_watch','deleted_car','deleted_watch',
    'merged_car','merged_watch','changed_year','owner_car','owner_watch','finish','changed_native',
    'rejected','withdrawn_current','currency','episode_later','episode_other','episode_watch','conflict',
    'count','basis','subsequent','second_result','retired','replacement','wrong_monitor','bad_time',
    'unapproved','edited','wrong_clock','unknown_currency','before_close','wrong_amount','tie',
    'active_listing','private_message','reserved','later_sale','tracker_sale','outcome'] LOOP
    PERFORM set_config('test.relist',key,false);
    FOREACH v IN ARRAY ARRAY['car','watch'] LOOP
      doc:=vehicle_profile_read(md5(v)::uuid)#>'{sections,0}';
      ASSERT doc->>'priceLabel'='original',key||' '||v||' '||doc::text;
      IF key='reserved' THEN ASSERT doc#>>'{header_form,form}'='reserved';
      ELSE ASSERT doc->'header_form'='null'::jsonb,key; END IF;
    END LOOP;
  END LOOP;
  PERFORM set_config('test.relist','withdrawn_prior',false);
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='original';
  PERFORM set_config('test.relist','ok',false);
  PERFORM set_config('test.closed','sold',false);
  FOREACH v IN ARRAY ARRAY['car','watch'] LOOP
    doc:=vehicle_profile_read(md5(v)::uuid)#>'{sections,0}';
    ASSERT doc#>>'{price,value}'='24000' AND doc#>>'{price,source,method}'='sold'
      AND doc->>'priceLabel'='Last recorded sale' AND doc#>>'{header_form,items,0,value,result_kind}'='sold',doc::text;
    ASSERT doc#>'{header_form,prior_sale}' IS NULL;
  END LOOP;
  RAISE NOTICE 'Both public records, sale and reserve miss, earlier sale and 40 conflicting states checked';
END
$contract$;
RESET ROLE;
\ir ../rollbacks/20261222232229_bat_relisted_close_header_down.sql
\ir ../rollbacks/20261222232229_bat_relisted_close_header_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
END $$;
