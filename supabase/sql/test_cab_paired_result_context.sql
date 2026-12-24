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
 SELECT * FROM jsonb_to_record(fixture()->'vehicle') v(id uuid,is_public boolean,status text,listing_kind text,
   deleted_at timestamptz,merged_into_vehicle_id uuid,is_for_sale boolean,asking_price numeric,
   listing_url text,discovery_url text,sale_price numeric,sale_status text,auction_status text,auction_outcome text,high_bid numeric,
   vin text,year int,ownership_verified boolean,user_id uuid,owner_id uuid,uploaded_by uuid,owner_shop_id uuid,
   created_by_user_id uuid,sale_date date,sold_price numeric,winning_bid numeric);
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'auctions') a(id uuid,vehicle_id uuid,source text,source_listing_id text,
   source_url text,lot_number text,outcome text,high_bid numeric,winning_bid numeric,auction_end_date timestamptz,
   currency_code text,price_basis_conflict boolean,raw_data jsonb);
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'events') e(id uuid,vehicle_id uuid,source_platform text,source_listing_id text,
   source_url text,lot_number text,event_type text,event_status text,duplicate_of_event_id uuid,sale_truth_role text,
   identity_check text,source_suspect text[],price_basis_conflict boolean,price_verification text,currency_code text,
   ended_at timestamptz,current_price numeric,high_bid numeric,final_price numeric,sold_at timestamptz,sale_outcome text,
   extraction_source text,extraction_method text,extracted_at timestamptz,metadata jsonb,merged_from_vehicle_id uuid,
   extractor_version text,high_bid_currency text,bid_count int);
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'observations') o(id uuid,vehicle_id uuid,kind text,source_identifier text,
   source_url text,extraction_method text,is_superseded boolean,observed_at timestamptz,structured_data jsonb,extraction_metadata jsonb,superseded_by uuid);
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
  RETURN relist_doc;
END;
$$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,auction_events_canonical,vehicle_events,vehicle_observations TO anon;
SELECT set_config('test.definition',pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261223013755_cab_paired_result_context.sql
\ir ../migrations/20261223013755_cab_paired_result_context.sql
SET ROLE anon;
DO $test$
DECLARE
  car uuid := '12341234-0000-4000-8000-000000000001';
  prev uuid := '12341234-0000-4000-8000-000000000002';
  evt uuid := '12341234-0000-4000-8000-000000000003';
  a1 uuid := '12341234-0000-4000-8000-000000000004';
  a2 uuid := '12341234-0000-4000-8000-000000000005';
  ob uuid := '12341234-0000-4000-8000-000000000006';
  snap uuid := '12341234-0000-4000-8000-000000000007';
  lot text := '2aBCdeFg';
  url text := 'https://carsandbids.com/auctions/2aBCdeFg/year-make-model';
  old_url text := 'https://carsandbids.com/auctions/3aBCdeFg/year-make-model';
  sha text := repeat('a',64);
  past text := '2024-12-10T18:44:00Z';
  sold text := '2025-03-01T22:39:00Z';
  seen text := '2025-03-02T06:21:02Z';
  serial text := 'ABCDEF1234567';
  modern text := 'EXAMPLE0000000000';
  parent jsonb := jsonb_build_object('id',car,'is_public',true,'listing_kind','vehicle','status','active',
      'year',1979,'vin',serial,'sale_status','not_sold','listing_url',old_url,'high_bid',4400,
      'auction_status','ended','auction_outcome','reserve_not_met');
  event jsonb := jsonb_build_object('id',evt,'vehicle_id',car,'source_platform','cars_and_bids','source_listing_id',lot,
      'source_url',url,'event_type','auction','event_status','sold','current_price',3700,'final_price',3700,
      'extraction_source','carsandbids_snapshot','extraction_method','dom_parse','extracted_at','2025-03-03T00:00:00Z',
      'extractor_version','extract-cars-and-bids-core:3','ended_at',sold,'sold_at',sold,
      'metadata',jsonb_build_object('auction_observation_id',ob,'repeat_snapshot_id',snap,'html_sha256',sha,
          'repeat_anchor',jsonb_build_object('event_id',prev,'auction_id',a1,'listing_id','3aBCdeFg',
             'snapshot_id','12341234-0000-4000-8000-000000000008','html_sha256',repeat('b',64))));
  old_event jsonb := jsonb_build_object('id',prev,'vehicle_id',car,'source_platform','cars_and_bids','source_listing_id','3aBCdeFg',
      'source_url',old_url,'event_type','auction','event_status','reserve_not_met','sale_outcome','bid_to','ended_at',past,
      'high_bid',4400,'current_price',4400,'currency_code','USD');
  auction jsonb := jsonb_build_object('id',a2,'vehicle_id',car,'source','cars_and_bids','source_listing_id',lot,
      'source_url',url,'outcome','sold','high_bid',3700,'winning_bid',3700,'auction_end_date',sold,
      'raw_data',jsonb_build_object('repeat_event_id',evt,'snapshot_fetched_at',seen));
  old_auction jsonb := jsonb_build_object('id',a1,'vehicle_id',car,'source','cars_and_bids','source_listing_id','3aBCdeFg',
      'source_url',old_url,'outcome','reserve_not_met','high_bid',4400,'auction_end_date',past);
  observation jsonb := jsonb_build_object('id',ob,'vehicle_id',car,'source_identifier',lot,'source_url',url,
      'extraction_method','dom_parse','is_superseded',false,'kind','listing','observed_at',seen,
      'structured_data',jsonb_build_object('year',1979,'listing_url',url,'sale_status','sold','sale_price',3700),
      'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('html_sha256',sha,'import_metadata',
        jsonb_build_object('printed_chassis',serial,'shared_gallery',jsonb_build_object('method','cab_gallery_appearances_v1',
          'snapshot_id',snap,'counterpart',(event#>'{metadata,repeat_anchor}')||jsonb_build_object('url',old_url))))));
  x jsonb := jsonb_build_object('vehicle',parent,'observations',jsonb_build_array(observation),
     'events',jsonb_build_array(event,old_event),'auctions',jsonb_build_array(auction,old_auction),
     'label','High bid','price',jsonb_build_object('value',4400,'unit','USD','observed_at','2024-12-10T00:00:00+00:00',
          'source',jsonb_build_object('kind','listing','method','bid','url',old_url)));
  doc jsonb; change jsonb; path text; edited jsonb;
  item text; ask integer; link text; seen_ad text; posted text; expires text; raw jsonb;
  ad jsonb; snap_ad uuid; event_ad uuid; observed_ad uuid;
  pins jsonb:='[]'; other_events jsonb:='[]'; witnesses jsonb:='[]'; n integer;
BEGIN
  ASSERT (SELECT NOT prosecdef AND provolatile='s' FROM pg_proc WHERE oid='vehicle_profile_read(uuid)'::regprocedure);
  ASSERT NOT has_function_privilege('public','vehicle_profile_read(uuid)','execute');
  PERFORM set_config('test.episode',x::text,false);
  doc:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT doc#>>'{price,value}'='3700' AND doc#>>'{price,source,url}'=url AND doc#>>'{price,source,method}'='sold',doc::text;
  ASSERT doc#>>'{header_form,items,0,value,on}'='2025-03-01' AND doc#>>'{header_form,items,1,value,amount}'='4400';
  ASSERT doc#>>'{header_form,items,1,key}'='earlier_bid' AND doc#>>'{header_form,items,1,action,url}'=old_url;
  ASSERT vehicle_profile_read(prev)#>>'{sections,0,price,value}'='4400';
  FOR path, change IN SELECT * FROM jsonb_each('{
    "events,0,metadata,html_sha256":"edited","events,0,source_url":"https://example.test/",
    "events,0,current_price":4000,"events,0,currency_code":"EUR","events,0,metadata,withdrawn_at":"later",
    "events,0,price_basis_conflict":true,"events,1,high_bid":7400,"events,1,sale_outcome":"sold",
    "events,1,ended_at":"2025-04-04","auctions,1,winning_bid":7400,"auctions,0,high_bid":3,
    "observations,0,structured_data,vin":"modern","observations,0,structured_data,private":true,
    "observations,0,is_superseded":true,"observations,0,extraction_metadata,raw,import_metadata,printed_chassis":"mismatch",
    "vehicle,is_public":false,"vehicle,year":2015,"vehicle,ownership_verified":true,"vehicle,sale_price":2,
    "other":{"form":"unrelated"},"listing":{"live":true},"price,value":9900,"price,reported_agreement":{},
    "price,observed_at":"2024-12-09T00:00:00+00:00"
  }'::jsonb) LOOP
    edited:=jsonb_set(x,string_to_array(path,','),change);
    PERFORM set_config('test.episode',edited::text,false);
    doc:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT doc->'price'=edited->'price' AND doc->'header_form'=coalesce(edited->'other','null'),path;
  END LOOP;

  -- One terminated and one later fixed-price ad. Neither is a sale.
  FOR n IN 1..2 LOOP
    item:='10000000000'||n;
    ask:=CASE n WHEN 1 THEN 9200 ELSE 8300 END;
    link:='https://www.ebay.com/itm/'||item;
    snap_ad:=md5('page'||n)::uuid; event_ad:=md5('ad'||n)::uuid; observed_ad:=md5('reading'||n)::uuid;
    posted:=CASE n WHEN 1 THEN '2025-01-19T13:02:30Z' ELSE '2025-03-04T13:02:30Z' END;
    expires:=CASE n WHEN 1 THEN '2025-02-28T13:02:30Z' ELSE '2025-03-14T13:02:30Z' END;
    seen_ad:=CASE n WHEN 1 THEN '2025-02-01T04:02:00Z' ELSE '2025-03-04T13:52:30Z' END;
    pins:=pins||jsonb_build_object('event_id',event_ad,'listing_id',item,'snapshot_id',snap_ad,
      'html_sha256',repeat('c',64),'observation_id',observed_ad);
    raw:=jsonb_build_object('price',jsonb_build_object('kind','buy_it_now','currency','USD','amount',ask),
       'snapshot_id',snap_ad,'item_id','v1|'||item||'|0','listing_posted_at',posted,'listing_ends_at',expires,
       'listing_vin',jsonb_build_object('vin',modern));
    ad:=jsonb_build_object('id',event_ad,'source_platform','ebay_motors','event_type','listing','vehicle_id',car,
        'source_url',link,'source_listing_id',item,'event_status',CASE n WHEN 1 THEN 'ended' ELSE 'active' END,
        'ended_at',CASE WHEN n=1 THEN expires END,'current_price',ask,'currency_code','USD',
        'metadata',raw||jsonb_build_object('price_kind','buy_it_now','currency','USD','buying_options',jsonb_build_array('FIXED_PRICE'),
          'observation_id',observed_ad,'listing_vin',modern));
    other_events:=other_events||ad;
    witnesses:=witnesses||jsonb_build_object('id',observed_ad,'source_identifier',item,'source_url',link,
      'vehicle_id',car,'is_superseded',false,'extraction_method','ebay_browse_api_v1','observed_at',seen_ad,
      'kind','listing','extraction_metadata',jsonb_build_object('raw',raw),'structured_data',jsonb_build_object('vin',modern));
    x:=jsonb_build_object('vehicle',jsonb_build_object('id',car,'is_public',true,'listing_kind','vehicle','status','discovered',
         'sale_status','available','asking_price',9200,'year',1994,'vin',modern,'listing_url','https://ebay.com/itm/100000000001'),
      'observations',jsonb_build_array(observation||jsonb_build_object('structured_data',jsonb_build_object(
        'year',1994,'vin',modern,'listing_url',url,'sale_status','not_sold','high_bid',3700),
        'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('html_sha256',sha,
          'import_metadata',jsonb_build_object('classified_anchors',pins)))))||witnesses,
      'events',jsonb_build_array((event-'sold_at'-'final_price')||jsonb_build_object('event_status','reserve_not_met',
        'metadata',((event->'metadata')-'repeat_anchor')||jsonb_build_object('classified_anchors',pins)))||other_events,
      'auctions',jsonb_build_array((auction-'winning_bid')||'{"outcome":"reserve_not_met"}'::jsonb),
      'label','Asking','price','{"value":9200,"unit":"USD",
        "source":{"kind":"listing","method":"ask","url":"https://ebay.com/itm/100000000001"}}'::jsonb);
    PERFORM set_config('test.episode',x::text,false);
    doc:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT doc#>>'{price,value}'='3700' AND doc#>>'{price,source,method}'='bid' AND doc->>'priceLabel'='High bid',doc::text;
    ASSERT doc#>>'{header_form,items,0,value,reported}'='reserve_not_met' AND doc#>>'{header_form,items,0,action,url}'=url;
    ASSERT jsonb_array_length(doc#>'{header_form,items}')=n+1 AND doc#>>'{header_form,items,1,key}'='observed_ask';
    ASSERT doc#>>'{header_form,items,1,action,url}'=link AND doc#>'{header_form,items,1,value,amount}'=to_jsonb(ask);
    ASSERT doc#>>'{header_form,items,1,value,on}'=left(seen_ad,10);
    ASSERT strpos(doc::text,modern)=0 AND strpos(doc::text,sha)=0;
  END LOOP;
  FOR path, change IN SELECT * FROM jsonb_each('{
    "events,0,metadata,classified_anchors":{},"events,0,event_status":"sold","events,1,event_type":"auction",
    "events,1,current_price":9999,"events,1,currency_code":"EUR","events,1,high_bid":9200,"events,2,metadata,buying_options":["AUCTION"],
    "events,2,source_listing_id":"different","events,1,metadata,price_kind":"bid","events,1,metadata,listing_posted_at":"bad",
    "observations,2,structured_data,vin":"mismatch","observations,1,extraction_metadata,raw,price,amount":47,
    "observations,2,extraction_metadata,raw,price,kind":"bid","observations,1,structured_data,private":true,
    "observations,2,is_superseded":true,"auctions,0,winning_bid":3700,"auctions,0,raw_data,post_auction_sale":{"price":4400},
    "vehicle,is_for_sale":true,"vehicle,sale_status":"sold","vehicle,asking_price":8300,"vehicle,vin":"other",
    "price,qualification":{},"price,observed_at":"2025-03-21T11:00:00Z","price,source,method":"bid","price,unit":"JPY"
  }'::jsonb) LOOP
    edited:=jsonb_set(x,string_to_array(path,','),change);
    PERFORM set_config('test.episode',edited::text,false);
    doc:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT doc->'price'=edited->'price' AND doc->'header_form'='null',path;
  END LOOP;
  FOREACH edited IN ARRAY ARRAY[x#-'{observations,1}', x#-'{events,2}', jsonb_set(x,'{events}',(x->'events')||ad)] LOOP
    PERFORM set_config('test.episode',edited::text,false);
    ASSERT vehicle_profile_read(car)#>'{sections,0,price}'=edited->'price';
  END LOOP;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20261223013755_cab_paired_result_context_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
END $$;
