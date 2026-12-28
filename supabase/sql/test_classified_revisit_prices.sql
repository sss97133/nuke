-- Disposable PostgreSQL 17 only. Reuse the sale, listing, currency, capture,
-- classified and eBay contracts and the anonymous profile projection.
\set ON_ERROR_STOP on
\ir test_classified_ebay_search_quote.sql
\ir ../migrations/20261228142812_classified_ebay_search_quote.sql
\ir ../migrations/20261228180109_classified_price_item_lookup.sql

CREATE OR REPLACE VIEW vehicles WITH (security_invoker=true) AS
 SELECT *, NULL::text listing_kind, NULL::uuid merged_into_vehicle_id,
           NULL::text platform_source, NULL::text discovery_source FROM house_cars
 UNION ALL
 SELECT *, fixture()#>>'{vehicle,listing_kind}', (fixture()#>>'{vehicle,merged_into_vehicle_id}')::uuid,
           fixture()#>>'{vehicle,platform_source}', fixture()#>>'{vehicle,discovery_source}'
 FROM jsonb_populate_record(NULL::house_cars,fixture()->'vehicle') WHERE is_public;
CREATE OR REPLACE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT *, NULL::uuid merged_from_vehicle_id, NULL::text sale_outcome, NULL::numeric high_bid,
           NULL::boolean price_basis_conflict, NULL::text price_verification, NULL::timestamptz extracted_at,
           NULL::text extraction_method FROM house_events
 UNION ALL
 SELECT e.*, (r->>'merged_from_vehicle_id')::uuid, r->>'sale_outcome', (r->>'high_bid')::numeric,
            (r->>'price_basis_conflict')::boolean, r->>'price_verification', (r->>'extracted_at')::timestamptz, r->>'extraction_method'
 FROM jsonb_array_elements(fixture()->'events') x(r)
 CROSS JOIN LATERAL jsonb_populate_record(NULL::house_events,r) e;
CREATE OR REPLACE VIEW classified_ask_sources AS
 SELECT 'craigslist'::text source_platform,true admitted,md5('publisher')::uuid observation_source_id
 UNION ALL SELECT 'facebook_marketplace',true,md5('marketplace')::uuid;

CREATE TEMP TABLE saved_card_reader AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings
 FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE previous_sales AS SELECT * FROM fixture_read;

CREATE FUNCTION card_fixture(fb boolean) RETURNS jsonb LANGUAGE sql STABLE AS $$
WITH ids AS (
  SELECT md5('car:card')::uuid car,md5('event:card')::uuid ev,
         CASE WHEN fb THEN 'facebook_marketplace' ELSE 'craigslist' END src,
         CASE WHEN fb THEN 'https://www.facebook.com/marketplace/item/1234567890123456/'
              ELSE 'https://www.craigslist.org/view/d/irvine-example-car/ABCDEFGHIJKLM123456789' END url,
         '2026-02-02T03:04:05.001Z' first_time,'2026-02-03T08:30:09.108Z' seen
)
SELECT jsonb_build_object(
 'vehicle',jsonb_build_object('id',car,'is_public',true,'sale_status','available','asking_price',7400,
   'listing_kind','vehicle','is_for_sale',true,'created_at','2026-02-02T03:04:05Z','canonical_outcome','for_sale',
   'canonical_platform',CASE WHEN fb THEN 'facebook-marketplace' ELSE src END,
   'platform_source',src,'discovery_source',CASE WHEN fb THEN src END,
   'listing_url',CASE WHEN fb THEN 'https://facebook.com/marketplace/item/1234567890123456' END),
 'events',jsonb_build_array(jsonb_build_object('vehicle_id',car,'id',ev,'source_platform',src,'source_url',url,
   'source_listing_id',CASE WHEN fb THEN '1234567890123456' ELSE 'card:ABCDEFGHIJKLM123456789' END,
   'event_type','listing','event_status',CASE WHEN fb THEN 'active' ELSE 'unknown' END,'bid_count',0,
   'current_price',7300,'created_at',first_time,'extracted_at',first_time,
   'extraction_method',CASE WHEN fb THEN 'ingest:classified' ELSE 'ingest:craigslist-card' END,
   'metadata',CASE WHEN fb THEN jsonb_build_object('source','marketplace_listings',
     'marketplace_listing_id',md5('exact ad')::uuid,'source_sighted_at',seen,'source_observed_at',seen,
     'source_observed_at_is_posted_at',false,'listing_posted_at','2026-02-01T04:05:06Z')
    ELSE jsonb_build_object('source','craigslist_search_card','last_checked_at',seen,
     'last_checked_via','craigslist_search_card','card_snapshot_id',md5('page')::uuid,
     'card_search_url','https://orangecounty.craigslist.org/search/cta','card_title','1998 Example Car',
     'source_observed_at','2026-02-02T03:02:52.015Z') END)),
 'observations',CASE WHEN fb THEN jsonb_build_array(jsonb_build_object('id',md5('observation')::uuid,
   'vehicle_id',car,'source_id',md5('marketplace')::uuid,'kind','listing','subject_type','vehicle',
   'source_url',url,'source_identifier','1234567890123456','extraction_method','fb_direct_input',
   'observed_at','2026-02-02T03:04:06Z','ingested_at','2026-02-02T03:04:06.128Z','is_superseded',false,
   'structured_data',jsonb_build_object('asking_price',7400))) ELSE '[]'::jsonb END,
 'board',jsonb_build_object('vehicle_id',car,'event_id',ev,'current_price',7300,'source_platform',src,
   'witnessed_at',seen,'live_until',now()+interval '1 hour','card',jsonb_build_object('url',url,
   'vehicle_id',car,'event_id',ev,'source',src,'asking_price',7300))) FROM ids
$$;

CREATE FUNCTION fixture_apply(doc jsonb) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('test.classified',doc::text,true);
  PERFORM set_config('test.quotes',coalesce(doc->'history','[]')::text,true);
  PERFORM set_config('test.offers',CASE WHEN doc?'board' THEN jsonb_build_array(doc->'board')::text ELSE '[]' END,true);
END;
$$;
SET ROLE anon;
DO $$
DECLARE
  fb boolean;
BEGIN
  FOREACH fb IN ARRAY ARRAY[true,false] LOOP
    PERFORM fixture_apply(card_fixture(fb));
    ASSERT (SELECT price_kind='ask' AND price_amount=7400 AND price_as_of IS NULL
      FROM vehicle_price_facts(ARRAY[md5('car:card')::uuid])), 'reproduces opening amount';
  END LOOP;
END $$;
RESET ROLE;

\ir ../migrations/20261228180627_classified_revisit_prices.sql
\ir ../migrations/20261228180627_classified_revisit_prices.sql
DO $$
BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def<>pg_get_functiondef(p.oid)
          FROM pg_proc p JOIN saved_card_reader USING(oid)), 'settings and grants preserved';
  ASSERT NOT EXISTS ((TABLE previous_sales EXCEPT ALL TABLE fixture_read)
                     UNION ALL (TABLE fixture_read EXCEPT ALL TABLE previous_sales)), 'prior sale controls';
END;
$$;

SET ROLE anon;
DO $test$
DECLARE
  car uuid:=md5('car:card')::uuid;
  fb boolean;
  doc jsonb;
  patch jsonb;
  delta jsonb;
  link text;
  fact record;
  head jsonb;
BEGIN
  FOREACH fb IN ARRAY ARRAY[true,false] LOOP
    doc:=card_fixture(fb);
    link:=doc#>>'{events,0,source_url}';
    PERFORM fixture_apply(doc);
    SELECT * INTO STRICT fact FROM vehicle_price_facts(ARRAY[car]);
    ASSERT fact.price_kind='ask' AND fact.price_amount=7300 AND fact.ask_amount=7300 AND fact.source_url=link
      AND fact.outcome='for_sale' AND fact.price_as_of IS NULL AND fact.ask_as_of IS NULL, 'same ad now lower';
    head:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT head->>'priceLabel'='Asking · currency unrecorded' AND head#>>'{price,value}'='7300'
      AND head#>>'{price,source,url}'=link AND head#>>'{price,observed_at}' IS NULL, 'the profile uses the ad, without a guessed currency or date';

    patch:=jsonb_set(jsonb_set(jsonb_set(doc,'{events,0,current_price}','8300'),
      '{board,current_price}','8300'),'{board,card,asking_price}','8300');
    PERFORM fixture_apply(patch);
    ASSERT (SELECT price_kind='ask' AND price_amount=8300 AND price_as_of IS NULL AND source_url=link
            FROM vehicle_price_facts(ARRAY[car])), 'same ad now higher';

    -- Nothing can re-date the older amount. Require the exact public ad for a new headline.
    FOREACH patch IN ARRAY ARRAY[doc-'board',jsonb_set(doc,'{board,live_until}',to_jsonb(now())),
      jsonb_set(doc,'{board,card,asking_price}','7400'),jsonb_set(doc,'{board,current_price}','7400'),
      jsonb_set(doc,'{board,card,vehicle_id}',to_jsonb(md5('wrong car')::uuid)),
      jsonb_set(doc,'{board,card,event_id}',to_jsonb(md5('wrong event')::uuid)),
      jsonb_set(doc,'{board,observation_id}',to_jsonb(md5('detail')::uuid)),
      jsonb_set(doc,'{board,card,source}','"other"'),jsonb_set(doc,'{board,witnessed_at}',to_jsonb(now()))]
    LOOP
      PERFORM fixture_apply(patch);
      SELECT * INTO STRICT fact FROM vehicle_price_facts(ARRAY[car]);
      ASSERT fact.price_kind IS NULL AND fact.outcome='unknown' AND fact.ask_amount=7400 AND fact.ask_as_of IS NULL,
        'keep the prior amount as history when the board is absent or stale';
    END LOOP;

    -- Another listing, a manual record, keys from another car, an invalid
    -- capture or a competing quote must keep the original scalar rule.
    FOREACH patch IN ARRAY ARRAY[
      jsonb_set(doc,'{vehicle,owner_id}',to_jsonb(md5('owner')::uuid)),
      jsonb_set(doc,'{vehicle,user_id}',to_jsonb(md5('user')::uuid)),
      jsonb_set(doc,'{vehicle,uploaded_by}',to_jsonb(md5('upload')::uuid)),
      jsonb_set(doc,'{vehicle,platform_url}','"https://other.invalid/post"'),
      jsonb_set(doc,'{vehicle,platform_source}','"other"'),
      jsonb_set(doc,'{vehicle,listing_kind}','"non_vehicle_item"'),
      jsonb_set(doc,'{vehicle,merged_into_vehicle_id}',to_jsonb(md5('other car')::uuid)),
      jsonb_set(doc,'{vehicle,listing_url}','"https://example.invalid/relist"'),
      jsonb_set(doc,'{vehicle,listing_updated_at}','"2026-02-04T00:00:00Z"'),
      jsonb_set(doc,'{events,0,source_listing_id}','"mismatch"'),
      jsonb_set(doc,'{events,0,metadata,source}','"different"'),
      jsonb_set(doc,'{events,0,metadata,observation_id}',to_jsonb(md5('other')::uuid)),
      jsonb_set(doc,'{events,0,price_basis_conflict}','true'),
      jsonb_set(doc,'{events,0,identity_check}','"mismatch"'),
      jsonb_set(doc,'{events,0,currency_code}','"CAD"'),
      jsonb_set(doc,'{events,0,metadata,currency}','"CAD"'),
      jsonb_set(doc,'{events,0,source_suspect}','["vehicle_id"]'),
      jsonb_set(doc,'{events,0,duplicate_of_event_id}',to_jsonb(md5('duplicate')::uuid)),
      jsonb_set(doc,'{events,0,merged_from_vehicle_id}',to_jsonb(md5('moved')::uuid)),
      jsonb_set(doc,'{events,0,extracted_at}','"2026-02-02T03:04:07Z"'),
      jsonb_set(doc,'{events,0,extraction_method}','"other"'),
      jsonb_set(doc,'{events,0,event_status}','"sold"'),
      jsonb_set(doc,'{events,0,final_price}','6000'),
      jsonb_set(doc,'{events,0,bid_count}','1'),
      jsonb_set(doc,'{events,0,current_price}','7300.25'),
      jsonb_set(doc,'{events,0,metadata,source_observed_at}','"2026-02-31T02:03:04.000Z"'),
      jsonb_set(doc,'{board,event_id}',to_jsonb(md5('another ad')::uuid)),
      jsonb_set(doc,'{board,card,url}','"https://example.invalid/another"'),
      doc||jsonb_build_object('history',jsonb_build_array(jsonb_build_object('vehicle_id',car,'price_type','asking','value',7800))),
      jsonb_set(doc,'{events}',(doc->'events')||jsonb_build_array((doc#>'{events,0}')||jsonb_build_object('id',md5('relist')::uuid)))]
    LOOP
      PERFORM fixture_apply(patch);
      ASSERT (SELECT price_kind='ask' AND price_amount=7400 FROM vehicle_price_facts(ARRAY[car])),
        'refuse ambiguous or unsupported revision';
    END LOOP;
  END LOOP;

  doc:=card_fixture(true);
  -- Closing an offer preserves its most recent amount. Exercise both paths
  -- before and after the board drops the event. The opening quote stays historical.
  patch:=jsonb_set(jsonb_set(doc,'{events,0,event_status}','"ended"'),
                   '{events,0,ended_at}',doc#>'{events,0,metadata,source_sighted_at}');
  FOREACH delta IN ARRAY ARRAY[patch,patch-'board',
    jsonb_set(patch,'{events,0,current_price}','7400'),
    jsonb_set(patch-'board','{events,0,current_price}','7400'),
    jsonb_set(patch,'{events,0,current_price}','8100'),
    jsonb_set(patch-'board','{events,0,current_price}','8100')] LOOP
    PERFORM fixture_apply(delta);
    SELECT * INTO STRICT fact FROM vehicle_price_facts(ARRAY[car]);
    ASSERT fact.outcome='ended' AND fact.price_kind IS NULL AND fact.price_amount IS NULL
      AND fact.ask_amount=7400 AND fact.sold_amount IS NULL, 'withdrawal is not a recorded sale';
    head:=vehicle_profile_read(car)#>'{sections,0}';
    ASSERT head->>'priceLabel' IS NULL AND head->>'price' IS NULL, 'no active price in the masthead';
  END LOOP;
  FOREACH patch IN ARRAY ARRAY[
    jsonb_set(doc,'{observations,0,source_identifier}','"1234567890123457"'),
    jsonb_set(doc,'{observations,0,structured_data,asking_price}','"7400"'),
    jsonb_set(doc,'{observations,0,source_id}',to_jsonb(md5('other source')::uuid)),
    jsonb_set(doc,'{observations,0,is_superseded}','true'),
    jsonb_set(doc,'{observations,0,structured_data,private}','true'),
    jsonb_set(doc,'{events,0,metadata,source_observed_at_is_posted_at}','true'),
    jsonb_set(doc,'{events,0,metadata,marketplace_listing_id}','"no key"'),
    doc-'observations',jsonb_set(doc,'{observations}',(doc->'observations')||(doc->'observations')),
    jsonb_set(card_fixture(false),'{events,0,metadata,card_snapshot_id}','"missing"'),
    jsonb_set(card_fixture(false),'{events,0,metadata,last_checked_at}','"2026-02-32T00:00:00.000Z"'),
    jsonb_set(card_fixture(false),'{events,0,metadata,last_checked_via}','"detail"'),
    jsonb_set(card_fixture(false),'{events,0,metadata,card_search_url}','"https://example.invalid/search/cta"'),
    jsonb_set(card_fixture(false),'{observations}',doc->'observations')]
  LOOP
    PERFORM fixture_apply(patch);
    ASSERT (SELECT price_kind='ask' AND price_amount=7400 FROM vehicle_price_facts(ARRAY[car])),
      'source-specific evidence required';
  END LOOP;
END;
$test$;
RESET ROLE;
\ir ../rollbacks/20261228180627_classified_revisit_prices_down.sql
\ir ../rollbacks/20261228180627_classified_revisit_prices_down.sql
DO $$ BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
          FROM pg_proc p JOIN saved_card_reader USING(oid)), 'exact prior reader and grants';
END $$;
