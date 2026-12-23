-- PG17, disposable database only. Verify each form as anon and preserve other headers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION fixture() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT current_setting('test.episode')::jsonb $$;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_record(fixture()->'vehicle') v(id uuid,is_public boolean,listing_kind text,
   deleted_at timestamptz,merged_into_vehicle_id uuid,is_for_sale boolean,asking_price numeric,
   listing_url text,sale_price numeric,sale_status text,auction_outcome text,high_bid numeric,
   canonical_platform text,sold_price numeric,winning_bid numeric);
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'events') e(id uuid,vehicle_id uuid,source_platform text,source_listing_id text,
   source_url text,event_type text,event_status text,duplicate_of_event_id uuid,price_kind text,
   identity_check text,source_suspect text[],price_basis_conflict boolean,price_verification text,currency_code text,
   ended_at timestamptz,current_price numeric,high_bid numeric,final_price numeric,sold_at timestamptz,sale_outcome text,
   metadata jsonb,merged_from_vehicle_id uuid,bid_count int);
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'observations') o(id uuid,vehicle_id uuid,kind text,source_identifier text,
   source_url text,extraction_method text,is_superseded boolean,observed_at timestamptz,structured_data jsonb,
   superseded_by uuid,source_id uuid,subject_type text,subject_id uuid,ingested_at timestamptz);
CREATE VIEW classified_asks_live WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'board') q(vehicle_id uuid,event_id uuid,observation_id uuid,
   source_platform text,current_price numeric,witnessed_at timestamptz,live_until timestamptz);
CREATE VIEW classified_ask_sources AS SELECT 'craigslist'::text source_platform,true admitted,
   '10000000-0000-0000-0000-000000000003'::uuid observation_source_id;
CREATE FUNCTION observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='listing' AND NOT $2?'private' $$;
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SET timezone='UTC' SET plan_cache_mode='force_generic_plan' AS $$
DECLARE
  relist_doc jsonb;
  relist_head jsonb;
  relist_change jsonb;
BEGIN
  -- cab_appearance_v1. Synthetic base including /* cab_agreement_v1 */.
  WITH header_form AS (SELECT fixture()->'other' AS doc WHERE fixture()?'other'),
       cab_cancelled AS (SELECT '{}'::jsonb AS doc WHERE false)
  SELECT jsonb_build_object('vehicle_id',fixture()#>>'{vehicle,id}',
    'sections',jsonb_build_array(jsonb_build_object('kind','masthead','priceLabel',fixture()->>'label',
      'price',fixture()->'price','listing',fixture()->'listing',
      'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled)))))
  INTO relist_doc;
  -- bat_relisted_close_v1. Unrelated paths must reach this same fallback.
  relist_head := relist_doc#>'{sections,0}';
  -- end_cab_paired_result_v1.
  RETURN relist_doc;
END;
$$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,classified_asks_live,classified_ask_sources,vehicle_events,vehicle_observations TO anon;
SELECT set_config('test.definition',pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261223050539_classified_profile_price.sql
\ir ../migrations/20261223050539_classified_profile_price.sql
SET ROLE anon;
DO $test$
DECLARE
  car uuid:='10000000-0000-0000-0000-000000000001';
  appearance uuid:='10000000-0000-0000-0000-000000000002';
  publisher uuid:='10000000-0000-0000-0000-000000000003';
  report uuid:='10000000-0000-0000-0000-000000000004';
  prior uuid:='10000000-0000-0000-0000-000000000005';
  url text:='https://www.craigslist.org/view/d/example-car/AaBb123';
  parent_url text:=replace(url,'www.','');
  post text:='9123456789';
  ad jsonb:=jsonb_build_object('id',car,'is_public',true,'listing_kind','vehicle','is_for_sale',true,
    'asking_price',4000,'listing_url',parent_url,'sale_status','available','canonical_platform','craigslist');
  price jsonb:=jsonb_build_object('value',4000,'unit','','observed_at','2025-12-01T04:00:00Z','trust',0.5,
    'source',jsonb_build_object('kind','listing','method','ask','label','CRAIGSLIST','url',parent_url));
  receipt jsonb:=jsonb_build_object('id',report,'kind','listing','source_url',url,'source_id',publisher,'vehicle_id',car,
    'subject_type','vehicle','source_identifier',post,'observed_at','2026-01-02T18:35:12.123Z',
    'ingested_at','2026-01-02T18:35:13Z','extraction_method','html_parse','is_superseded',false,
    'structured_data',jsonb_build_object('listing_asking_price',4000));
  old jsonb:=receipt||jsonb_build_object('id',prior,'observed_at','2025-12-08T19:00:00Z',
    'structured_data',jsonb_build_object('listing_asking_price',6500));
  checked text:='2026-01-03T02:00:00.11Z';
  meta jsonb:=jsonb_build_object('source','ingest','source_observed_at',checked,'last_checked_at',checked,
    'snapshot_id','20000000-0000-0000-0000-000000000001','observation_id',report);
  event jsonb:=jsonb_build_object('id',appearance,'vehicle_id',car,'event_status','active','event_type','listing',
    'source_platform','craigslist','source_url',url,'source_listing_id',post,'current_price',4000,'metadata',meta);
  board jsonb:=jsonb_build_object('vehicle_id',car,'event_id',appearance,'observation_id',report,'source_platform','craigslist',
    'witnessed_at',checked,'current_price',4000,'live_until',now()+interval '1 day');
  live jsonb:=jsonb_build_object('vehicle',ad,'label','Asking · currency unrecorded','price',price,
    'events',jsonb_build_array(event),'observations',jsonb_build_array(receipt,old),'board',jsonb_build_array(board));
  gone jsonb:=live||jsonb_build_object('board','[]'::jsonb,'events',jsonb_build_array(event||jsonb_build_object(
    'event_status','ended','ended_at',checked,'metadata',meta||jsonb_build_object('removal',jsonb_build_object(
      'observed_at',checked,'basis','revisit','http_status',410,'snapshot_id','20000000-0000-0000-0000-000000000002')))));
  h jsonb;
  edit record;
  changed jsonb;
BEGIN
  PERFORM set_config('test.episode',live::text,true);
  h:=public.vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{header_form,status}'='seen' AND h#>>'{header_form,post_id}'=post;
  ASSERT (h#>>'{price,observed_at}')::timestamptz=(receipt->>'observed_at')::timestamptz;
  ASSERT (h#>>'{header_form,checked_at}')::timestamptz=checked::timestamptz;
  ASSERT h#>>'{price,source,id}'=report::text AND h#>>'{price,source,url}'=url;
  ASSERT h#>>'{price,unit}'='' AND h#>'{price,value}'='4000' AND h->>'priceLabel'=live->>'label';
  ASSERT jsonb_array_length(h#>'{header_form,reports}')=2 AND h#>>'{header_form,reports,1,amount}'='6500';
  ASSERT h#>'{header_form,http_status}'='null' AND h#>'{price,qualification}' IS NULL;

  ASSERT (h#>>'{header_form,checked_at}')::timestamptz=checked::timestamptz;
  -- The 403 writer stamps both clocks while retaining the price and
  -- observation. Keep the price history, never date it to that attempt.
  FOREACH changed IN ARRAY ARRAY[
      jsonb_set(live,'{events,0,metadata,last_check_status}','403'),
      jsonb_set(live,'{events,0,metadata,last_check_status}','"403"'),
      jsonb_set(live,'{events,0,metadata,last_checked_at}','"2025-12-01"'),
      live #- '{events,0,metadata,last_checked_at}'] LOOP
    PERFORM set_config('test.episode',changed::text,true);
    h:=public.vehicle_profile_read(car)#>'{sections,0}';
    ASSERT h#>>'{header_form,status}'='seen' AND jsonb_array_length(h#>'{header_form,reports}')=2;
    ASSERT (h#>>'{header_form,checked_at}')::timestamptz=(receipt->>'observed_at')::timestamptz;
  END LOOP;

  PERFORM set_config('test.episode',gone::text,true);
  h:=public.vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{header_form,status}'='removed' AND h#>>'{header_form,http_status}'='410';
  ASSERT h->>'priceLabel'='Last ask · currency unrecorded' AND h#>>'{price,source,method}'='ask';
  ASSERT h#>>'{price,qualification,limitation}' LIKE '%outcome unknown.%';
  ASSERT (h#>>'{price,observed_at}')::timestamptz<(h#>>'{header_form,checked_at}')::timestamptz;
  PERFORM set_config('test.episode',jsonb_set(gone,'{events,0,metadata,removal,http_status}','404')::text,true);
  ASSERT public.vehicle_profile_read(car)#>>'{sections,0,header_form,status}'='removed';

  -- An unrelated or withdrawn amount cannot appear as history.
  FOR edit IN SELECT * FROM jsonb_each('{"source_identifier":"1234567890","is_superseded":true,
    "structured_data,private":true,"structured_data,listing_asking_price":"6500","subject_type":"user",
    "source_url":"https://www.craigslist.org/view/d/example-car/aabb123","observed_at":"infinity"}') LOOP
    changed:=jsonb_set(live,string_to_array('observations,1,'||edit.key,','),edit.value);
    PERFORM set_config('test.episode',changed::text,true);
    ASSERT jsonb_array_length(public.vehicle_profile_read(car)#>'{sections,0,header_form,reports}')=1,edit.key;
  END LOOP;
  -- Any competing price clock, stale board, or incorrect capture falls back.
  FOR edit IN SELECT * FROM jsonb_each('{
    "board,0,current_price":6500,"board,0,live_until":"2000-01-01","board,0,observation_id":null,
    "board,0,event_id":null,"board,0,witnessed_at":"2026-01-01","board,0,source_platform":"other",
    "price,value":6500,"price,unit":"USD","price,source,method":"bid","price,qualification":{},
    "listing":{},"vehicle,asking_price":1000,"vehicle,is_public":false,"vehicle,listing_kind":"non_vehicle_item",
    "vehicle,sale_price":4000,"vehicle,high_bid":3000,"vehicle,auction_outcome":"reserve_not_met",
    "vehicle,canonical_platform":"facebook_marketplace","vehicle,listing_url":"https://example.com",
    "events,0,identity_check":"mismatch","events,0,current_price":6300,"events,0,sold_at":"2026-01-02",
    "events,0,event_status":"ended","events,0,metadata,observation_id":"wrong",
    "events,0,metadata,source_observed_at":"never","events,0,metadata,removal":{},
    "observations,0,source_identifier":"1111111","observations,0,vehicle_id":null,
    "observations,0,structured_data,listing_asking_price":3980,"observations,0,is_superseded":true,
    "observations,0,subject_id":"30000000-0000-0000-0000-000000000001","observations,0,structured_data,private":true,
    "observations,0,subject_type":"user","observations,0,source_id":null,"observations,0,kind":"comment",
    "observations,0,ingested_at":"infinity","observations,1,observed_at":"2026-01-03"
  }') LOOP
    changed:=jsonb_set(live,string_to_array(edit.key,','),edit.value);
    PERFORM set_config('test.episode',changed::text,true);
    h:=public.vehicle_profile_read(car)#>'{sections,0}';
    ASSERT h->>'header_form' IS NULL AND h->'price'=changed->'price',edit.key;
  END LOOP;
  FOR edit IN SELECT * FROM jsonb_each('{
    "events,0,metadata,removal,http_status":500,"events,0,metadata,removal,basis":"search",
    "events,0,metadata,removal,snapshot_id":null,"events,0,metadata,removal,observed_at":"2026-01-03",
    "events,0,ended_at":"2025-12-04","events,0,sale_outcome":"sold","events,0,final_price":4000
  }') LOOP
    changed:=jsonb_set(gone,string_to_array(edit.key,','),edit.value);
    PERFORM set_config('test.episode',changed::text,true);
    ASSERT public.vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL,edit.key;
  END LOOP;
  FOREACH changed IN ARRAY ARRAY[gone||jsonb_build_object('board',live->'board'),
      gone||jsonb_build_object('events',(gone->'events')||jsonb_build_array(event||jsonb_build_object('id',prior)))] LOOP
    PERFORM set_config('test.episode',changed::text,true);
    ASSERT public.vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL;
  END LOOP;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20261223050539_classified_profile_price_down.sql
\ir ../rollbacks/20261223050539_classified_profile_price_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
END $$;
