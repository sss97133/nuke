-- Fresh disposable PG17 only. Exercise the public readers on an initial ad.
\set ON_ERROR_STOP on
\ir test_classified_retained_asks.sql
\ir ../migrations/20261223120238_classified_ask_currency.sql

-- The older eBay fixture provided the board before seen_at was needed here.
CREATE OR REPLACE VIEW public.classified_asks_live AS
SELECT * FROM jsonb_to_recordset(current_setting('test.offers',true)::jsonb)
AS r(vehicle_id uuid, event_id uuid, observation_id uuid, source_platform text, current_price numeric, card jsonb,
     witnessed_at timestamptz, live_until timestamptz, ends_at timestamptz, seen_at timestamptz);

CREATE TEMP TABLE saved_first AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings FROM pg_proc p
 WHERE oid IN ('vehicle_profile_read(uuid)'::regprocedure,'vehicle_price_facts(uuid[])'::regprocedure);
\ir ../migrations/20261223123844_classified_first_capture.sql
\ir ../migrations/20261223123844_classified_first_capture.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM saved_first r JOIN pg_proc p USING(oid)
    WHERE to_jsonb(p)-'prosrc'=r.settings AND pg_get_functiondef(r.oid)<>r.def);
END $$;

SET ROLE anon;
DO $test$
DECLARE
  car uuid := md5('car')::uuid;
  ev uuid := md5('ad')::uuid;
  oid uuid := md5('prior')::uuid;
  page uuid := md5('initial')::uuid;
  link text := 'https://www.craigslist.org/view/d/seller-post/Test1234';
  posted text := '2026-01-30T10:00:00Z';
  captured text := '2026-02-01T10:00:00.153Z';
  landed text := '2026-02-01T10:00:02.455017Z';
  v jsonb := jsonb_build_object('id',car,'is_public',true,'is_for_sale',true,'sale_status','available',
    'canonical_platform','craigslist','listing_url',replace(link,'www.',''),'asking_price',6500,'listing_updated_at',posted);
  meta jsonb := jsonb_build_object('source','ingest','snapshot_id',page,'observation_id',oid,'source_observed_at',captured);
  ad jsonb := jsonb_build_object('id',ev,'vehicle_id',car,'source_url',link,'source_platform','craigslist',
    'source_listing_id','8012345678','event_type','listing','event_status','active','current_price',6500,
    'created_at',landed,'metadata',meta);
  board jsonb := jsonb_build_object('event_id',ev,'vehicle_id',car,'current_price',6500,
    'source_platform','craigslist','observation_id',oid,'witnessed_at',landed,'seen_at',landed,'live_until',now()+interval '1 day');
  report jsonb := jsonb_build_object('id',oid,'vehicle_id',car,'source_id',md5('publisher')::uuid,
    'kind','listing','subject_type','vehicle','source_url',link,'source_identifier','8012345678',
    'observed_at',captured,'ingested_at','2026-02-01T10:00:01.779Z','extraction_method','html_parse','is_superseded',false,
    'structured_data',jsonb_build_object('listing_asking_price',6500),
    'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678','asking_price',6500,
      'source_capture',jsonb_build_object('observed_at',captured,'snapshot_id',page))));
  doc jsonb := jsonb_build_object('vehicle',v,'events',jsonb_build_array(ad),'observations',jsonb_build_array(report));
  usd jsonb := report||jsonb_build_object('id',md5('unit')::uuid,'extraction_method','craigslist_offer_currency_v1',
    'source_snapshot_id',page,'citation_excerpt','"priceCurrency":"USD"','ingested_at',now(),
    'structured_data','{"price_currency":"USD","source_claims_only":true}'::jsonb,
    'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678',
      'field','Product.offers.priceCurrency','price_observation_id',oid,'price',6500,
      'source_capture',jsonb_build_object('observed_at','2026-02-01T10:00:00.153000Z','snapshot_id',page,'html_sha256',repeat('1',64)))));
  h jsonb;
  f record;
  patch jsonb;
BEGIN
  PERFORM set_config('test.offers',jsonb_build_array(board)::text,false);
  PERFORM set_config('test.classified',doc::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.price_kind='ask' AND f.ask_amount=6500 AND f.price_amount=6500
    AND f.ask_as_of=captured::timestamptz AND f.price_as_of=captured::timestamptz, 'cite the opening price';
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,source,id}'=oid::text AND h#>>'{price,source,url}'=link AND h#>>'{price,unit}'=''
    AND h#>>'{header_form,status}'='seen' AND h#>>'{price,value}'='6500' AND h#>>'{price,observed_at}' IS NOT NULL
    AND (h#>>'{price,observed_at}')::timestamptz=captured::timestamptz
    AND (h#>>'{header_form,checked_at}')::timestamptz=captured::timestamptz
    AND jsonb_array_length(h#>'{header_form,reports}')=1, 'capture precedes the board by 2.302017 seconds';

  -- A separate same-page currency citation is independent of the two board clocks.
  patch := jsonb_set(doc,'{observations}',jsonb_build_array(report||jsonb_build_object('source_snapshot_id',page),usd));
  PERFORM set_config('test.classified',patch::text,false);
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,unit}'='USD' AND h#>>'{price,source,id}'=oid::text AND h#>>'{price,value}'='6500'
    AND h#>>'{header_form,reports,0,unit_observation_id}'=usd->>'id'
    AND jsonb_array_length(h#>'{header_form,reports}')=1, 'keep the unit with the opening receipt';
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.price_amount=6500 AND f.ask_as_of=captured::timestamptz;
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    jsonb_set(doc,'{events,0,metadata,last_checked_at}',to_jsonb(captured)),
    jsonb_set(doc,'{events,0,metadata,last_check_status}','403'),
    jsonb_set(doc,'{events,0,metadata,last_checked_at}','null'),
    jsonb_set(doc,'{events,0,metadata,source_observed_at}','"2026-02-01T10:00:00.154Z"'),
    jsonb_set(doc,'{events,0,created_at}','"2026-02-01T10:00:02.455018Z"'),
    jsonb_set(doc,'{observations,0,source_snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,source_capture,snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,source_capture,observed_at}',to_jsonb(landed)),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,post_id}','"8012345677"'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,asking_price}','6400'),
    jsonb_set(doc,'{observations,0,ingested_at}',to_jsonb(posted)),
    jsonb_set(doc,'{observations,0,ingested_at}','"2026-02-01T10:00:02.455018Z"'),
    jsonb_set(doc,'{observations,0,is_superseded}','true'),
    jsonb_set(doc,'{observations,0,structured_data,private}','true'),
    jsonb_set(doc,'{observations}',jsonb_build_array(report,report||jsonb_build_object('id',md5('other')::uuid))),
    jsonb_set(doc,'{observations}',jsonb_build_array(report,report||jsonb_build_object('id',md5('newer')::uuid,'observed_at',landed)))
  )) LOOP
    PERFORM set_config('test.classified',patch::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.price_amount=6500 AND f.ask_as_of=posted::timestamptz, 'unmatched capture cannot supply the source instant';
    ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL, 'unmatched capture cannot supply the report';
  END LOOP;
  PERFORM set_config('test.classified',doc::text,false);
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    board||jsonb_build_object('seen_at',captured), board-'seen_at',
    board||jsonb_build_object('witnessed_at','2026-02-01T10:00:02.455016Z'),
    board||jsonb_build_object('observation_id',md5('different')::uuid),
    board||jsonb_build_object('event_id',md5('other ad')::uuid),
    board||jsonb_build_object('live_until','infinity'),
    board||jsonb_build_object('live_until',now()+interval '2.302017 seconds'),
    board||jsonb_build_object('live_until',now()+interval '2 seconds')
  )) LOOP
    PERFORM set_config('test.offers',jsonb_build_array(patch)::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.price_amount=6500 AND f.ask_as_of=posted::timestamptz, 'no extension of freshness';
    ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL, 'different or expired board';
  END LOOP;
  -- The exact witness branch still attaches a price even without a first landing.
  PERFORM set_config('test.offers',jsonb_build_array((board-'seen_at')||jsonb_build_object('witnessed_at',captured))::text,false);
  ASSERT vehicle_profile_read(car)#>>'{sections,0,price,source,id}'=oid::text, 'same instant';
END
$test$;
RESET ROLE;

\ir ../rollbacks/20261223123844_classified_first_capture_down.sql
\ir ../rollbacks/20261223123844_classified_first_capture_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM saved_first r JOIN pg_proc p USING(oid)
    WHERE to_jsonb(p)-'prosrc'=r.settings AND pg_get_functiondef(r.oid)=r.def);
END $$;
SELECT 'first public receipt, original amount, distinct clocks, withdrawal, ambiguity and lifetime controls passed' AS result;
