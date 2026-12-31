-- PG17, disposable database only. Exercise the exact price and appearance
-- additions with synthetic views. Only the test role can see the fixture.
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
   listing_url text,discovery_url text,sale_price numeric,sale_status text,auction_status text,auction_outcome text,high_bid numeric);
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
   extractor_version text,high_bid_currency text);
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'observations') o(id uuid,vehicle_id uuid,kind text,source_identifier text,
   source_url text,extraction_method text,is_superseded boolean,observed_at timestamptz,structured_data jsonb,extraction_metadata jsonb);
CREATE FUNCTION vehicle_price_facts(uuid[]) RETURNS TABLE(price_kind text,price_amount numeric,price_as_of timestamptz,
    price_live boolean,platform text,source_url text) LANGUAGE sql STABLE AS $$
  SELECT * FROM jsonb_to_record(fixture()->'price') p(price_kind text,price_amount numeric,price_as_of timestamptz,
    price_live boolean,platform text,source_url text) $$;
CREATE FUNCTION vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET timezone='UTC' AS $$
WITH header_form AS (SELECT fixture()->'other' AS doc WHERE fixture()?'other'),
price AS (
  SELECT p.price_kind, p.price_amount, p.price_as_of, p.price_live, p.platform, p.source_url,
         lower(regexp_replace(coalesce(p.platform, ''), '[_\-\s]+', '', 'g')) IN
           ('craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite') AS classified
  FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p
  WHERE p.price_kind IN ('sold', 'bid', 'ask') AND p.price_amount > 0
  LIMIT 1
),
price_claim AS (
 SELECT jsonb_build_object('value',price_amount,'kind',price_kind,'source',source_url,'day',price_as_of::date) AS claim FROM price
)
SELECT jsonb_build_object('price', (SELECT claim FROM price_claim),
 'header_form', (SELECT doc FROM header_form)) $$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,auction_events_canonical,vehicle_events,vehicle_observations TO anon;
SELECT set_config('test.definition',pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261222210633_cab_profile_appearance.sql
\ir ../migrations/20261222210633_cab_profile_appearance.sql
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
  parent jsonb := jsonb_build_object('id',car,'is_public',true,'listing_kind','vehicle','status','active',
      'sale_status','sold','listing_url',old_url,'sale_price',4400,'auction_status','sold','discovery_url',old_url);
  observation jsonb := jsonb_build_object('id',ob,'vehicle_id',car,'source_identifier',lot,'source_url',url,
      'extraction_method','dom_parse','is_superseded',false,'kind','listing','observed_at',seen,
      'structured_data',jsonb_build_object('sale_status','sold','sale_price',3700),
      'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('html_sha256',sha)));
  event jsonb := jsonb_build_object('id',evt,'vehicle_id',car,'source_platform','cars_and_bids','source_listing_id',lot,
      'source_url',url,'event_type','auction','event_status','sold','current_price',3700,'final_price',3700,
      'extraction_source','carsandbids_snapshot','extraction_method','dom_parse','extracted_at','2025-03-03T00:00:00Z',
      'extractor_version','extract-cars-and-bids-core:3','ended_at',sold,'sold_at',sold,
      'metadata',jsonb_build_object('auction_observation_id',ob,'repeat_snapshot_id',snap,'html_sha256',sha,
          'repeat_anchor',jsonb_build_object('event_id',prev,'auction_id',a1,'listing_id','3aBCdeFg',
             'snapshot_id','12341234-0000-4000-8000-000000000008','html_sha256',repeat('b',64))));
  old_event jsonb := jsonb_build_object('id',prev,'vehicle_id',car,'source_platform','cars_and_bids','source_listing_id','3aBCdeFg',
      'source_url',old_url,'event_type','auction','event_status','sold','ended_at',past,'sold_at',past,'final_price',4400);
  auction jsonb := jsonb_build_object('id',a2,'vehicle_id',car,'source','cars_and_bids','source_listing_id',lot,
      'source_url',url,'outcome','sold','high_bid',3700,'winning_bid',3700,'auction_end_date',sold,
      'raw_data',jsonb_build_object('repeat_event_id',evt,'snapshot_fetched_at',seen));
  old_auction jsonb := jsonb_build_object('id',a1,'vehicle_id',car,'source','cars_and_bids','source_listing_id','3aBCdeFg',
      'source_url',old_url,'outcome','sold','winning_bid',4400,'auction_end_date',past);
  source jsonb;
  x jsonb := jsonb_build_object('vehicle',parent,'observations',jsonb_build_array(observation),
     'events',jsonb_build_array(event,old_event),'auctions',jsonb_build_array(auction,old_auction),
     'price',jsonb_build_object('price_kind','sold','price_amount',4400,'price_live',false,'price_as_of','2024-12-10T00:00:00Z',
        'platform','cars_and_bids','source_url',old_url));
  doc jsonb; change jsonb; path text; edited jsonb;
BEGIN
  ASSERT (SELECT NOT prosecdef AND provolatile='s' FROM pg_proc WHERE oid='vehicle_profile_read(uuid)'::regprocedure);
  ASSERT NOT has_function_privilege('public','vehicle_profile_read(uuid)','execute');
  PERFORM set_config('test.episode',x::text,false);
  doc:=vehicle_profile_read(car);
  ASSERT doc->'price'=jsonb_build_object('value',3700,'kind','sold','day','2025-03-01','source',url), doc::text;
  ASSERT doc->'header_form'='null';
  ASSERT vehicle_profile_read(prev)#>>'{price,value}'='4400';
  FOR path,change IN SELECT key,value FROM jsonb_each('{
    "vehicle,is_public":false, "vehicle,is_for_sale":true, "vehicle,listing_kind":"parts", "vehicle,sale_price":4401,
    "vehicle,deleted_at":"2025-01-02", "vehicle,merged_into_vehicle_id":"12341234-0000-4000-8000-000000000005",
    "events,0,metadata,html_sha256":"other", "events,0,metadata,auction_observation_id":"malformed",
    "events,0,source_listing_id":"other", "events,0,currency_code":"CAD", "events,0,price_basis_conflict":true,
    "events,0,source_suspect":["time"],"events,0,sale_truth_role":"duplicate","events,0,identity_check":"mismatch",
    "events,0,source_url":"https://example.com","events,0,event_status":"ended","events,0,high_bid":7400,
    "events,0,metadata,repeat_anchor,event_id":"stale","events,0,metadata,withdrawn_at":"retracted",
    "events,0,metadata,post_auction_sale":{"price":5000},"events,1,source_listing_id":"2aBCdeFg",
    "events,1,ended_at":"2025-04-04","events,1,final_price":4000,"auctions,1,winning_bid":7400,
    "auctions,0,source":"bat","auctions,0,currency_code":"CAD","auctions,0,price_basis_conflict":true,
    "auctions,0,high_bid":3600,"auctions,0,raw_data,snapshot_fetched_at":"bad","auctions,0,winning_bid":null,
    "auctions,0,raw_data,repeat_event_id":"another","price,price_live":true,"price,price_kind":"ask",
    "price,platform":"craigslist","price,source_url":"https://example.com/other","observations,0,is_superseded":true,"observations,0,source_identifier":"other",
    "observations,0,structured_data,sale_price":4400,"observations,0,observed_at":"2025-03-03",
    "observations,0,extraction_metadata,raw,html_sha256":"wrong"
  }'::jsonb) LOOP
    PERFORM set_config('test.episode',jsonb_set(x,string_to_array(path,','),change)::text,false);
    ASSERT vehicle_profile_read(car)#>>'{price,value}'='4400',path;
  END LOOP;
  FOREACH edited IN ARRAY ARRAY[x||'{"other":{"form":"auction_day"}}'::jsonb,
    jsonb_set(x,'{events}',(x->'events')||event),
    jsonb_set(x,'{events}',(x->'events')||(old_event||jsonb_build_object('id',a2))),
    jsonb_set(x,'{auctions}',(x->'auctions')||(auction||jsonb_build_object('id',ob)))] LOOP
    PERFORM set_config('test.episode',edited::text,false);
    ASSERT vehicle_profile_read(car)#>>'{price,value}'='4400';
  END LOOP;

  -- A previous failed auction has no sale to replace.
  edited:=x||jsonb_build_object('vehicle',parent||'{"sale_status":"ended","auction_outcome":"reserve_not_met","sale_price":null,"high_bid":2900}'::jsonb,
    'price',jsonb_build_object('price_kind','bid','price_amount',2900,'price_live',false,'source_url',old_url),
    'events',jsonb_build_array(event,old_event||'{"event_status":"ended","final_price":null,"sold_at":null,"current_price":2900}'::jsonb),
    'auctions',jsonb_build_array(auction,old_auction||'{"outcome":"reserve_not_met","winning_bid":null,"high_bid":2900}'::jsonb));
  PERFORM set_config('test.episode',edited::text,false);
  ASSERT vehicle_profile_read(car)#>>'{price,value}'='3700';

  -- A terminal cancellation is never a sale or a high bid. Expose only its own source.
  source:=jsonb_build_object('basis','cab_cancelled_recommendation_v1','type','listing_page_snapshot',
    'sha256',sha,'snapshot_id',snap,'listing_observation_id',ob,'observed_at',seen,'lot',lot,'ref',url,
    'vehicle_event_id',prev,'lot_row_id',a2);
  event:=(event-'ended_at'-'sold_at'-'final_price'-'current_price')||jsonb_build_object('event_status','cancelled',
    'metadata',jsonb_build_object('clock_locked_by_supersession',jsonb_build_object('writer','supersede_vehicle_event_episode',
       'fields',jsonb_build_array('event_status'),'superseded_row_id',a1),
       'episode_supersessions',jsonb_build_array(jsonb_build_object('source',source,'superseded_row_id',a1,
          'writer','supersede_vehicle_event_episode','supersedes_event_id',prev,
          'corrections','{"event_status":{"replacement":"cancelled"},"current_price":{"replacement":null}}'::jsonb,
          'citation_match',jsonb_build_object('snapshot',jsonb_build_object('snapshot_id',snap),
              'lot_row',jsonb_build_object('lot_row_id',a2))))));
  x:=jsonb_build_object('vehicle',(parent-'sale_price')||jsonb_build_object('listing_url',url,'discovery_url',lower(url),
    'sale_status','ended','auction_status','ended'),'events',jsonb_build_array(event),
    'auctions',jsonb_build_array((auction-'winning_bid'-'high_bid'-'auction_end_date'-'raw_data')||'{"outcome":"cancelled"}'::jsonb),
    'observations',jsonb_build_array(observation-'structured_data'));
  PERFORM set_config('test.episode',x::text,false);
  doc:=vehicle_profile_read(car);
  ASSERT doc->'price'='null' AND doc#>>'{header_form,items,0,value,result_kind}'='cancelled', doc::text;
  ASSERT doc#>>'{header_form,items,0,action,url}'=url AND doc#>>'{header_form,evidence,observation_id}'=ob::text;
  FOR path,change IN SELECT key,value FROM jsonb_each('{
    "events,0,current_price":31000,"events,0,event_status":"ended","auctions,0,high_bid":66000,
    "auctions,0,outcome":"reserve_not_met","observations,0,is_superseded":true,"vehicle,sale_price":33000,
    "events,0,metadata,episode_supersessions,0,source,lot":"other","events,0,metadata,episode_supersessions,0,source,ref":"other",
    "events,0,metadata,episode_supersessions,0,source,listing_observation_id":"malformed",
    "events,0,metadata,episode_supersessions,0,supersedes_event_id":"changed",
    "events,0,metadata,episode_supersessions,0,corrections,event_status,replacement":"ended",
    "events,0,metadata,clock_locked_by_supersession,superseded_row_id":"changed"
  }'::jsonb) LOOP
    PERFORM set_config('test.episode',jsonb_set(x,string_to_array(path,','),change)::text,false);
    ASSERT vehicle_profile_read(car)->'header_form'='null',path;
  END LOOP;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20261222210633_cab_profile_appearance_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
END $$;
