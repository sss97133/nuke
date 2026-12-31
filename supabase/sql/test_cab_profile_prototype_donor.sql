-- PG17, disposable database only. Exercise the exact prototype projection
-- and retraction with synthetic views. Only the test role can see the fixture.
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
   vin text,year int,make text,model text,vin_source text,vin_source_image_id uuid,discovery_source text,listing_title text);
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
CREATE FUNCTION vehicle_listing_state(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '"unchanged"'::jsonb $$;
CREATE FUNCTION vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET timezone='UTC' AS $$
 SELECT jsonb_build_array(jsonb_build_object('kind','masthead','listing', public.vehicle_listing_state(v.id)))
 FROM public.vehicles v WHERE v.id=p_vehicle_id AND v.is_public $$;
REVOKE ALL ON FUNCTION vehicle_profile_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION vehicle_profile_read(uuid) TO anon;
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON vehicles,auction_events_canonical,vehicle_events,vehicle_observations TO anon;
SELECT set_config('test.definition',pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261222213804_cab_profile_prototype_donor.sql
\ir ../migrations/20261222213804_cab_profile_prototype_donor.sql
SET ROLE anon;
DO $test$
DECLARE
  car uuid:=gen_random_uuid(); ev uuid:=gen_random_uuid(); ob uuid:=gen_random_uuid(); snap uuid:=gen_random_uuid();
  lot text:='3xYp1AxQ'; url text:='https://carsandbids.com/auctions/3xYp1AxQ/example-prototype';
  cap text:='2025-11-05T00:00:00.101+00:00'; ended text:='2025-10-11T00:00:00Z'; digest text:=repeat('1b',32);
  identity_fields jsonb:='{"make":"Example","model":"Roadster","listing_title":"Example Roadster Concept"}';
  claim jsonb:='{"make":"Example","model":"Roadster","title":"Example Roadster Concept","donor_year":1991,
    "donor_statement":"using a 1991 Example Roadster donor vehicle","listing_vin":"ABCD1234567890123"}';
  x jsonb; doc jsonb; path text; change jsonb; alt jsonb;
BEGIN
  x:=jsonb_build_object(
    'vehicle',identity_fields||jsonb_build_object('id',car,'is_public',true,'status','active','listing_kind','vehicle',
      'listing_url',url,'discovery_url',lower(url),'discovery_source','cars-and-bids'),
    'observations',jsonb_build_array(jsonb_build_object('id',ob,'vehicle_id',car,'kind','listing','source_url',url,
      'source_identifier',lot,'extraction_method','dom_parse','is_superseded',false,'observed_at',cap,
      'structured_data',identity_fields||jsonb_build_object('listing_url',url,'title_status','Bill of Sale','sale_status','sold'),
      'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('source_captured_at',cap,'html_sha256',digest,
        'import_metadata',jsonb_build_object('manufacturer_prototype',claim,'from_cache',true,'platform','carsandbids'))))),
    'events',jsonb_build_array(jsonb_build_object('id',ev,'vehicle_id',car,'source_url',url,'source_listing_id',lot,
      'source_platform','cars_and_bids','event_type','auction','event_status','sold','ended_at',ended,'sold_at',ended,
      'extraction_method','dom_parse','extraction_source','carsandbids_snapshot','extractor_version','extract-cars-and-bids-core:3',
      'extracted_at','2025-11-06T00:01:00Z','metadata',jsonb_build_object('auction_observation_id',ob,
        'seed_snapshot_id',snap,'title',claim->>'title','html_sha256',digest))),
    'auctions',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'vehicle_id',car,'source_url',url,'source_listing_id',lot,
      'source','cars_and_bids','outcome','sold','auction_end_date',ended,'raw_data',jsonb_build_object(
        'seed_snapshot_id',snap,'seed_event_id',ev,'snapshot_fetched_at',cap))));
  PERFORM set_config('test.episode',x::text,false);
  doc:=vehicle_profile_read(car)->0;
  ASSERT doc->>'listing'='unchanged' AND doc#>>'{prototype_donor,source,url}'=url,doc::text;
  ASSERT doc#>>'{prototype_donor,source,observation_id}'=ob::text AND doc#>'{prototype_donor,donor_year}'='1991',doc::text;
  ASSERT strpos(doc::text,'ABCD1234567890123')=0 AND NOT doc?'year' AND NOT doc?'vin';
  FOR path,change IN SELECT key,value FROM jsonb_each('{
    "vehicle,year":1991,"vehicle,vin":"UNKNOWN","vehicle,listing_title":"other","vehicle,listing_url":"other",
    "vehicle,deleted_at":"2025-12-01","vehicle,vin_source":"other","vehicle,discovery_source":"other",
    "events,0,metadata,withdrawn_at":"2025-11-07","events,0,metadata,auction_observation_id":"invalid",
    "events,0,metadata,html_sha256":"0","events,0,source_listing_id":"other","events,0,event_status":"ended",
    "auctions,0,raw_data,seed_snapshot_id":"other","auctions,0,raw_data,seed_event_id":"other",
    "auctions,0,outcome":"reserve_not_met","observations,0,is_superseded":true,"observations,0,source_url":"other",
    "observations,0,observed_at":"2025-11-05T00:00:00.101001Z","observations,0,structured_data,year":1991,
    "observations,0,extraction_metadata,raw,import_metadata,from_cache":false,
    "observations,0,extraction_metadata,raw,import_metadata,manufacturer_prototype,donor_year":"1991",
    "observations,0,extraction_metadata,raw,import_metadata,manufacturer_prototype,donor_statement":"no record"
  }'::jsonb) LOOP
    PERFORM set_config('test.episode',jsonb_set(x,string_to_array(path,','),change)::text,false);
    ASSERT vehicle_profile_read(car)->0='{"kind":"masthead","listing":"unchanged"}'::jsonb,path;
  END LOOP;
  FOREACH path IN ARRAY ARRAY['observations','events','auctions'] LOOP
    alt:=(x->path->0)||jsonb_build_object('id',gen_random_uuid());
    PERFORM set_config('test.episode',jsonb_set(x,ARRAY[path],(x->path)||alt)::text,false);
    ASSERT NOT (vehicle_profile_read(car)->0)?'prototype_donor',path;
  END LOOP;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20261222213804_cab_profile_prototype_donor_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.definition');
END $$;
