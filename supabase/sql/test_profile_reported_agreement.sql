-- Only disposable PG17. As in test_vehicle_auction_header_form.sql, exercise
-- the whole injected expression against JSON views under the anonymous role.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION fixture() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT current_setting('test.agreement')::jsonb $$;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_record(fixture()->'vehicle') v(id uuid,is_public boolean,listing_kind text,
   deleted_at timestamptz,merged_into_vehicle_id uuid,sale_status text);
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'auctions') a(vehicle_id uuid,source text,source_listing_id text,
   source_url text,lot_number text,outcome text,high_bid numeric,winning_bid numeric,auction_end_date timestamptz,
   currency_code text,price_basis_conflict boolean,raw_data jsonb);
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'events') e(vehicle_id uuid,source_platform text,source_listing_id text,
   source_url text,lot_number text,event_type text,event_status text,duplicate_of_event_id uuid,sale_truth_role text,
   identity_check text,source_suspect text[],price_basis_conflict boolean,price_verification text,currency_code text,
   ended_at timestamptz,current_price numeric,high_bid numeric,final_price numeric,sold_at timestamptz,sale_outcome text,
   extraction_source text,extraction_method text,extracted_at timestamptz,metadata jsonb);
-- Existing price_facts output and masthead anchor. Other profile sections,
-- transitions and price rules remain covered by test_vehicle_profile_read.sql.
CREATE FUNCTION vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=public,pg_temp SET timezone='UTC' AS $$
WITH price AS (
 SELECT * FROM jsonb_to_record(fixture()->'price') p(price_kind text,price_live boolean,price_amount numeric,
   price_as_of timestamptz,platform text,source_url text)
), price_claim AS (
 SELECT jsonb_build_object('value',price_amount,'unit','USD','source',jsonb_build_object('url',source_url),
   'observed_at',price_as_of,'trust',0.7) AS claim, fixture()->>'priceLabel' AS label FROM price
)
SELECT jsonb_build_object('sections',jsonb_build_array(jsonb_build_object(
 'kind','masthead','price', (SELECT claim FROM price_claim),
 'priceLabel',(SELECT label FROM price_claim)))) $$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,auction_events_canonical,vehicle_events TO anon;
SELECT set_config('test.definition',pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;

\ir ../migrations/20261213202700_profile_reported_agreement.sql
\ir ../migrations/20261213202700_profile_reported_agreement.sql
SET ROLE anon;
DO $test$
DECLARE
  subject uuid := '10000000-0000-0000-0000-000000000001';
  other uuid := '20000000-0000-0000-0000-000000000002';
  url text := 'https://carsandbids.com/auctions/AbCd0123/1966-fixture';
  report jsonb := '{"kind":"post_auction_sale","price":26000,"occurred_at":null}';
  link jsonb := jsonb_build_object('vehicle_id',subject,'source_listing_id','AbCd0123','source_url',url);
  closed text := '2025-02-03T19:58:00Z';
  a jsonb := link || jsonb_build_object('source','cars_and_bids','lot_number','AbCd0123','outcome','reserve_not_met',
    'high_bid',24000,'auction_end_date',closed,'raw_data',jsonb_build_object('post_auction_sale',report));
  e jsonb := link || jsonb_build_object('source_platform','cars_and_bids','event_type','auction','event_status','reserve_not_met',
    'ended_at',closed,'current_price',24000,'extraction_method','dom_parse','extraction_source','carsandbids_snapshot',
    'extracted_at','2025-02-06T15:00:00Z','metadata',jsonb_build_object('post_auction_sale',report,'seller_name','withheld'));
  base jsonb := jsonb_build_object('vehicle',jsonb_build_object('id',subject,'is_public',true,'sale_status','not_sold'),
    'priceLabel','High bid','price',jsonb_build_object('price_kind','bid','price_live',false,'price_amount',24000,
    'price_as_of','2025-02-03T00:00:00Z','platform','cars-and-bids','source_url',url),
    'auctions',jsonb_build_array(a),'events',jsonb_build_array(e));
  doc jsonb; bid jsonb; agreement jsonb; mutated jsonb; path text; val jsonb;
BEGIN
  ASSERT (SELECT NOT prosecdef AND provolatile='s' FROM pg_proc WHERE oid='vehicle_profile_read(uuid)'::regprocedure);
  ASSERT NOT has_function_privilege('public','vehicle_profile_read(uuid)','execute');
  PERFORM set_config('test.agreement',base::text,false);
  doc:=vehicle_profile_read(subject);
  bid:=doc#>'{sections,0,price}';
  agreement:=bid->'reported_agreement';
  ASSERT bid->>'value'='24000' AND (bid->>'observed_at')::timestamptz='2025-02-03T00:00Z'::timestamptz;
  ASSERT agreement @> '{"value":26000,"unit":"USD","trust":0.7,"occurred_at":null,
    "source":{"kind":"listing","method":"post_auction_sale","lotNumber":"AbCd0123","label":"Cars & Bids"},
    "qualification":{"role":"reported_agreement"}}'::jsonb;
  ASSERT agreement#>>'{source,url}'=url AND (agreement->>'observed_at')::timestamptz='2025-02-06T15:00Z'::timestamptz;
  ASSERT doc::text NOT LIKE '%withheld%' AND jsonb_array_length(doc->'sections')=1;
  ASSERT vehicle_profile_read(other)#>'{sections,0,price,reported_agreement}' IS NULL;
  -- Same-lot ambiguity counts even if only one of those rows looks eligible.
  -- Unrelated repeats never veto this lot or lend it a different price.
  mutated:=base || jsonb_build_object('events',jsonb_build_array(e, e||'{"source_listing_id":"different","source_url":"https://example.test/other"}'::jsonb));
  PERFORM set_config('test.agreement',mutated::text,false);
  ASSERT vehicle_profile_read(subject)=doc;
  FOR path,val IN SELECT * FROM jsonb_each(jsonb_build_object(
    'price,price_kind','sold','price,price_live',true,'price,platform','another','priceLabel','Current bid',
    'price,source_url',replace(url,'.com/','.com.example.test/'),'price,price_as_of','2025-02-04T00:00Z',
    'price,price_amount',24100,'vehicle,is_public',false,'vehicle,listing_kind','non_vehicle_item',
    'vehicle,merged_into_vehicle_id',other,'vehicle,deleted_at',closed,'vehicle,sale_status','sold',
    'auctions',jsonb_build_array(a,a||'{"outcome":"sold"}'::jsonb),'events',jsonb_build_array(e,e),
    'auctions,0,source_listing_id','abcd0123','auctions,0,vehicle_id',other,'auctions,0,currency_code','EUR',
    'auctions,0,source','another','auctions,0,source_url',url||'-alias','auctions,0,outcome','sold',
    'auctions,0,winning_bid',24000,'auctions,0,price_basis_conflict',true,'auctions,0,high_bid',25000,
    'auctions,0,raw_data,post_auction_sale,price',26001,'events,0,ended_at','2025-02-03T19:59Z',
    'events,0,duplicate_of_event_id',other,'events,0,metadata,withdrawn_at',closed,'events,0,source_suspect',jsonb_build_array('bad'),
    'events,0,sale_truth_role','ask','events,0,identity_check','mismatch','events,0,final_price',26000,
    'events,0,price_verification','contradicted','events,0,sold_at',closed,'events,0,event_status','sold',
    'events,0,vehicle_id',other,'events,0,extracted_at','2025-02-01T10:00Z','events,0,extraction_source','manual',
    'events,0,current_price',16000,'events,0,metadata,post_auction_sale',NULL
  )) LOOP
    PERFORM set_config('test.agreement',jsonb_set(base,string_to_array(path,','),val)::text,false);
    ASSERT vehicle_profile_read(subject)#>'{sections,0,price,reported_agreement}' IS NULL, path;
  END LOOP;
  FOR val IN SELECT * FROM jsonb_array_elements(jsonb_build_array(
    report||'{"kind":"sale"}'::jsonb,report||'{"price":"26000"}'::jsonb,report||'{"price":0}'::jsonb,
    report||'{"price":null}'::jsonb,report||'{"occurred_at":"2025-02-05"}'::jsonb,report-'occurred_at'
  )) LOOP
    mutated:=jsonb_set(jsonb_set(base,'{auctions,0,raw_data,post_auction_sale}',val),'{events,0,metadata,post_auction_sale}',val);
    PERFORM set_config('test.agreement',mutated::text,false);
    ASSERT vehicle_profile_read(subject)#>'{sections,0,price}'=bid-'reported_agreement', val::text;
  END LOOP;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20261213202700_profile_reported_agreement_down.sql
DO $$ BEGIN
 ASSERT pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
END $$;
