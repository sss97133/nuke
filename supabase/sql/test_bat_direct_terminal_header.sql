-- Only synthetic views in a disposable PostgreSQL 17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION flaw(s text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.direct',true)=s $$;
CREATE FUNCTION won() RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.result',true)='sold' $$;
CREATE FUNCTION lot() RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'https://bringatrailer.com/listing/1988-test-car-3'::text $$;
CREATE FUNCTION closed_at() RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
  SELECT timestamptz '2024-06-01T20:00:00Z' $$;
CREATE FUNCTION receipt_time() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN flaw('bad_time') THEN 'bad'
              WHEN flaw('late_clock') THEN '2038-06-01T20:00:05Z' ELSE '2024-06-01T20:00:05Z' END $$;
CREATE FUNCTION observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT NOT flaw('private_message') $$;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT md5('car')::uuid id,CASE WHEN NOT flaw('no_vin') THEN 'EXAMPLE-CHASSIS' END vin,
   NOT flaw('private') is_public,'active'::text status,'vehicle'::text listing_kind,
   CASE WHEN flaw('deleted') THEN closed_at() END deleted_at,
   CASE WHEN flaw('merged') THEN md5('merged')::uuid END merged_into_vehicle_id,
   lot() listing_url,lot() bat_auction_url,NULL::text platform_url,NULL::text discovery_url,
   1988 AS year,'Example'::text make,NULL::uuid user_id,CASE WHEN flaw('owned') THEN md5('owner')::uuid END owner_id,
   NULL::uuid uploaded_by,NULL::uuid owner_shop_id,NULL::uuid created_by_user_id,false ownership_verified,
   flaw('listed') is_for_sale,NULL::numeric asking_price,24000 high_bid,
   CASE WHEN won() OR flaw('conflict') THEN 24000 END sale_price,
   CASE WHEN flaw('unit') THEN 'CAD' END sale_price_currency,
   NULL::numeric sold_price,NULL::numeric winning_bid,NULL::numeric bat_sold_price,NULL::date bat_sale_date,
   CASE WHEN won() THEN 'sold' WHEN flaw('settled') THEN 'ended' ELSE 'auction_live' END sale_status,
   'active'::text auction_status,CASE WHEN flaw('pending') THEN NULL WHEN flaw('reserve_conflict') THEN 'conflict'
     WHEN won() THEN 'reserve_met' ELSE 'reserve_not_met' END reserve_status,
   CASE WHEN won() THEN 'sold' ELSE 'reserve_not_met' END auction_outcome,
   CASE WHEN flaw('outcome') THEN 'ended' WHEN won() THEN 'sold' ELSE 'reserve_not_met' END canonical_outcome,
   CASE WHEN won() THEN date '2024-06-01' END sale_date,
   CASE WHEN flaw('future') THEN '2024-06-01T20:15:00Z' ELSE '2024-06-01T19:50:00Z' END auction_end_date,
   jsonb_build_object('platform','bringatrailer','source','bat_auctions_page','external_id',
       CASE WHEN flaw('changed_native') THEN '55556' ELSE '55555' END) origin_metadata;
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,md5(CASE WHEN n='other' THEN 'other' ELSE 'car' END)::uuid vehicle_id,
   'bat'::text source_platform,'auction'::text event_type,
   CASE WHEN flaw('open') THEN 'active' WHEN won() THEN 'sold' ELSE 'ended' END event_status,
   CASE n WHEN 'later' THEN closed_at()+interval '1 day' ELSE closed_at() END ended_at,
   CASE n WHEN 'later' THEN lot()||'-4' WHEN 'other' THEN lot()||'/' ELSE lot() END source_url,
   substr(lot(),9) source_listing_id,NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id,
   NULL::text sale_truth_role,NULL::text[] source_suspect,CASE WHEN flaw('rejected') THEN 'mismatch' END identity_check,
   jsonb_build_object('live_stream',jsonb_build_object('terminal_received_at',receipt_time(),
     'terminal_observation_id',md5(CASE WHEN flaw('wrong_id') THEN 'other' ELSE 'witness' END)::uuid))
     || CASE WHEN flaw('withdrawn_event') THEN '{"withdrawn_at":"2024-08-03"}'::jsonb ELSE '{}'::jsonb END metadata,
   NULL::text sale_outcome,CASE WHEN flaw('currency') THEN 'CAD' END currency_code,NULL::text high_bid_currency,
   false price_basis_conflict,24000 current_price,NULL::numeric high_bid,9 bid_count,
   CASE WHEN won() THEN 24000 END final_price,CASE WHEN won() THEN closed_at() END sold_at
 FROM (VALUES ('current'),('later'),('other')) events(n) WHERE n='current' OR flaw('episode_'||n);
CREATE VIEW auction_events WITH (security_invoker=true) AS
 SELECT md5(n)::uuid id,md5(CASE WHEN n='competing' THEN 'other' ELSE 'car' END)::uuid vehicle_id,
   'bat'::text source,lot() source_url,lot() canonical_listing_url,closed_at() auction_end_date,
   CASE WHEN won() THEN 'sold' ELSE 'reserve_not_met' END outcome,24000::numeric high_bid,
   CASE WHEN won() THEN 24000 END winning_bid,CASE WHEN won() THEN 24000 END hammer_price,
   CASE WHEN flaw('count') THEN 8 ELSE 9 END total_bids,
   NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id,NULL::text currency_code,flaw('basis') price_basis_conflict,
   CASE WHEN flaw('subsequent') THEN '{"post_auction_sale":{"price":21000}}'::jsonb ELSE '{}'::jsonb END raw_data
 FROM (VALUES ('result'),('competing')) x(n) WHERE n='result' OR flaw('second_result');
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS SELECT * FROM auction_events;
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT md5('witness')::uuid id,md5('car')::uuid vehicle_id,closed_at()+interval '2 seconds' observed_at,
  'sale_result'::text kind,lot() source_url,
  '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid source_id, 'bat_public_live_v1'::text extraction_method,
  flaw('retired') is_superseded,CASE WHEN flaw('replacement') THEN md5('new')::uuid END superseded_by,
  repeat('a',64) content_hash,
  'public-live:55555:comment-added:comment:888888:'||repeat('a',64) source_identifier,
  jsonb_build_object('binding','bat_auctions_page','native_post_id',55555,'source_url_match',true)
    || CASE WHEN flaw('tracked') THEN '{"binding_resolved_by":"lot_slug"}'::jsonb ELSE '{}'::jsonb END vehicle_match_signals,
  jsonb_build_object('clock_basis','native_comment_timestamp','native_post_id',55555,'received_at',receipt_time(),
    'public_live_frame',jsonb_build_object('event','comment-added','data',jsonb_build_object('post_id',55555,
      'comment',jsonb_build_object('post',55555,'id',888888,'type','bat-bid-reserve',
        'approved',CASE WHEN flaw('unapproved') THEN 0 ELSE 1 END,'wasEdited',flaw('edited'),
        'timestamp',CASE WHEN flaw('wrong_clock') THEN 1717271998 ELSE 1717272002 END,
        'content',CASE WHEN flaw('unknown_currency') THEN 'Reserve not met on 06/01/24 at $24,000'
          WHEN flaw('wrong_symbol') THEN 'Reserve not met on 06/01/24 at EUR $24,000'
          WHEN flaw('wrong_amount') THEN 'Reserve not met on 06/01/24 at EUR €24,100'
          WHEN won() THEN 'Sold on 06/01/24 for GBP £24,000.00 to example'
          WHEN flaw('dollars') THEN 'Reserve not met on 06/01/24 at USD $24,000'
          ELSE 'Reserve not met on 06/01/24 at EUR €24,000' END))))
      || CASE WHEN flaw('withdrawn') THEN '{"withdrawn_at":"2024-08-03"}'::jsonb ELSE '{}'::jsonb END structured_data;
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE
 SET search_path=public,pg_temp SET timezone='UTC' SET plan_cache_mode='force_generic_plan' AS $body$
BEGIN
  RETURN (
WITH header_form AS (SELECT '{"form":"reserved"}'::jsonb doc WHERE flaw('reserved')),
cab_sale AS (SELECT 1 WHERE false),cab_cancelled AS (SELECT '{}'::jsonb doc WHERE false),
price AS ( /* cab_appearance_v1 */
 SELECT CASE WHEN won() THEN 'sold' ELSE 'bid' END price_kind,24000 amount,
   CASE WHEN won() OR flaw('settled') THEN date_trunc('day',closed_at()) END seen,
   CASE WHEN won() THEN 'Last recorded sale' WHEN flaw('settled') THEN 'High bid' ELSE 'Current bid' END label
),
price_claim AS (
 SELECT jsonb_build_object('unit','USD','value',amount,'observed_at',seen,
   'source',jsonb_build_object('url',CASE WHEN flaw('different') THEN lot()||'-2' ELSE lot() END,
   'kind','listing','method',price_kind,'label','BAT')) AS claim,label FROM price
)
SELECT jsonb_build_object('vehicle_id',p_vehicle_id,'sections',jsonb_build_array(jsonb_build_object(
    'kind','masthead','listing',CASE WHEN flaw('active_listing') THEN '{"status":"active"}'::jsonb END,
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
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
SET test.result='reserve_not_met';
SET test.direct='ok';
SET ROLE anon;
DO $$ BEGIN
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='Current bid';
END $$;
RESET ROLE;
SELECT set_config('test.definition',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql
SET ROLE anon;
DO $contract$
DECLARE
  key text;
  outcome text;
  doc jsonb;
  h jsonb;
  c text;
  negatives int:=0;
BEGIN
  FOR key,outcome,c IN SELECT * FROM (VALUES
    ('ok','reserve_not_met','EUR'), ('dollars','reserve_not_met','USD'), ('no_vin','reserve_not_met','EUR'),
    ('settled','reserve_not_met','EUR'), ('pending','reserve_not_met','EUR'), ('ok','sold','GBP')) cases LOOP
    PERFORM set_config('test.direct',key,false);
    PERFORM set_config('test.result',outcome,false);
    doc:=vehicle_profile_read(md5('car')::uuid);
    h:=doc#>'{sections,0}';
    ASSERT doc#>>'{sections,1,kind}'='strip';
    ASSERT h#>>'{header_form,evidence,binding}'='bat_direct_terminal_v1'
      AND h#>>'{header_form,items,0,value,reported}'=outcome
      AND h#>>'{header_form,items,0,value,currency}'=c
      AND h#>>'{header_form,items,0,action,url}'=lot()
      AND h#>>'{header_form,evidence,observation_id}'=md5('witness')::uuid::text
      AND (h#>>'{header_form,evidence,ended_at}')::timestamptz=closed_at()
      AND h#>>'{price,unit}'=c AND h#>>'{price,value}'='24000'
      AND (h#>>'{price,observed_at}')::timestamptz=closed_at()+interval '2 seconds'
      AND h->>'priceLabel'=(CASE WHEN outcome='sold' THEN 'Last recorded sale' ELSE 'High bid' END),key||h::text;
    ASSERT NOT (h::text LIKE '%to example%');
  END LOOP;
  FOREACH outcome IN ARRAY ARRAY['reserve_not_met','sold'] LOOP
    PERFORM set_config('test.result',outcome,false);
    FOREACH key IN ARRAY ARRAY['reserve_conflict','private','deleted','merged','owned','listed','unit','outcome','future','changed_native',
       'open','rejected','wrong_id','withdrawn_event','currency','episode_later','episode_other','count','basis',
       'subsequent','second_result','retired','replacement','tracked','unapproved','edited','wrong_clock','bad_time',
       'late_clock','unknown_currency','wrong_symbol','wrong_amount','withdrawn','reserved','active_listing',
       'different','private_message','conflict'] LOOP
      CONTINUE WHEN outcome='sold' AND key='conflict';
      PERFORM set_config('test.direct',key,false);
      h:=vehicle_profile_read(md5('car')::uuid)#>'{sections,0}';
      ASSERT h#>'{header_form,evidence}' IS NULL AND h#>>'{price,source,label}'='BAT'
        AND h->>'priceLabel'=(CASE WHEN outcome='sold' THEN 'Last recorded sale' ELSE 'Current bid' END),key||h::text;
      negatives:=negatives+1;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'Six source results and % conflicting states checked as anon',negatives;
END
$contract$;
RESET ROLE;
\ir ../rollbacks/20261223182745_bat_direct_terminal_header_down.sql
\ir ../rollbacks/20261223182745_bat_direct_terminal_header_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
  ASSERT NOT (SELECT prosecdef FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
END $$;
