-- Disposable PostgreSQL 17 only. Both real readers and their earlier contracts.
\set ON_ERROR_STOP on
\ir test_classified_first_capture.sql
\ir ../migrations/20261223123844_classified_first_capture.sql

CREATE OR REPLACE VIEW public.classified_asks_live AS
SELECT * FROM jsonb_to_recordset(current_setting('test.offers',true)::jsonb)
AS r(vehicle_id uuid, event_id uuid, observation_id uuid, source_platform text, current_price numeric, card jsonb,
     witnessed_at timestamptz, live_until timestamptz, ends_at timestamptz, seen_at timestamptz, folded_at timestamptz);

CREATE TEMP TABLE saved_revisit AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings FROM pg_proc p
 WHERE oid IN ('vehicle_profile_read(uuid)'::regprocedure,'vehicle_price_facts(uuid[])'::regprocedure);
\ir ../migrations/20261223233211_classified_revisit_receipt.sql
\ir ../migrations/20261223233211_classified_revisit_receipt.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM saved_revisit r JOIN pg_proc p USING(oid)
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
  later text:='2026-02-02T10:54:02.455Z';
  success jsonb;
  alternate jsonb;
  blocked int:=0;
BEGIN
  board:=board||jsonb_build_object('witnessed_at','2026-02-01T11:00:00Z','folded_at','2026-02-01T11:08:00Z');
  success:=jsonb_set(doc,'{events,0,metadata}',meta||jsonb_build_object('source_observed_at',later,'last_checked_at',later));
  PERFORM set_config('test.offers',jsonb_build_array(board)::text,false);
  PERFORM set_config('test.classified',success::text,false);
  h:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,unit}'='' AND h#>>'{price,source,id}'=oid::text AND h#>>'{price,source,url}'=link;
  ASSERT (h#>>'{header_form,checked_at}')::timestamptz=captured::timestamptz;
  success:=jsonb_set(success,'{observations}',jsonb_build_array(report,usd));
  FOREACH patch IN ARRAY ARRAY[success,jsonb_set(success,'{events,0,metadata,last_check_status}','200')] LOOP
    PERFORM set_config('test.classified',patch::text,false);
    h:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT h#>>'{price,source,id}'=oid::text AND h#>>'{price,source,url}'=link AND h#>>'{price,unit}'='USD'
      AND h#>>'{header_form,status}'='seen' AND h#>>'{price,value}'='6500' AND h#>>'{header_form,reports,0,unit_observation_id}'=usd->>'id'
      AND (h#>>'{price,observed_at}')::timestamptz=captured::timestamptz
      AND (h#>>'{header_form,checked_at}')::timestamptz=captured::timestamptz
      AND jsonb_array_length(h#>'{header_form,reports}')=1,'cite only the price capture while the board trails';
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.price_kind='ask' AND f.ask_amount=6500 AND f.price_amount=6500
      AND f.ask_as_of=captured::timestamptz AND f.price_as_of=captured::timestamptz;
  END LOOP;
  -- Same receipt, but wrong revisit, opening page, post or timestamp.
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    jsonb_set(success,'{events,0,metadata,last_check_status}','403'),
    jsonb_set(success,'{events,0,metadata,last_check_status}','404'),
    jsonb_set(success,'{events,0,metadata,last_check_status}','null'),
    jsonb_set(success,'{events,0,metadata,last_checked_at}',to_jsonb(landed)),
    jsonb_set(success,'{events,0,metadata,last_checked_at}','null'),
    jsonb_set(success,'{events,0,metadata,removal}','{}'),
    jsonb_set(success,'{events,0,metadata,source_observed_at}','"unknown"'),
    jsonb_set(success,'{events,0,metadata,source_observed_at}','"2026-02-30T00:00:00Z"'),
    jsonb_set(success,'{events,0,created_at}',to_jsonb(captured)),
    jsonb_set(success,'{observations,0,source_snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(success,'{observations,0,extraction_metadata,raw,source_capture,observed_at}',to_jsonb(landed)),
    jsonb_set(success,'{observations,0,extraction_metadata,raw,source_capture,snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(success,'{observations,0,extraction_metadata,raw,asking_price}','6501'),
    jsonb_set(success,'{observations,0,extraction_metadata,raw,post_id}','"8012345679"'),
    jsonb_set(success,'{observations,0,ingested_at}',to_jsonb(later)),
    jsonb_set(success,'{observations,0,is_superseded}','true'),
    jsonb_set(success,'{observations,2}',report||jsonb_build_object('id',md5('extra')::uuid,'observed_at',later))
  )) LOOP
    PERFORM set_config('test.classified',patch::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.ask_as_of=posted::timestamptz;
    ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL,'unmatched source '||blocked;
    blocked:=blocked+1;
  END LOOP;
  PERFORM set_config('test.classified',success::text,false);
  FOR alternate IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    board-'seen_at',board-'folded_at',
    board||jsonb_build_object('folded_at',later),
    board||jsonb_build_object('folded_at',landed),
    board||jsonb_build_object('witnessed_at',captured),
    board||jsonb_build_object('seen_at',captured),
    board||jsonb_build_object('observation_id',md5('wrong')::uuid),
    board||jsonb_build_object('event_id',md5('wrong')::uuid),
    board||jsonb_build_object('current_price',6200),
    board||jsonb_build_object('source_platform','ebay'),
    board||jsonb_build_object('ends_at',later),
    board||jsonb_build_object('live_until','infinity'),
    board||jsonb_build_object('live_until',now()-interval '10 seconds'),
    board||jsonb_build_object('live_until',now()+interval '20 minutes')
  )) LOOP
    PERFORM set_config('test.offers',jsonb_build_array(alternate)::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.ask_as_of=posted::timestamptz;
    ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL,'unmatched board '||blocked;
    blocked:=blocked+1;
  END LOOP;
  ASSERT blocked=31;
  -- Only now can the later visit be shown, still separate from the quote.
  alternate:=board||jsonb_build_object('witnessed_at',later,'folded_at',now());
  PERFORM set_config('test.offers',jsonb_build_array(alternate)::text,false);
  h:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,unit}'='USD' AND h#>>'{price,source,url}'=link
    AND (h#>>'{header_form,checked_at}')::timestamptz=later::timestamptz
    AND (h#>>'{price,observed_at}')::timestamptz=captured::timestamptz;
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.ask_as_of=captured::timestamptz;
  RAISE NOTICE 'Classified revisit and original price, before and after the board advances. % rejected states',blocked;
END
$test$;
RESET ROLE;

\ir ../rollbacks/20261223233211_classified_revisit_receipt_down.sql
\ir ../rollbacks/20261223233211_classified_revisit_receipt_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM saved_revisit r JOIN pg_proc p USING(oid)
    WHERE to_jsonb(p)-'prosrc'=r.settings AND pg_get_functiondef(r.oid)=r.def);
END $$;
