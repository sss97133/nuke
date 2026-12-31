-- Disposable PG17. Retain the native, classified and eBay contracts.
\set ON_ERROR_STOP on
\ir test_classified_ebay_search_quote.sql
\ir ../migrations/20261228142812_classified_ebay_search_quote.sql
CREATE TEMP TABLE saved_lookup AS
  SELECT oid, pg_get_functiondef(oid) def, to_jsonb(p)-'prosrc' settings
  FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE saved_lookup_prices AS
  SELECT * FROM vehicle_price_facts(ARRAY[md5('car at search')::uuid]);
\ir ../migrations/20261228180109_classified_price_item_lookup.sql
\ir ../migrations/20261228180109_classified_price_item_lookup.sql
DO $$ BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND prosrc LIKE '%other.duplicate_of_event_id IS NULL%OFFSET 0)%'
          FROM pg_proc p JOIN saved_lookup USING(oid)), 'bounded lookup, same permissions and settings';
  ASSERT (SELECT count(*)=1 FROM (SELECT * FROM saved_lookup_prices INTERSECT
          SELECT * FROM vehicle_price_facts(ARRAY[md5('car at search')::uuid])) x), 'all price fields unchanged';
  ASSERT NOT EXISTS (SELECT * FROM fixture_read EXCEPT SELECT * FROM other_lots), 'existing lots unchanged';
END $$;

SET ROLE anon;
DO $test$
DECLARE
  car uuid := md5('car at search')::uuid;
  doc jsonb := fixture();
  ad jsonb := doc#>'{events,0}';
  link text := ad->>'source_url';
  changed timestamptz := (current_setting('test.quotes')::jsonb#>>'{1,as_of}')::timestamptz;
  duplicate jsonb := ad || jsonb_build_object('id',md5('elsewhere')::uuid,'vehicle_id',md5('other car')::uuid);
  event jsonb;
  price record;
BEGIN
  ASSERT link='https://www.ebay.com/itm/123456789012';
  FOREACH event IN ARRAY ARRAY[duplicate, duplicate||jsonb_build_object('source_url',replace(link,'www.',''))] LOOP
    PERFORM set_config('test.classified',jsonb_set(doc,'{events}',jsonb_build_array(ad,event))::text,true);
    SELECT * INTO STRICT price FROM vehicle_price_facts(ARRAY[car]);
    ASSERT price.price_amount=20000 AND price.price_as_of IS NULL,
      'conflict on either URL still blocks the dated replacement';
  END LOOP;
  FOREACH event IN ARRAY ARRAY[duplicate||jsonb_build_object('source_url',link||'1'),
      duplicate||jsonb_build_object('source_platform','other'),
      duplicate||jsonb_build_object('duplicate_of_event_id',ad->>'id')] LOOP
    PERFORM set_config('test.classified',jsonb_set(doc,'{events}',jsonb_build_array(ad,event))::text,true);
    SELECT * INTO STRICT price FROM vehicle_price_facts(ARRAY[car]);
    ASSERT price.price_amount=18000 AND price.price_as_of=changed AND price.source_url=link,
      'a different item, another source or a resolved duplicate must not block';
  END LOOP;
  PERFORM set_config('test.classified',doc::text,true);
  ASSERT (vehicle_profile_read(car)#>>'{sections,0,price,value}')::numeric=18000, 'anonymous profile';
END
$test$;
RESET ROLE;

\ir ../rollbacks/20261228180109_classified_price_item_lookup_down.sql
\ir ../rollbacks/20261228180109_classified_price_item_lookup_down.sql
DO $$ BEGIN
  ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
          FROM pg_proc p JOIN saved_lookup USING(oid)), 'exact prior definition and grants';
END $$;
