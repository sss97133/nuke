-- Disposable PG17. Use the actual price reader, prior native, sold and classified
-- contracts, and the same anonymous profile projection. Synthetic receipts only.
\set ON_ERROR_STOP on
\ir test_classified_revisit_receipt.sql
\ir ../migrations/20261223233211_classified_revisit_receipt.sql
CREATE TEMP TABLE saved_reader AS
  SELECT oid, pg_get_functiondef(oid) def, to_jsonb(p)-'prosrc' settings
  FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE other_lots AS SELECT * FROM fixture_read;

SET ROLE anon;
DO $setup$
DECLARE
  car uuid := md5('car at search')::uuid;
  obs uuid := md5('first quote')::uuid;
  event uuid := md5('same item')::uuid;
  first_page uuid := md5('first page')::uuid;
  change_page uuid := md5('new page')::uuid;
  url text := 'https://www.ebay.com/itm/123456789012';
  changed text := '2026-01-03T19:11:23.121Z';
  page jsonb := jsonb_build_object('capture','search_summary','identity_conflict',null,
    'price_original',jsonb_build_object('amount',20000,'currency','USD','converted',false),
    'search_page',jsonb_build_object('snapshot_id',first_page,'offset',200,'position',0));
  raw jsonb := page || jsonb_build_object('snapshot_id',first_page,'item_id','v1|123456789012|0',
    'price',jsonb_build_object('kind','buy_it_now','amount',20000,'currency','USD'),
    'buying_options',jsonb_build_array('FIXED_PRICE'));
  meta jsonb := jsonb_build_object('source','ebay-browse-search','page',page,'snapshot_id',first_page,
    'item_id',raw->>'item_id','price_kind','buy_it_now','currency','USD','observation_id',obs,
    'buying_options',jsonb_build_array('BEST_OFFER','FIXED_PRICE'),'price_snapshot_id',change_page,
    'price_original',jsonb_build_object('amount',18000,'currency','USD','converted',false),
    'price_changed_at',changed,'source_observed_at',changed,'last_checked_at',changed);
  vehicle jsonb := jsonb_build_object('id',car,'is_public',true,'sale_status','available',
    'asking_price',20000,'is_for_sale',false,'listing_url',replace(url,'www.',''));
  observation jsonb := jsonb_build_object('id',obs,'vehicle_id',car,'source_url',url,'source_identifier','123456789012',
    'kind','listing','is_superseded',false,'extraction_method','ebay_browse_search_v1',
    'observed_at','2026-01-01','extraction_metadata',jsonb_build_object('raw',raw));
  episode jsonb := jsonb_build_object('vehicle_id',car,'source_url',url,'source_platform','ebay_motors',
    'source_listing_id','123456789012','id',event,'metadata',meta,'event_type','listing',
    'event_status','active','current_price',18000,'currency_code','USD');
  base jsonb := jsonb_build_object('vehicle_id',car,'proof_url',url,'source','ebay_motors',
    'price_type','asking','proof_type','listing','is_estimate',false,'is_approximate',false,'is_outlier',false);
  prior jsonb := base || jsonb_build_object('value',20000,'as_of','2026-01-01','notes','ebay item 123456789012');
  revised jsonb := base || jsonb_build_object('value',18000,'as_of',changed,
    'notes','ebay item 123456789012 search page '||change_page);
  board jsonb := jsonb_build_object('vehicle_id',car,'event_id',event,'observation_id',obs,'source_platform','ebay_motors',
    'current_price',18000,'card',jsonb_build_object('price_kind','buy_it_now','url',url),
    'witnessed_at',changed,'live_until',now()+interval '1 hour');
BEGIN
  PERFORM set_config('test.classified',jsonb_build_object('vehicle',vehicle,
    'events',jsonb_build_array(episode),'observations',jsonb_build_array(observation))::text,false);
  PERFORM set_config('test.quotes',jsonb_build_array(prior,revised)::text,false);
  PERFORM set_config('test.offers',jsonb_build_array(board)::text,false);
  ASSERT (SELECT price_amount=20000 AND price_as_of IS NULL FROM vehicle_price_facts(ARRAY[car])),
    'reproduce the old undated headline';
END;
$setup$;
RESET ROLE;

\ir ../migrations/20261228142812_classified_ebay_search_quote.sql
\ir ../migrations/20261228142812_classified_ebay_search_quote.sql
DO $$ BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def<>pg_get_functiondef(p.oid)
          FROM pg_proc p JOIN saved_reader USING(oid)), 'same settings and grants';
  ASSERT NOT EXISTS ((TABLE other_lots EXCEPT ALL TABLE fixture_read)
                     UNION ALL (TABLE fixture_read EXCEPT ALL TABLE other_lots)), 'sale controls';
END $$;

SET ROLE anon;
DO $test$
DECLARE
  car uuid := md5('car at search')::uuid;
  doc jsonb := fixture();
  quotes jsonb := current_setting('test.quotes')::jsonb;
  offers jsonb := current_setting('test.offers')::jsonb;
  changed timestamptz := (quotes#>>'{1,as_of}')::timestamptz;
  item text := quotes#>>'{1,proof_url}';
  r record;
  head jsonb;
  patch jsonb;
BEGIN
  SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
  ASSERT r.price_kind='ask' AND r.price_amount=18000 AND r.ask_amount=18000
    AND r.price_as_of=changed AND r.ask_as_of=changed AND r.source_url=item
    AND r.platform='ebay_motors' AND r.outcome='for_sale', 'same item and dated revision';
  head := vehicle_profile_read(car)#>'{sections,0,price}';
  ASSERT head->>'value'='18000' AND (head->>'observed_at')::timestamptz=changed
    AND head#>>'{source,url}'=item, 'the profile uses the same dated offer';

  -- A later offer may also rise. The original amount is still the anchor.
  patch := jsonb_set(jsonb_set(doc,'{events,0,current_price}','21100'),
                     '{events,0,metadata,price_original,amount}','21100');
  PERFORM set_config('test.classified',patch::text,true);
  PERFORM set_config('test.quotes',jsonb_set(quotes,'{1,value}','21100')::text,true);
  PERFORM set_config('test.offers',jsonb_set(offers,'{0,current_price}','21100')::text,true);
  ASSERT (SELECT price_amount=21100 AND price_as_of=changed FROM vehicle_price_facts(ARRAY[car])),
    'the same checks admit increases';
  PERFORM set_config('test.classified',doc::text,true);
  PERFORM set_config('test.quotes',quotes::text,true);
  PERFORM set_config('test.offers',offers::text,true);

  -- One page cannot stand in for two observations even if both notes name it.
  patch := jsonb_set(doc,'{events,0,metadata,price_snapshot_id}',doc#>'{events,0,metadata,snapshot_id}');
  PERFORM set_config('test.classified',patch::text,true);
  PERFORM set_config('test.quotes',jsonb_set(quotes,'{1,notes}',to_jsonb(
    'ebay item 123456789012 search page '||(doc#>>'{events,0,metadata,snapshot_id}')))::text,true);
  ASSERT (SELECT price_amount=20000 FROM vehicle_price_facts(ARRAY[car])), 'same page twice';
  PERFORM set_config('test.quotes',quotes::text,true);

  FOR patch IN SELECT unnest(ARRAY[
    jsonb_set(doc,'{observations,0,source_identifier}','"123456789013"'),
    jsonb_set(doc,'{observations,0,source_snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(doc,'{observations,0,superseded_by}',to_jsonb(md5('replaced')::uuid)),
    jsonb_set(doc,'{observations,0,extraction_method}','"other"'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,item_id}','"v1|123456789012|1"'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,capture}','"other"'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,identity_conflict}','true'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,price,amount}','17000'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,price,kind}','"current_bid"'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,price_original,converted}','true'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,buying_options}','["AUCTION","FIXED_PRICE"]'),
    jsonb_set(doc,'{observations,0,extraction_metadata,raw,search_page,position}','1'),
    jsonb_set(jsonb_set(doc,'{observations,0,extraction_metadata,raw,search_page,position}','200'),
      '{events,0,metadata,page,search_page,position}','200'),
    jsonb_set(doc,'{events,0,metadata,page,price_original,currency}','"CAD"'),
    jsonb_set(doc,'{events,0,metadata,page,identity_conflict}','"year"'),
    jsonb_set(doc,'{events,0,metadata,snapshot_id}',to_jsonb(md5('wrong')::uuid)),
    jsonb_set(doc,'{events,0,metadata,price_snapshot_id}',doc#>'{events,0,metadata,snapshot_id}'),
    jsonb_set(doc,'{events,0,metadata,price_original,converted}','true'),
    jsonb_set(doc,'{events,0,metadata,buying_options}','["AUCTION"]'),
    jsonb_set(doc,'{events,0,bid_count}','1'),
    jsonb_set(doc,'{events,0,source_suspect}','["identity"]'),
    jsonb_set(doc,'{vehicle,listing_url}','"https://ebay.com/itm/123456789013"'),
    doc #- '{observations,0,extraction_metadata,raw,snapshot_id}'
  ]) LOOP
    PERFORM set_config('test.classified',patch::text,true);
    ASSERT (SELECT ask_amount=20000 AND ask_as_of IS NULL FROM vehicle_price_facts(ARRAY[car])),
      'uncorroborated search must not replace the vehicle amount';
  END LOOP;
  PERFORM set_config('test.classified',doc::text,true);
  FOR patch IN SELECT unnest(ARRAY[
    quotes #- '{0,notes}', quotes #- '{1,notes}', quotes - 0, quotes - 1,
    jsonb_set(quotes,'{0,is_outlier}','true'),
    quotes || jsonb_set(quotes->1,'{value}','17999')
  ]) LOOP
    PERFORM set_config('test.quotes',patch::text,true);
    ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(ARRAY[car])), 'missing or competing quote';
  END LOOP;
  PERFORM set_config('test.quotes',quotes::text,true);
  FOR patch IN SELECT unnest(ARRAY[
    '[]'::jsonb, jsonb_set(offers,'{0,current_price}','20000'),
    jsonb_set(offers,'{0,witnessed_at}','"2026-01-05"'),
    jsonb_set(offers,'{0,live_until}','"2025-01-01"'),
    jsonb_set(offers,'{0,observation_id}',to_jsonb(md5('other')::uuid))
  ]) LOOP
    PERFORM set_config('test.offers',patch::text,true);
    ASSERT (SELECT price_amount IS NULL AND ask_amount=18000 AND ask_as_of=changed
      FROM vehicle_price_facts(ARRAY[car])), 'a stale card must not revive the opening price';
  END LOOP;
  PERFORM set_config('test.offers',offers::text,true);
  PERFORM set_config('test.classified',jsonb_set(doc,'{observations,0,extraction_method}','"ebay_browse_api_v1"')::text,true);
  PERFORM set_config('test.quotes',(quotes #- '{0,notes}')::text,true);
  ASSERT (SELECT price_amount=18000 AND price_as_of=changed FROM vehicle_price_facts(ARRAY[car])),
    'the existing detail-page rule is unchanged';
END;
$test$;
RESET ROLE;

\ir ../rollbacks/20261228142812_classified_ebay_search_quote_down.sql
\ir ../rollbacks/20261228142812_classified_ebay_search_quote_down.sql
DO $$ BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
          FROM pg_proc p JOIN saved_reader USING(oid)), 'exact prior definition and grants';
END $$;
