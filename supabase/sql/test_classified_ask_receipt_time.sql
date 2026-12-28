-- Disposable contract. Preserve the existing sale, revisit and eBay controls.
\set ON_ERROR_STOP on
\ir test_classified_revisit_prices.sql
\ir ../migrations/20261228180627_classified_revisit_prices.sql
CREATE OR REPLACE VIEW classified_ask_sources AS
 SELECT 'craigslist'::text source_platform,true admitted,md5('publisher')::uuid observation_source_id
 UNION ALL SELECT 'facebook_marketplace',true,md5('marketplace')::uuid
 UNION ALL SELECT 'ebay_motors',true,md5('ebay')::uuid;

CREATE TEMP TABLE saved_timed_ask AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings
 FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE known_sale_controls AS SELECT * FROM fixture_read;

CREATE FUNCTION opening_fixture(fb boolean) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
 doc jsonb:=card_fixture(true);
 car jsonb:=doc->'vehicle';
 board jsonb:=doc->'board';
 item jsonb:=doc#>'{events,0}';
 reading jsonb:=doc#>'{observations,0}';
 url text:=item->>'source_url';
 post text:=item->>'source_listing_id';
 seen text:='2026-02-02T03:04:06.000Z';
 page_id uuid:=md5('new search page')::uuid;
 native jsonb:='{"amount":7400,"currency":"USD","converted":false}';
 page jsonb:=jsonb_build_object('capture','search_summary','price_original',native,'search_page',
    jsonb_build_object('snapshot_id',page_id,'position',117,'offset',200));
 media jsonb;
BEGIN
 item:=item||jsonb_build_object('current_price',7400);
 board:=board||jsonb_build_object('current_price',7400,'seen_at',now()-interval '1 hour','witnessed_at',now()-interval '1 hour');
 board:=jsonb_set(board,'{card,asking_price}','7400');
 IF fb THEN
   media:=jsonb_build_object('item_id',post,'attributes',jsonb_build_object('asking_price',7400,'raw',jsonb_build_object('asking_price','7400')),
     'source_capture',jsonb_build_object('capture_id',null,'observed_at',seen));
 ELSE
   post:='912345678901';
   url:='https://www.ebay.com/itm/'||post;
   seen:='2026-02-02T03:04:00.911Z';
   car:=car||jsonb_build_object('canonical_platform','ebay','platform_source','ebay-motors','discovery_source',null,
     'listing_url',replace(url,'www.',''),'is_for_sale',false);
   media:=page||jsonb_build_object('item_id','v1|'||post||'|0','snapshot_id',page_id,'buying_options',jsonb_build_array('FIXED_PRICE'),
     'price',jsonb_build_object('kind','buy_it_now','amount',7400,'currency','USD'));
   reading:=(reading-'structured_data')||jsonb_build_object('source_identifier',post,'source_url',url,'source_id',md5('ebay')::uuid,
     'observed_at',seen,'structured_data','{}'::jsonb,'extraction_method','ebay_browse_search_v1');
   item:=item||jsonb_build_object('source_platform','ebay_motors','source_listing_id',post,'source_url',url,
     'currency_code','USD','extraction_method','extract-ebay-motors:browse-sweep',
     'metadata',jsonb_build_object('source','ebay-browse-search','source_observed_at',seen,'listing_posted_at','2026-02-01T04:05:06Z',
       'last_checked_at',board->'witnessed_at','snapshot_id',page_id,'item_id',media->'item_id','observation_id',reading->'id',
       'buying_options',media->'buying_options','price_kind','buy_it_now','currency','USD','page',page));
   board:=board||jsonb_build_object('source_platform','ebay_motors','observation_id',reading->'id',
     'card',(board->'card')||jsonb_build_object('price_kind','buy_it_now','source','ebay_motors','url',url));
   doc:=doc||jsonb_build_object('history',jsonb_build_array(jsonb_build_object('vehicle_id',car->'id','source','ebay_motors',
     'price_type','asking','proof_type','listing','proof_url',url,'value',7400,'as_of',seen,'is_outlier',false,'is_estimate',false,
     'is_approximate',false,'notes','ebay item '||post)));
 END IF;
 reading:=reading||jsonb_build_object('extraction_metadata',jsonb_build_object('raw',media));
 RETURN doc||jsonb_build_object('vehicle',car,'board',board,'events',jsonb_build_array(item),'observations',jsonb_build_array(reading));
END $$;

SET ROLE anon;
DO $$
DECLARE fb boolean;
BEGIN
 FOREACH fb IN ARRAY ARRAY[true,false] LOOP
  PERFORM fixture_apply(opening_fixture(fb));
  -- The inherited profile fixture uses a fixed Craigslist label. Check the
  -- entire projection against itself before and after, except for the date.
  PERFORM set_config('test.opening_before_'||fb::text,
    ((vehicle_profile_read(md5('car:card')::uuid)#>'{sections,0}')#-'{price,observed_at}')::text,false);
  ASSERT (SELECT price_amount=7400 AND price_kind='ask' AND price_as_of IS NULL AND ask_as_of IS NULL
          FROM vehicle_price_facts(ARRAY[md5('car:card')::uuid])), 'before: original offer lacks its receipt time';
 END LOOP;
END $$;
RESET ROLE;

\ir ../migrations/20261228180628_classified_ask_receipt_time.sql
\ir ../migrations/20261228180628_classified_ask_receipt_time.sql
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def<>pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_timed_ask USING(oid)), 'same settings and grants';
 ASSERT NOT EXISTS ((TABLE known_sale_controls EXCEPT ALL TABLE fixture_read)
                    UNION ALL (TABLE fixture_read EXCEPT ALL TABLE known_sale_controls)), 'sale controls';
END $$;

SET ROLE anon;
DO $tests$
DECLARE
 car uuid:=md5('car:card')::uuid;
 fb boolean;
 doc jsonb;
 patch jsonb;
 v record;
 head jsonb;
 seen timestamptz;
BEGIN
 FOREACH fb IN ARRAY ARRAY[true,false] LOOP
  doc:=opening_fixture(fb);
  seen:=(doc#>>'{observations,0,observed_at}')::timestamptz;
  PERFORM fixture_apply(doc);
  SELECT * INTO STRICT v FROM vehicle_price_facts(ARRAY[car]);
  ASSERT v.price_kind='ask' AND v.price_amount=7400 AND v.ask_amount=7400 AND v.outcome='for_sale'
      AND v.price_as_of=seen AND v.ask_as_of=seen AND v.source_url=doc#>>'{vehicle,listing_url}'
      AND v.platform=doc#>>'{vehicle,canonical_platform}',
      'date only the matching original amount and keep its item URL';
  head:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT head#>>'{price,value}'='7400' AND (head#>>'{price,observed_at}')::timestamptz=seen
    AND head#>>'{price,source,url}'=doc#>>'{vehicle,listing_url}' AND
    (head#-'{price,observed_at}')=current_setting('test.opening_before_'||fb::text)::jsonb,
    'profile shows the receipt clock without changing amount, source or currency';
  FOR patch IN SELECT unnest(ARRAY[
    doc-'board',doc-'observations',jsonb_set(doc,'{board,seen_at}',to_jsonb(now()-interval '91 days')),jsonb_set(doc,'{board,live_until}','"2025-01-02"'),
    jsonb_set(doc,'{board,event_id}',to_jsonb(md5('another')::uuid)),jsonb_set(doc,'{board,current_price}','7250'),
    jsonb_set(doc,'{board,card,url}','"https://example.invalid/ad"'),jsonb_set(doc,'{board,card,asking_price}','"7400"'),
    jsonb_set(doc,'{board,card,source}','"other"'),jsonb_set(doc,'{board,card,vehicle_id}',to_jsonb(md5('else')::uuid)),
    jsonb_set(doc,'{events,0,metadata,listing_posted_at}','"2026-02-32T00:00:00Z"'),
    jsonb_set(doc,'{events,0,metadata,listing_posted_at}','"2026-02-05T00:00:00Z"'),
    jsonb_set(doc,'{events,0,metadata,price_before}','7500'),jsonb_set(doc,'{events,0,event_status}','"ended"'),
    jsonb_set(doc,'{events,0,price_basis_conflict}','true'),jsonb_set(doc,'{events,0,identity_check}','"mismatch"'),
    jsonb_set(doc,'{events,0,bid_count}','1'),jsonb_set(doc,'{events,0,duplicate_of_event_id}',to_jsonb(md5('other')::uuid)),
    jsonb_set(doc,'{events}',(doc->'events')||jsonb_set(doc#>'{events,0}','{id}',to_jsonb(md5('another')::uuid))),
    jsonb_set(doc,'{observations}',(doc->'observations')||jsonb_set(doc#>'{observations,0}','{id}',to_jsonb(md5('another')::uuid))),
    jsonb_set(doc,'{observations,0,source_identifier}','"99999999999"'),jsonb_set(doc,'{observations,0,is_superseded}','true'),
    jsonb_set(doc,'{observations,0,source_url}','"https://example.invalid/ad"'),
    jsonb_set(doc,'{observations,0,source_id}',to_jsonb(md5('changed')::uuid)),
    jsonb_set(doc,'{observations,0,structured_data,private}','true'),jsonb_set(doc,'{vehicle,owner_id}',to_jsonb(md5('owner')::uuid)),
    jsonb_set(doc,'{vehicle,merged_into_vehicle_id}',to_jsonb(md5('successor')::uuid))])
  LOOP
    PERFORM fixture_apply(patch);
    SELECT * INTO STRICT v FROM vehicle_price_facts(ARRAY[car]);
    ASSERT v.price_as_of IS NULL AND v.ask_as_of IS NULL, 'unmatched item, observation or board';
  END LOOP;
 END LOOP;
 doc:=opening_fixture(true);
 PERFORM fixture_apply(jsonb_set(doc,'{events,0,metadata,source}','"ingest"'));
 ASSERT (SELECT price_as_of='2026-02-02T03:04:06Z' FROM vehicle_price_facts(ARRAY[car])), 'first intake date';
 PERFORM fixture_apply(card_fixture(true));
 ASSERT (SELECT price_amount=7300 AND price_as_of IS NULL FROM vehicle_price_facts(ARRAY[car])), 'new amount keeps its date unknown';
 FOR patch IN SELECT unnest(ARRAY[
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,source_capture,observed_at}','"2026-02-03T08:30:09.108Z"'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,item_id}','"765432100000"'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,attributes,asking_price}','7300'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,attributes,raw,asking_price}','"7300"'),
   jsonb_set(doc,'{observations,0,structured_data,asking_price}','7200'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,listed_at}','"invalid"'),
   jsonb_set(doc,'{events,0,metadata,marketplace_listing_id}','"unbound"'),
   jsonb_set(doc,'{events,0,currency_code}','"USD"'),
   jsonb_set(opening_fixture(false),'{history}','[]'),
   jsonb_set(opening_fixture(false),'{history,0,as_of}','"2026-02-02T03:04:05.001Z"'),
   jsonb_set(opening_fixture(false),'{history,0,value}','7450'),
   jsonb_set(opening_fixture(false),'{history,0,is_approximate}','true'),
   jsonb_set(opening_fixture(false),'{events,0,metadata,page,price_original,converted}','true'),
   jsonb_set(opening_fixture(false),'{events,0,metadata,page,search_page,position}','90'),
   jsonb_set(opening_fixture(false),'{observations,0,extraction_metadata,raw,price,currency}','"EUR"'),
   jsonb_set(opening_fixture(false),'{observations,0,extraction_metadata,raw,price_original,converted}','true'),
   jsonb_set(opening_fixture(false),'{observations,0,extraction_metadata,raw,buying_options}','["AUCTION"]'),
   jsonb_set(opening_fixture(false),'{observations,0,extraction_metadata,raw,snapshot_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(opening_fixture(false),'{board,observation_id}',to_jsonb(md5('other')::uuid))])
 LOOP
  PERFORM fixture_apply(patch);
  ASSERT (SELECT price_as_of IS NULL AND ask_as_of IS NULL FROM vehicle_price_facts(ARRAY[car])), 'inconsistent source receipt';
 END LOOP;
END $tests$;
RESET ROLE;
\ir ../rollbacks/20261228180628_classified_ask_receipt_time_down.sql
\ir ../rollbacks/20261228180628_classified_ask_receipt_time_down.sql
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_timed_ask USING(oid)), 'same reader, settings and grants after undo';
END $$;
