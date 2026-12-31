-- Disposable PG17 contract. Reuse earlier native, eBay and sold-lot readers.
\set ON_ERROR_STOP on
-- Match the deployed price reader. The nested synthetic views alone cross
-- the compilation threshold, even for one vehicle. Keep every assertion
-- and run the whole classified fixture chain in this disposable session.
SET jit = off;
\ir test_bj_cited_price_source.sql
CREATE TEMP TABLE saved_house AS SELECT * FROM fixture_read;
ALTER VIEW vehicles RENAME TO house_cars;
ALTER VIEW vehicle_events RENAME TO house_events;
CREATE FUNCTION fixture() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('test.classified',true)::jsonb,'{}'::jsonb) $$;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT *,NULL::text listing_kind,NULL::uuid merged_into_vehicle_id FROM house_cars
 UNION ALL
 SELECT *,NULL::text,NULL::uuid FROM jsonb_populate_record(NULL::house_cars,fixture()->'vehicle') WHERE is_public;
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT *,NULL::uuid merged_from_vehicle_id,NULL::text sale_outcome,NULL::numeric high_bid,
          NULL::boolean price_basis_conflict,NULL::text price_verification FROM house_events
 UNION ALL
 SELECT *,NULL::uuid,NULL::text,NULL::numeric,NULL::boolean,NULL::text
 FROM jsonb_populate_recordset(NULL::house_events,fixture()->'events');
CREATE OR REPLACE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'observations')
 AS o(id uuid,vehicle_id uuid,kind text,content_text text,source_url text,extraction_method text,
      observed_at timestamptz,is_superseded boolean,structured_data jsonb,confidence_score numeric,
      ingested_at timestamptz,raw_source_ref text,extraction_metadata jsonb,source_id uuid,
      source_identifier text,subject_type text,subject_id uuid,superseded_by uuid,source_snapshot_id uuid,
      citation_excerpt text);
CREATE VIEW classified_ask_sources AS SELECT 'craigslist'::text source_platform,true admitted,
  md5('publisher')::uuid observation_source_id;
CREATE FUNCTION observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='listing' AND NOT $2?'private' $$;
GRANT SELECT ON vehicles,vehicle_events,vehicle_observations,classified_ask_sources TO anon;

-- Same unqualified price input as the masthead. A removed offer must have
-- no headline in vehicle_price_facts and still show its last quote here.
CREATE OR REPLACE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SET timezone='UTC' SET plan_cache_mode='force_generic_plan' AS $$
DECLARE
  relist_doc jsonb;
  relist_head jsonb;
  relist_change jsonb;
BEGIN
  -- cab_appearance_v1. Synthetic base including /* cab_agreement_v1 */.
  WITH header_form AS (SELECT fixture()->'other' AS doc WHERE fixture()?'other'),
       cab_cancelled AS (SELECT '{}'::jsonb AS doc WHERE false)
  SELECT jsonb_build_object('vehicle_id',p_vehicle_id,
    'sections',jsonb_build_array(jsonb_build_object('kind','masthead',
      'priceLabel',CASE WHEN p.price_kind='ask' THEN 'Asking · currency unrecorded' END,
      'price',CASE WHEN p.price_kind='ask' THEN jsonb_build_object('value',p.price_amount,
         'observed_at',p.price_as_of,'unit','','trust',0.5,'source',jsonb_build_object(
            'url',p.source_url,'method','ask','label','CRAIGSLIST','kind','listing')) END,
      'listing',fixture()->'listing',
      'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled)))))
  INTO relist_doc FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p;
  -- bat_relisted_close_v1.
  relist_head := relist_doc#>'{sections,0}';
  -- end_cab_paired_result_v1.
  RETURN relist_doc;
END;
$$;
GRANT EXECUTE ON FUNCTION public.vehicle_profile_read(uuid) TO anon;
\ir ../migrations/20261223050539_classified_profile_price.sql
CREATE TEMP TABLE prior_readers AS SELECT p.oid, to_jsonb(p)-'prosrc' settings
FROM pg_proc p WHERE oid IN ('vehicle_profile_read(uuid)'::regprocedure,'vehicle_price_facts(uuid[])'::regprocedure);
\ir ../migrations/20261223102932_classified_retained_asks.sql
\ir ../migrations/20261223102932_classified_retained_asks.sql
CREATE TEMP TABLE pre_currency AS SELECT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) def;
\ir ../migrations/20261223120238_classified_ask_currency.sql
\ir ../migrations/20261223120238_classified_ask_currency.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM prior_readers r JOIN pg_proc p ON p.oid=r.oid
          WHERE to_jsonb(p)-'prosrc'=r.settings);
  ASSERT NOT EXISTS (SELECT FROM saved_house b FULL JOIN fixture_read a USING(label)
                     WHERE b.fact IS DISTINCT FROM a.fact);
END $$;
SET ROLE anon;
DO $test$
DECLARE
  car uuid := md5('car')::uuid;
  ev uuid := md5('ad')::uuid;
  link text := 'https://www.craigslist.org/view/d/seller-post/Test1234';
  original uuid := md5('prior')::uuid;
  a text := '2026-02-01T10:00:00Z';
  b text := '2026-02-12T10:00:00.500+00:00';
  c text := '2026-02-15T10:00:00Z';
  v jsonb := jsonb_build_object('id',car,'is_public',true,'is_for_sale',true,'sale_status','available',
    'canonical_platform','craigslist','listing_url',replace(link,'www.',''),'asking_price',6500,
    'listing_updated_at','2026-01-30T10:00:00Z');
  ad jsonb := jsonb_build_object('id',ev,'vehicle_id',car,'source_url',link,'source_platform','craigslist',
    'source_listing_id','8012345678','event_type','listing','event_status','active','current_price',6500);
  meta jsonb := jsonb_build_object('source','ingest','snapshot_id',md5('initial')::uuid,
    'observation_id',original,'source_observed_at',a);
  live jsonb := jsonb_build_object('event_id',ev,'vehicle_id',car,'current_price',6500,
    'source_platform','craigslist','observation_id',original,'witnessed_at',a,'live_until',now()+interval '1 day');
  prior jsonb := jsonb_build_object('id',original,'vehicle_id',car,'source_id',md5('publisher')::uuid,
    'kind','listing','subject_type','vehicle','source_url',link,'source_identifier','8012345678',
    'observed_at',a,'ingested_at',a,'extraction_method','html_parse','is_superseded',false,
    'structured_data',jsonb_build_object('listing_asking_price',6500));
  cap jsonb := jsonb_build_object('observed_at',b,'snapshot_id',md5('snapshot')::uuid,'html_sha256',repeat('3',64));
  receipt jsonb := jsonb_build_object('raw',jsonb_build_object('post_id','8012345678','asking_price',5500,
      'source_capture',cap,'basis','retained_craigslist_ask_v1'));
  later jsonb := prior||jsonb_build_object('id',md5('later')::uuid,'observed_at',b,
    'ingested_at',now(),'structured_data',jsonb_build_object('listing_asking_price',5500),
    'extraction_metadata',receipt,'source_snapshot_id',cap->'snapshot_id','citation_excerpt','$5,500');
  gone jsonb := ad||jsonb_build_object('event_status','ended','ended_at',c,'metadata',
    meta||jsonb_build_object('source_observed_at',c,'last_checked_at',c,'removal',jsonb_build_object(
      'http_status',410,'basis','revisit','snapshot_id',md5('gone')::uuid,'observed_at',c)));
  doc jsonb := jsonb_build_object('vehicle',v,'events',jsonb_build_array(ad||jsonb_build_object('metadata',meta)),
    'observations',jsonb_build_array(prior));
  h jsonb;
  f record;
  patch jsonb;
  native jsonb := prior||jsonb_build_object('extraction_metadata',jsonb_build_object('raw',
    jsonb_build_object('post_id','8012345678','asking_price',6500,'source_capture',
      jsonb_build_object('observed_at',a,'snapshot_id',md5('initial')::uuid))));
  usd jsonb := prior||jsonb_build_object('id',md5('unit')::uuid,'extraction_method','craigslist_offer_currency_v1',
    'source_snapshot_id',md5('initial')::uuid,'citation_excerpt','"priceCurrency":"USD"',
    'structured_data','{"price_currency":"USD","source_claims_only":true}'::jsonb,
    'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678',
      'field','Product.offers.priceCurrency','price_observation_id',original,'price',6500,
      'source_capture',jsonb_build_object('observed_at','2026-02-01T10:00:00.000000Z',
        'snapshot_id',md5('initial')::uuid,'html_sha256',repeat('1',64)))));
  late_usd jsonb := usd||jsonb_build_object('id',md5('unit2')::uuid,'observed_at',b,'ingested_at',now(),
    'source_snapshot_id',cap->'snapshot_id','extraction_metadata',jsonb_build_object('raw',
       jsonb_build_object('post_id','8012345678','price',5500,'price_observation_id',later->'id',
         'field','Product.offers.priceCurrency','source_capture',cap||'{"observed_at":"2026-02-12T10:00:00.500000Z"}'::jsonb)));
BEGIN
  PERFORM set_config('test.offers',jsonb_build_array(live)::text,false);
  PERFORM set_config('test.classified',doc::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.price_kind='ask' AND f.outcome='for_sale' AND f.price_amount=6500
    AND f.ask_as_of=a::timestamptz AND f.price_as_of=f.ask_as_of AND f.source_url=replace(link,'www.',''), 'active clock';
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{header_form,status}'='seen' AND h#>>'{price,source,id}'=original::text
    AND h#>>'{price,source,url}'=link, 'active receipt';
  ASSERT h#>>'{price,unit}'='' AND h->>'priceLabel'='Asking · currency unrecorded';
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(native,usd))::text,false);
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,unit}'='USD' AND h->>'priceLabel'='Asking' AND h#>>'{price,value}'='6500'
    AND h#>>'{price,source,id}'=original::text AND h#>>'{header_form,reports,0,unit_observation_id}'=usd->>'id'
    AND jsonb_array_length(h#>'{header_form,reports}')=1, 'a unit is not another quote';
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    usd||'{"is_superseded":true}'::jsonb, usd||'{"source_identifier":"0000000"}'::jsonb,
    usd||'{"source_url":"https://example.org/other"}'::jsonb,usd||'{"citation_excerpt":"$6,500"}'::jsonb,
    usd||jsonb_build_object('source_id',md5('another')::uuid),usd||jsonb_build_object('vehicle_id',md5('other')::uuid),
    usd||jsonb_build_object('source_snapshot_id',cap->'snapshot_id'),usd||jsonb_build_object('observed_at',b),
    usd||'{"subject_type":"user"}'::jsonb,usd||'{"extraction_method":"other"}'::jsonb,
    jsonb_set(usd,'{structured_data,price_currency}','"CAD"'),jsonb_set(usd,'{structured_data,private}','true'),
    jsonb_set(usd,'{extraction_metadata,raw,price}','5500'),
    jsonb_set(usd,'{extraction_metadata,raw,source_capture,observed_at}','"bad"'),
    jsonb_set(usd,'{extraction_metadata,raw,source_capture,html_sha256}','"short"'),
    jsonb_set(usd,'{extraction_metadata,raw,price_observation_id}',later->'id'))) LOOP
    PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(native,patch))::text,false);
    h := vehicle_profile_read(car)#>'{sections,0}';
    ASSERT h#>>'{price,unit}'='' AND h#>>'{price,value}'='6500' AND h#>'{header_form,reports,0,unit}' IS NULL,
      'ambiguous, unrelated or withdrawn unit';
  END LOOP;
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',
    jsonb_build_array(native,usd,usd||jsonb_build_object('id',md5('duplicate')::uuid)))::text,false);
  ASSERT vehicle_profile_read(car)#>>'{sections,0,price,unit}'='';
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(prior,later))::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.price_kind='ask' AND f.price_amount=6500 AND f.ask_as_of='2026-01-30T10:00:00Z'::timestamptz,
    'an unadmitted observation cannot set an active price';
  ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL;
  PERFORM set_config('test.offers','[]',false);
  doc := jsonb_set(doc,'{events}',jsonb_build_array(gone));
  PERFORM set_config('test.classified',doc::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.outcome='ended' AND f.ask_amount=6500 AND f.ask_as_of=a::timestamptz
    AND f.price_kind IS NULL AND f.sold_amount IS NULL, 'historic detail only';
  doc := jsonb_set(doc,'{observations}',jsonb_build_array(prior,later));
  PERFORM set_config('test.classified',doc::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car,car]);
  ASSERT f.outcome='ended' AND f.ask_amount=5500 AND f.ask_as_of=b::timestamptz
    AND NOT f.price_live AND f.price_kind IS NULL AND f.price_amount IS NULL
    AND f.sold_amount IS NULL AND f.bid_amount IS NULL AND f.platform='craigslist', 'last saved price';
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{header_form,status}'='removed' AND h#>>'{header_form,http_status}'='410'
    AND (h#>>'{header_form,checked_at}')::timestamptz=c::timestamptz
    AND h#>>'{header_form,reports,0,amount}'='5500' AND h#>>'{header_form,reports,1,amount}'='6500'
    AND h#>>'{price,source,id}'=later->>'id' AND h#>>'{price,source,url}'=link
    AND h#>>'{price,qualification,role}'='Last observed ask' AND h#>>'{price,value}'='5500'
    AND h->>'priceLabel'='Last ask · currency unrecorded', 'same removal, new citation';
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(native,later,late_usd))::text,false);
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h->>'priceLabel'='Last ask' AND h#>>'{price,unit}'='USD' AND h#>>'{price,value}'='5500'
    AND h#>>'{header_form,status}'='removed' AND h#>>'{header_form,reports,0,unit}'='USD'
    AND h#>'{header_form,reports,1,unit}' IS NULL, 'never borrow a unit across dates';
  ASSERT (SELECT NOT price_live AND price_kind IS NULL AND ask_amount=5500 FROM vehicle_price_facts(ARRAY[car]));
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(native,later,usd))::text,false);
  h := vehicle_profile_read(car)#>'{sections,0}';
  ASSERT h#>>'{price,unit}'='' AND h#>>'{header_form,reports,1,unit}'='USD'
    AND h#>'{header_form,reports,0,unit}' IS NULL;
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',jsonb_build_array(native,later,
    jsonb_set(late_usd,'{extraction_metadata,raw,source_capture,html_sha256}',to_jsonb(repeat('5',64)))))::text,false);
  ASSERT vehicle_profile_read(car)#>>'{sections,0,price,unit}'='', 'different capture hash';
  PERFORM set_config('test.classified',jsonb_set(doc,'{vehicle,nuke_estimate}','17000')::text,false);
  SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
  ASSERT f.price_kind='estimate' AND f.price_amount=17000 AND f.outcome='ended' AND f.ask_amount=5500;
  ASSERT vehicle_profile_read(car)#>>'{sections,0,price,value}'='5500';
  -- A newer ambiguous report can prevent a last-ask label. It cannot
  -- revive the ad, displace the current price or invent a transaction.
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    '{"citation_excerpt":"$6,500"}'::jsonb,'{"source_snapshot_id":null}'::jsonb,
    jsonb_build_object('observed_at',c),jsonb_build_object('observed_at','2026-02-16T00:00:00Z'),
    '{"extraction_metadata":{}}'::jsonb,
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,basis}','"other"')),
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,asking_price}','6500')),
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,post_id}','"8012345679"')),
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,source_capture,observed_at}','"2026-02-31T12:00:00Z"')),
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,source_capture,snapshot_id}',to_jsonb(original))),
    jsonb_build_object('extraction_metadata',jsonb_set(receipt,'{raw,source_capture,html_sha256}','"truncated"'))
  )) LOOP
    PERFORM set_config('test.classified',jsonb_set(doc,'{observations,1}',later||patch)::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.outcome='ended' AND f.price_kind IS NULL AND f.ask_amount IS NULL AND f.sold_amount IS NULL,patch::text;
    ASSERT vehicle_profile_read(car)#>>'{sections,0,price}' IS NULL,patch::text;
  END LOOP;
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations}',
    jsonb_build_array(prior,later,later||jsonb_build_object('id',md5('tied')::uuid)))::text,false);
  ASSERT (SELECT outcome='ended' AND price_kind IS NULL AND ask_amount IS NULL FROM vehicle_price_facts(ARRAY[car]));
  FOR patch IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    '{"is_superseded":true}'::jsonb, '{"source_identifier":"8111111111"}'::jsonb,
    '{"source_url":"https://www.craigslist.org/view/d/other/Url123"}'::jsonb,
    jsonb_build_object('vehicle_id',md5('other')::uuid),jsonb_build_object('source_id',md5('other')::uuid),
    jsonb_build_object('subject_id',md5('other')::uuid),jsonb_build_object('superseded_by',md5('other')::uuid),
    '{"structured_data":{"listing_asking_price":5500,"private":true}}'::jsonb
  )) LOOP
    PERFORM set_config('test.classified',jsonb_set(doc,'{observations,1}',later||patch)::text,false);
    SELECT * INTO STRICT f FROM vehicle_price_facts(ARRAY[car]);
    ASSERT f.outcome='ended' AND f.price_kind IS NULL AND f.ask_amount=6500 AND f.ask_as_of=a::timestamptz,patch::text;
    ASSERT vehicle_profile_read(car)#>>'{sections,0,price,value}'='6500',patch::text;
  END LOOP;
  PERFORM set_config('test.classified',jsonb_set(doc,'{other}','{"kind":"existing"}')::text,false);
  ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form,kind}'='existing';
  PERFORM set_config('test.classified',jsonb_set(doc,'{events,0,metadata,removal,http_status}','403')::text,false);
  ASSERT (SELECT outcome='for_sale' AND price_amount=6500 FROM vehicle_price_facts(ARRAY[car]));
  ASSERT vehicle_profile_read(car)#>>'{sections,0,header_form}' IS NULL;
  PERFORM set_config('test.classified',jsonb_set(doc,'{vehicle,is_public}','false')::text,false);
  ASSERT NOT EXISTS (SELECT FROM vehicle_price_facts(ARRAY[car]));
END $test$;
RESET ROLE;
\ir ../rollbacks/20261223120238_classified_ask_currency_down.sql
\ir ../rollbacks/20261223120238_classified_ask_currency_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=(SELECT def FROM pre_currency);
END $$;
SELECT 'same post, page quote, removal, supersession, live read and unrelated sale controls passed' AS result;
