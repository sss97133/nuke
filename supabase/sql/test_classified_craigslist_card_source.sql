-- Disposable PostgreSQL. Reuse the public profile and auction regression controls.
\set ON_ERROR_STOP on
\ir test_classified_ebay_prior_offer.sql
\ir ../migrations/20261228202314_classified_ebay_prior_offer.sql

CREATE TEMP TABLE saved_search_reader AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings
 FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE previous_search_sales AS SELECT * FROM fixture_read;

CREATE FUNCTION equal_card(first_check boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
 doc jsonb:=jsonb_set(card_fixture(false),'{vehicle,asking_price}','7300');
BEGIN
 doc:=jsonb_set(doc,'{board,witnessed_at}',doc#>'{events,0,created_at}');
 IF first_check THEN
   doc:=jsonb_set(doc,'{events,0,metadata,last_checked_at}',doc#>'{events,0,metadata,source_observed_at}');
 END IF;
 RETURN doc;
END;
$$;

SET ROLE anon;
DO $$
DECLARE
 first_check boolean;
BEGIN
 FOREACH first_check IN ARRAY ARRAY[true,false] LOOP
  PERFORM fixture_apply(equal_card(first_check));
  ASSERT (SELECT price_kind='ask' AND price_amount=7300 AND source_url IS NULL AND price_as_of IS NULL
          FROM vehicle_price_facts(ARRAY[md5('car:card')::uuid])), 'reproduces missing link on matching ask';
 END LOOP;
END $$;
RESET ROLE;

\ir ../migrations/20261230055324_classified_craigslist_card_source.sql
\ir ../migrations/20261230055324_classified_craigslist_card_source.sql
SET ROLE anon;
DO $checks$
DECLARE
 car uuid:=md5('car:card')::uuid;
 first_check boolean;
 doc jsonb;
 patch jsonb;
 head jsonb;
 url text;
 wanted timestamptz;
 r record;
 other jsonb;
BEGIN
 FOREACH first_check IN ARRAY ARRAY[true,false] LOOP
  doc:=equal_card(first_check);
  url:=doc#>>'{events,0,source_url}';
  wanted:=CASE WHEN first_check THEN (doc#>>'{events,0,metadata,source_observed_at}')::timestamptz END;
  PERFORM fixture_apply(doc);
  SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
  ASSERT r.source_url=url AND r.ask_amount=7300 AND r.price_amount=7300 AND r.price_kind='ask'
    AND r.outcome='for_sale', 'same amount opens the exact source event';
  ASSERT r.ask_as_of IS NOT DISTINCT FROM wanted AND r.price_as_of IS NOT DISTINCT FROM wanted,
    'only an opening price on its own receipt has a clock';
  head:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT head->>'priceLabel'='Asking · currency unrecorded' AND head#>>'{price,value}'='7300'
    AND head#>>'{price,source,url}'=url AND (head#>>'{price,observed_at}')::timestamptz IS NOT DISTINCT FROM wanted,
    'the public source control receives the link, no currency guess, and no visit date';
  -- A detail landing can have a numeric post ID and a new slug. Only the
  -- public board can show both live addresses behind the same share code.
  other:=(doc->'board')||jsonb_build_object('vehicle_id',md5('different car')::uuid,
    'event_id',md5('numeric event')::uuid,'observation_id',md5('detail receipt')::uuid,
    'card',jsonb_build_object('url',replace(url,'irvine-','brea-')));
  PERFORM set_config('test.offers',jsonb_build_array(doc->'board',other)::text,true);
  SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
  ASSERT r.source_url IS NULL AND r.price_amount=7300 AND r.price_as_of IS NULL AND r.ask_as_of IS NULL,
    'two public vehicles with the same share code and different slugs';
  FOREACH patch IN ARRAY ARRAY[
    jsonb_set(other,'{card,url}',to_jsonb(replace(url,'ABCDEFGHIJ','abcdefghiJ'))),
    jsonb_set(other,'{live_until}',to_jsonb(now())),
    jsonb_set(other,'{source_platform}','"ebay_motors"'),
    jsonb_set(other,'{card,url}','"https://www.craigslist.org/view/d/irvine-example-car/ABCDEFGHIJKLM123456789Z"')
  ] LOOP
    PERFORM set_config('test.offers',jsonb_build_array(doc->'board',patch)::text,true);
    SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
    ASSERT r.source_url=url AND r.ask_as_of IS NOT DISTINCT FROM wanted,
      'a different, expired or case-distinct key cannot veto this receipt';
  END LOOP;
  PERFORM fixture_apply(doc);
  other:=jsonb_set(doc#>'{events,0}','{id}',to_jsonb(md5('another ad')::uuid));
  FOREACH patch IN ARRAY ARRAY[
   doc-'board', jsonb_set(doc,'{board,live_until}',to_jsonb(now())),
   jsonb_set(doc,'{board,witnessed_at}','"2026-02-02T03:04:04Z"'),
   jsonb_set(doc,'{board,witnessed_at}',to_jsonb(now()+interval '1 minute')),
   jsonb_set(doc,'{board,ends_at}',to_jsonb(now()+interval '2 hours')),
   jsonb_set(doc,'{board,current_price}','7200'),jsonb_set(doc,'{board,card,asking_price}','"7300"'),
   jsonb_set(doc,'{board,card,source}','"other"'),jsonb_set(doc,'{board,card,url}','"https://other.invalid/ad"'),
   jsonb_set(doc,'{board,observation_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{board,card,event_id}',to_jsonb(md5('else')::uuid)),
   jsonb_set(doc,'{board,card,vehicle_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{board,event_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{events,0,metadata,source_observed_at}','"2026-02-31T02:03:04.000Z"'),
   jsonb_set(doc,'{events,0,metadata,source_observed_at}','"2026-02-02T03:04:05.001Z"'),
   jsonb_set(doc,'{events,0,metadata,source_observed_at_is_posted_at}','true'),
   jsonb_set(doc,'{events,0,metadata,episode_supersessions}','[{}]'),
   jsonb_set(doc,'{events,0,metadata,clock_locked_by_supersession}','true'),
   jsonb_set(doc,'{events,0,metadata,card_snapshot_id}','"not-a-receipt"'),
   jsonb_set(doc,'{events,0,metadata,last_checked_at}','"2026-02-02T03:02:52.014Z"'),
   jsonb_set(doc,'{events,0,metadata,last_checked_at}','"now"'),
   jsonb_set(doc,'{events,0,metadata,last_checked_at}','"2099-12-01T04:30:09.108Z"'),
   jsonb_set(doc,'{events,0,metadata,card_search_url}','"https://other.invalid/search/c"'),
   jsonb_set(doc,'{events,0,metadata,card_title}','""'),jsonb_set(doc,'{events,0,metadata,currency}','"USD"'),
   jsonb_set(doc,'{events,0,metadata,observation_id}',to_jsonb(md5('unrelated')::uuid)),
   jsonb_set(doc,'{events,0,metadata,removal}','{}'), jsonb_set(doc,'{events,0,event_status}','"sold"'),
   jsonb_set(doc,'{events,0,source_listing_id}','"card:DIFFERENT0123"'),
   jsonb_set(doc,'{events,0,identity_check}','"mismatch"'),jsonb_set(doc,'{events,0,source_suspect}','["url"]'),
   jsonb_set(doc,'{events,0,duplicate_of_event_id}',to_jsonb(md5('duplicate')::uuid)),
   jsonb_set(doc,'{events,0,merged_from_vehicle_id}',to_jsonb(md5('another')::uuid)),
   jsonb_set(doc,'{events,0,currency_code}','"CAD"'),jsonb_set(doc,'{events,0,price_basis_conflict}','true'),
   jsonb_set(doc,'{events,0,extraction_method}','"other"'),jsonb_set(doc,'{events,0,bid_count}','1'),
   jsonb_set(doc,'{vehicle,listing_kind}','"non_vehicle_item"'),jsonb_set(doc,'{vehicle,owner_id}',to_jsonb(md5('owner')::uuid)),
   jsonb_set(doc,'{vehicle,user_id}',to_jsonb(md5('user')::uuid)),jsonb_set(doc,'{vehicle,uploaded_by}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{vehicle,platform_source}','"other"'),jsonb_set(doc,'{vehicle,platform_url}','"https://other.invalid/ad"'),
   jsonb_set(doc,'{events,1}',other),
   jsonb_set(doc,'{events,1}',jsonb_set(other,'{vehicle_id}',to_jsonb(md5('different car')::uuid))),
   -- Two listings can share an exact URL with different identifiers or share a
   -- search-card token while the region or text in the URL changed.
   jsonb_set(doc,'{events,1}',jsonb_set(jsonb_set(other,'{vehicle_id}',to_jsonb(md5('other car')::uuid)),
     '{source_listing_id}','"123456789"')),
   jsonb_set(doc,'{events,1}',jsonb_set(jsonb_set(other,'{vehicle_id}',to_jsonb(md5('other car')::uuid)),
     '{source_url}',to_jsonb(replace(url,'irvine-','brea-')))),
   doc||jsonb_build_object('history',jsonb_build_array(jsonb_build_object('vehicle_id',car,'price_type','asking','value',7800)))
  ] LOOP
    PERFORM fixture_apply(patch);
    SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
    ASSERT r.price_kind='ask' AND r.price_amount=7300 AND r.ask_amount=7300 AND r.outcome='for_sale'
      AND r.price_as_of IS NULL AND r.ask_as_of IS NULL AND r.source_url IS NOT DISTINCT FROM patch#>>'{vehicle,platform_url}',
      'unconfirmed link keeps prior source '||patch::text;
  END LOOP;
 END LOOP;

 -- A check need not change the stored price. It must not supply a price date.
 doc:=equal_card(false);
 PERFORM fixture_apply(jsonb_set(doc,'{board,witnessed_at}',doc#>'{events,0,metadata,last_checked_at}'));
 SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
 ASSERT r.price_amount=7300 AND r.source_url=url AND r.price_as_of IS NULL, 'confirmed recheck with no dated price receipt';

 -- Changed and unavailable offers use the earlier revision rule.
 FOREACH first_check IN ARRAY ARRAY[true,false] LOOP
  doc:=card_fixture(first_check);
  PERFORM fixture_apply(doc);
  SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
  ASSERT r.price_kind='ask' AND r.price_amount=7300 AND r.ask_amount=7300 AND r.source_url=doc#>>'{events,0,source_url}'
    AND r.price_as_of IS NULL AND r.ask_as_of IS NULL, 'revision unchanged';
  PERFORM fixture_apply(doc-'board');
  SELECT * INTO STRICT r FROM vehicle_price_facts(ARRAY[car]);
  ASSERT r.price_kind IS NULL AND r.ask_amount=7400 AND r.outcome='unknown', 'revision off board remains historical';
 END LOOP;
 PERFORM fixture_apply(previous_item_fixture());
 ASSERT (SELECT price_kind IS NULL AND ask_amount=7400 FROM vehicle_price_facts(ARRAY[car])), 'earlier eBay item stays historical';
END $checks$;
RESET ROLE;
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def<>pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_search_reader USING(oid)), 'same type, grants and settings';
 ASSERT NOT EXISTS ((TABLE previous_search_sales EXCEPT ALL TABLE fixture_read)
                    UNION ALL (TABLE fixture_read EXCEPT ALL TABLE previous_search_sales)), 'prior sale controls';
END $$;
\ir ../rollbacks/20261230055324_classified_craigslist_card_source_down.sql
\ir ../rollbacks/20261230055324_classified_craigslist_card_source_down.sql
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_search_reader USING(oid)), 'restore exact reader and settings';
END $$;
