-- Contract: 20261231124500 adds absent BaT lots to the currency register, changes none that is there, and takes a run out again.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
DO $r$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = n) THEN EXECUTE 'CREATE ROLE ' || n; END IF; END LOOP; END $r$;
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_platform text, source_url text UNIQUE,
  event_status text, current_price numeric, final_price numeric, hammer_price numeric, starting_price numeric,
  currency_code text, currency_source text, metadata jsonb NOT NULL DEFAULT '{}');
\ir ../migrations/20261230235920_bat_listing_currency_fill_definition.sql
\ir ../migrations/20261231124500_load_bat_listing_currency.sql
\ir ../migrations/20261231124500_load_bat_listing_currency.sql

INSERT INTO public.bat_listing_currency_v1 (listing_url, currency_code, source_url, source_quote, run_id) VALUES
  ('https://bringatrailer.com/listing/old-1', 'EUR', 'https://bringatrailer.com/api', 'item.currency=EUR', 'bat_listing_currency_v1_20261107ap'),
  ('https://bringatrailer.com/listing/old-2', 'USD', 'https://bringatrailer.com/api', 'item.currency=USD', 'bat_listing_currency_v1_20261107ap');
INSERT INTO public.vehicle_events (source_platform, source_url, final_price) VALUES ('bat', 'https://bringatrailer.com/listing/new-usd/', 20000);

DO $t$
DECLARE r jsonb; n int; one jsonb := jsonb_build_object('source_url', 'listing_page_snapshots/x', 'observed_at', '2026-12-31T04:00:00Z');
BEGIN
  r := load_bat_listing_currency(jsonb_build_array(
    one || '{"listing_url":"https://www.bringatrailer.com/listing/new-usd/","currency_code":"USD","source_quote":"Sold for  USD $20,000 on 12/30/2026"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/new-eur","currency_code":"EUR","source_quote":"Bid to EUR €10,000"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/old-1","currency_code":"USD","source_quote":"Sold for USD $5"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/old-2","currency_code":"USD","source_quote":"Sold for USD $5"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/bare","currency_code":"USD","source_quote":"Sold for $20,000"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/wrong","currency_code":"USD","source_quote":"Sold for GBP £20,000"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/chf","currency_code":"CHF","source_quote":"Sold for CHF 20,000"}',
    one || '{"listing_url":"https://carsandbids.com/auctions/a","currency_code":"USD","source_quote":"Sold for USD $1"}',
    one || '{"listing_url":"https://bringatrailer.com/listing/noquote","currency_code":"USD"}'), 'load:test');
  IF (r ->> 'added')::int <> 2 OR (r ->> 'present')::int <> 1 OR jsonb_array_length(r -> 'refused') <> 5
     OR r #>> '{differs,0,has}' <> 'EUR' OR jsonb_array_length(r -> 'differs') <> 1 THEN RAISE EXCEPTION 'first load: %', r; END IF;
  IF (SELECT string_agg(currency_code || ' ' || run_id, ', ' ORDER BY listing_url) FROM bat_listing_currency_v1 WHERE listing_url LIKE '%/old-%')
     <> 'EUR bat_listing_currency_v1_20261107ap, USD bat_listing_currency_v1_20261107ap' THEN RAISE EXCEPTION 'a row already there changed'; END IF;
  IF EXISTS (SELECT 1 FROM vehicle_events WHERE currency_code IS NOT NULL) THEN RAISE EXCEPTION 'an event was written'; END IF;

  r := load_bat_listing_currency(jsonb_build_array(
    one || '{"listing_url":"https://bringatrailer.com/listing/new-eur","currency_code":"EUR","source_quote":"Bid to EUR €10,000"}'), 'load:again');
  IF (r ->> 'added')::int <> 0 OR (r ->> 'present')::int <> 1 THEN RAISE EXCEPTION 'second load: %', r; END IF;

  n := unload_bat_listing_currency('load:test');
  IF n <> 2 OR (SELECT count(*) FROM bat_listing_currency_v1) <> 2 THEN RAISE EXCEPTION 'unload took %', n; END IF;
  BEGIN
    PERFORM unload_bat_listing_currency('bat_listing_currency_v1_20261107ap');
    RAISE EXCEPTION 'the November load could be taken out';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM load_bat_listing_currency('[{}]', NULL);
    RAISE EXCEPTION 'a load without a run id was accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  IF has_function_privilege('anon', 'public.load_bat_listing_currency(jsonb,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.unload_bat_listing_currency(text)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.load_bat_listing_currency(jsonb,text)', 'EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
END $t$;
\ir ../rollbacks/20261231124500_load_bat_listing_currency_down.sql
SELECT 'ok' AS load_bat_listing_currency;
