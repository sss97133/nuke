-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_keep_cited_sale -f this-file.sql
-- Contract for 20261231134500_keep_cited_sale.sql, through the live sale writer, the live guards and the BaT result trigger:
-- a cited sale amount is replaced only by the writer or by a later sale with its own day; the rest of a refused write lands, and
-- the refusal is counted with the writer's name.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%'
   OR current_setting('server_version_num')::int / 10000 <> 17
   OR EXISTS(SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
 RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database'; END IF;
END $$;
SET statement_timeout='30s';
SET lock_timeout='3s';
SET TimeZone='UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: disposable test fixture
CREATE TABLE public.vehicles(
  id uuid PRIMARY KEY,
  sale_price integer, sale_status text, auction_outcome text, reserve_status text,
  high_bid integer, winning_bid integer, bat_sold_price numeric, sold_price integer,
  sale_date date, bat_sale_date date, auction_end_date text,
  bat_buyer text, bat_seller text, seller_name text,
  canonical_platform text, platform_source text, msrp numeric, msrp_source text, listing_kind text,
  year integer, make text, model text, bat_auction_url text, asking_price numeric,
  interior_color text, color text, provenance_metadata jsonb,
  discovery_url text, auction_source text, normalized_model text, normalized_series text,
  listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid, is_for_sale boolean, auction_status text, sale_price_currency text, extractor_version text,
  sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date, sale_price_fx_source text, sale_price_fx_provider text, updated_at timestamptz);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, is_superseded boolean);
CREATE TABLE public.auction_events(
  id uuid PRIMARY KEY, vehicle_id uuid, source text, source_url text, outcome text,
  high_bid numeric, winning_bid numeric, winning_bidder text, raw_data jsonb, auction_end_date timestamptz);
CREATE TABLE public.done_checks(key text PRIMARY KEY, expectation text, count_sql text, said_done_in text, stall_days integer, closed_at timestamptz, closed_reason text);
CREATE FUNCTION public.auto_normalize_vehicle_model() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
\ir helpers/sale_writers_live_20261224.sql
-- one rate per currency, as the live function returns it: the amount in dollars rounded to cents, the rate, its day and its provider
CREATE OR REPLACE FUNCTION public.vehicle_sale_price_fx_usd_preferred(p_amount numeric, p_cur text, p_date date, p_provider text)
 RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS $$
  SELECT CASE WHEN p_cur = 'USD' THEN p_amount ELSE round(p_amount * r.rate, 2) END, CASE WHEN p_cur <> 'USD' THEN r.rate END,
         CASE WHEN p_cur <> 'USD' THEN p_date END, CASE WHEN p_cur <> 'USD' THEN 'boe ' || p_cur END, CASE WHEN p_cur <> 'USD' THEN 'boe' END
  FROM (VALUES ('EUR', 1.1918997114), ('CHF', 1.0396928294), ('JPY', 0.0067113207), ('USD', 1)) r(cur, rate) WHERE r.cur = p_cur AND p_date IS NOT NULL $$;
-- the form the currency guard calls
CREATE FUNCTION public.vehicle_sale_price_fx_usd_preferred(p_amount numeric, p_cur text, p_date date)
 RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS $$
  SELECT * FROM public.vehicle_sale_price_fx_usd_preferred(p_amount, p_cur, p_date, NULL::text) $$;
\ir ../migrations/20261230235400_settled_lot_not_active.sql
\ir ../migrations/20261231001500_auction_status_correctable.sql
-- auction_event_result_car() as 20261231005330 defines it; the rest of that file needs the lots.
CREATE FUNCTION public.auction_event_result_car(v public.vehicles) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_build_object('auction_status', v.auction_status, 'sale_price_currency', v.sale_price_currency, 'sale_price_usd', v.sale_price_usd,
    'sale_price_fx_rate', v.sale_price_fx_rate, 'sale_price_fx_date', v.sale_price_fx_date, 'sale_price_fx_source', v.sale_price_fx_source,
    'sale_price_fx_provider', v.sale_price_fx_provider) $$;
\ir ../migrations/20261231092500_sale_correction_undo_as_stored.sql
\ir ../migrations/20261230235910_sale_currency_guard_converts.sql
\ir ../migrations/20261018041000_project_bat_result_to_vehicle.sql
\ir ../migrations/20261018042000_project_bat_result_latest_lot_only.sql
\ir ../migrations/20261018043000_project_bat_result_other_source_stands.sql

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', label; END IF; RAISE NOTICE 'ok %', label; END $$;
CREATE FUNCTION pg_temp.u(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('10000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.e(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('20000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.car(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', coalesce(sale_price::text, '-'), coalesce(sale_date::text, '-'), coalesce(sale_status, '-')) FROM vehicles WHERE id = pg_temp.u(n) $$;
-- a car whose amount was corrected to p_price with a citation of p_ref
CREATE FUNCTION pg_temp.cited(n integer, p_was integer, p_price integer, p_day date, p_ref text, p_page text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO vehicles (id, sale_price, sale_date, sale_status, listing_url, extractor_version) VALUES (pg_temp.u(n), p_was, p_day, 'sold', p_page, 'old-importer');
  PERFORM correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.u(n),
    'source', jsonb_build_object('type', 'page', 'ref', p_ref, 'run_id', 'contract'),
    'corrections', jsonb_build_object('sale_price', jsonb_build_object('value', p_price, 'expected', p_was)))), 'contract', 'the page says so');
END $$;
CREATE FUNCTION pg_temp.lot(n integer, p_car integer, p_page text, p_price numeric, p_day text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, winning_bid, raw_data, auction_end_date)
  VALUES (pg_temp.e(n), pg_temp.u(p_car), 'bat', p_page, 'sold', p_price, p_price, '{}', p_day::timestamptz);
  RETURN project_bat_result_to_vehicle(pg_temp.e(n)); END $$;

-- What is there today: an uncited older sale replaces the cited one, and a lot's own page no longer protects its correction.
SELECT pg_temp.cited(90, 100, 550000, '2025-03-01', 'https://bringatrailer.com/listing/before');
UPDATE vehicles SET sale_price = 687500, extractor_version = 'imp:2' WHERE id = pg_temp.u(90);
SELECT pg_temp.ok('before: the cited amount is overwritten', pg_temp.car(90) = '687500|2025-03-01|sold');
SELECT pg_temp.cited(91, 18000, 7400, '2025-06-20', 'https://bringatrailer.com/listing/own', 'https://bringatrailer.com/listing/own');
SELECT pg_temp.lot(91, 91, 'https://bringatrailer.com/listing/own', 18000, '2025-06-20 18:00Z');
SELECT pg_temp.ok('before: the lot row undoes a correction cited to its own page', pg_temp.car(91) = '18000|2025-06-20|sold');

\ir ../migrations/20261231134500_keep_cited_sale.sql
\ir ../migrations/20261231134500_keep_cited_sale.sql

-- An older sale of another house: 550,000 of 2025 is cited, the importer brings 687,500 of 2011.
SELECT pg_temp.cited(1, 100, 550000, '2025-03-01', 'https://bringatrailer.com/listing/a');
UPDATE vehicles SET sale_price = 687500, sale_date = '2011-08-20', sale_status = 'sold', color = 'Red', extractor_version = 'imp:2' WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('an older sale is refused and the rest of the write lands', pg_temp.car(1) = '550000|2025-03-01|sold'
  AND (SELECT color = 'Red' AND extractor_version = 'imp:2' FROM vehicles WHERE id = pg_temp.u(1)));
UPDATE vehicles SET sale_price = 687500 WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('an amount without its day is refused', pg_temp.car(1) = '550000|2025-03-01|sold');
UPDATE vehicles SET sale_price = 687500, sale_date = '2011-08-20' WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('the refusal names the writer and counts the tries', (SELECT writer = 'imp:2' AND times = 2 AND kept_price = 550000 AND kept_by = 'contract' AND NOT signed_in
  FROM cited_sale_refusals WHERE vehicle_id = pg_temp.u(1) AND offered_day = '2011-08-20'));

-- A later sale of another house: 75,000 of 2017 is cited, the importer brings 104,500 of 2018.
SELECT pg_temp.cited(2, 100, 75000, '2017-05-10', 'https://bringatrailer.com/listing/b');
UPDATE vehicles SET sale_price = 104500 WHERE id = pg_temp.u(2);
SELECT pg_temp.ok('a later sale without its day is refused', pg_temp.car(2) = '75000|2017-05-10|sold');
UPDATE vehicles SET sale_price = 104500, sale_date = '2017-05-12' WHERE id = pg_temp.u(2);
SELECT pg_temp.ok('two days later is the same sale', pg_temp.car(2) = '75000|2017-05-10|sold');
UPDATE vehicles SET sale_price = 104500, sale_date = '2018-08-01', sale_status = 'sold' WHERE id = pg_temp.u(2);
SELECT pg_temp.ok('a later sale brings amount and day together', pg_temp.car(2) = '104500|2018-08-01|sold');
UPDATE vehicles SET sale_price = 104501 WHERE id = pg_temp.u(2);
SELECT pg_temp.ok('that sale carries no citation and stays open', pg_temp.car(2) = '104501|2018-08-01|sold');

-- 7,400 is cited to another page; the car's BaT lot row holds 18,000.
SELECT pg_temp.cited(3, 18000, 7400, '2025-06-20', 'https://other.example/record', 'https://bringatrailer.com/listing/c');
SELECT pg_temp.lot(3, 3, 'https://bringatrailer.com/listing/c', 18000, '2025-06-20 18:00Z') ->> 'status' AS st \gset
SELECT pg_temp.ok('same lot, citation of another page', :'st'
  IN ('later_other_source', 'cited_price_stands')
  AND pg_temp.car(3) = '7400|2025-06-20|sold');
SELECT pg_temp.cited(4, 18000, 7400, '2025-06-20', 'https://bringatrailer.com/listing/d', 'https://bringatrailer.com/listing/d');
SELECT pg_temp.lot(4, 4, 'https://bringatrailer.com/listing/d', 18000, '2025-06-20 18:00Z') ->> 'status' AS st \gset
SELECT pg_temp.ok('same lot, citation of its own page', :'st' = 'cited_price_stands'
  AND pg_temp.car(4) = '7400|2025-06-20|sold');
SELECT pg_temp.cited(5, 18000, 7400, '2023-06-20', 'https://bringatrailer.com/listing/e', 'https://bringatrailer.com/listing/e');
SELECT pg_temp.lot(5, 5, 'https://bringatrailer.com/listing/e', 18000, '2025-06-20 18:00Z') ->> 'status' AS st \gset
SELECT pg_temp.ok('a later lot replaces it, amount and day together', :'st' = 'current'
  AND pg_temp.car(5) = '18000|2025-06-20|sold');
UPDATE auction_events SET high_bid = 18500, winning_bid = 18500 WHERE id = pg_temp.e(5);
SELECT project_bat_result_to_vehicle(pg_temp.e(5));
SELECT pg_temp.ok('a new reading of the same result row still moves its own amount', pg_temp.car(5) = '18500|2025-06-20|sold');
INSERT INTO vehicles (id, sale_price, sale_date, sale_status, listing_url) VALUES (pg_temp.u(6), 5000, '2026-02-01', 'sold', 'https://bringatrailer.com/listing/f');
SELECT pg_temp.lot(6, 6, 'https://bringatrailer.com/listing/f', 9000, '2024-02-01 18:00Z') ->> 'status' AS st \gset
SELECT pg_temp.ok('an older lot never goes over a later sale, cited or not', :'st' = 'car_has_newer_sale'
  AND pg_temp.car(6) = '5000|2026-02-01|sold');

-- What still passes.
SELECT correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.u(1), 'source', jsonb_build_object('type', 'page', 'ref', 'r', 'run_id', 'x'),
  'corrections', jsonb_build_object('sale_price', jsonb_build_object('value', 540000, 'expected', 550000)))), 'contract', 'read again');
SELECT pg_temp.ok('the writer corrects a cited amount', pg_temp.car(1) = '540000|2025-03-01|sold');
UPDATE vehicles SET sale_status = 'auction_live' WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('a sold car can be offered again', pg_temp.car(1) = '540000|2025-03-01|auction_live');
SELECT pg_temp.cited(7, 100, 9000, NULL, 'https://other.example/7');
UPDATE vehicles SET sale_date = '2024-01-05' WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('an empty day is filled', pg_temp.car(7) = '9000|2024-01-05|sold');
UPDATE vehicles SET sale_date = '2024-03-05' WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('a day alone does not move', pg_temp.car(7) = '9000|2024-01-05|sold');
UPDATE vehicles SET sale_price = NULL, sale_date = NULL, sale_status = 'not_sold' WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('nothing empties it', pg_temp.car(7) = '9000|2024-01-05|sold');
UPDATE vehicles SET sale_price_currency = 'EUR' WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('the currency is part of the sale', (SELECT sale_price_currency IS NULL FROM vehicles WHERE id = pg_temp.u(7)));
UPDATE vehicles SET sale_price = 1, provenance_metadata = '{"importer": true}' WHERE id = pg_temp.u(7);
UPDATE vehicles SET sale_price = 1 WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('a refused write does not take the citation with it', pg_temp.car(7) = '9000|2024-01-05|sold'
  AND (SELECT provenance_metadata ? 'importer' FROM vehicles WHERE id = pg_temp.u(7)));

-- Foreign sales. sale_price holds the amount in its own currency; the dollars stand beside it. n, amount, currency on the car.
CREATE FUNCTION pg_temp.held(n integer, p_price integer, p_day date) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicles (id, sale_price, sale_date, sale_status, extractor_version) VALUES (pg_temp.u(n), p_price, p_day, 'sold', 'old-importer') $$;
CREATE FUNCTION pg_temp.fix(n integer, c jsonb, more jsonb DEFAULT '{}') RETURNS void LANGUAGE sql AS $$
  SELECT correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.u(n),
    'source', '{"type":"page","ref":"listing_page_snapshots/1","url":"https://house.example/lot/7","run_id":"contract"}'::jsonb, 'corrections', c) || more), 'contract', 'the page prints it') $$;
CREATE FUNCTION pg_temp.money(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', sale_price, coalesce(sale_price_currency, '-'), coalesce(sale_price_usd::text, '-'), coalesce(sale_date::text, '-')) FROM vehicles WHERE id = pg_temp.u(n) $$;
-- the amount and its currency are cited together
SELECT pg_temp.held(20, 1000, '2026-01-30');
SELECT pg_temp.fix(20, '{"sale_price":{"value":1386000,"expected":1000},"sale_price_currency":{"value":"EUR","expected":null}}');
UPDATE vehicles SET sale_price = 1651973, sale_price_currency = 'USD' WHERE id = pg_temp.u(20);
SELECT pg_temp.ok('a cited foreign amount stands, with its dollars', pg_temp.money(20) = '1386000|EUR|1651973.00|2026-01-30');
-- only the currency and the day are cited: the amount was right, it was read as dollars
SELECT pg_temp.held(21, 1386000, NULL), pg_temp.held(22, 120000000, '2026-01-30'), pg_temp.held(23, 80500, '2025-02-27');
SELECT pg_temp.fix(21, '{"sale_price_currency":{"value":"EUR","expected":null},"sale_date":{"value":"2026-01-30","expected":null}}');
SELECT pg_temp.fix(22, '{"sale_price_currency":{"value":"JPY","expected":null}}');
SELECT pg_temp.fix(23, '{"sale_price_currency":{"value":"EUR","expected":null}}');
SELECT pg_temp.ok('a cited currency cites its amount', (SELECT bool_and(standing_sale_citation(provenance_metadata, sale_price) IS NOT NULL
  AND standing_sale_citation(provenance_metadata, sale_price * 1.01) IS NULL) AND count(*) = 3 FROM vehicles WHERE id IN (pg_temp.u(21), pg_temp.u(22), pg_temp.u(23))));
UPDATE vehicles SET sale_price_currency = NULL WHERE id = pg_temp.u(21);
UPDATE vehicles SET sale_price = 1651973, sale_price_currency = 'USD', sale_date = '2026-01-23' WHERE id = pg_temp.u(21);
SELECT pg_temp.ok('the importer cannot turn it back into dollars', pg_temp.money(21) = '1386000|EUR|1651973.00|2026-01-30');
-- a currency corrected before the writer kept the dollars: the amount cannot be named, so the one on the car stands
SELECT pg_temp.ok('an older currency citation counts', standing_sale_citation('{"sale_provenance_corrections":[{"field":"sale_price_currency","corrected":"GBP","asserted_at":"2026-10-01"}]}', 500) IS NOT NULL
  AND standing_sale_citation('{"sale_provenance_corrections":[{"field":"sale_price","corrected":400,"asserted_at":"2026-09-01"},{"field":"sale_price_currency","corrected":"GBP","asserted_at":"2026-10-01"}]}', 500) IS NULL);
-- the undo takes the citation of the currency back: that car is open again
SELECT pg_temp.fix(23, '{"sale_price_currency":{"value":null,"expected":"EUR"}}', jsonb_build_object('undo_of',
  (SELECT provenance_metadata #>> '{sale_provenance_corrections,0,asserted_at}' FROM vehicles WHERE id = pg_temp.u(23))));
UPDATE vehicles SET sale_price = 90000 WHERE id = pg_temp.u(23);
SELECT pg_temp.ok('an undone currency cites nothing', (SELECT sale_price = 90000 FROM vehicles WHERE id = pg_temp.u(23)));

-- A write of the metadata alone.
UPDATE vehicles SET provenance_metadata = '{"other": 1}' WHERE id = pg_temp.u(20);
UPDATE vehicles SET provenance_metadata = NULL WHERE id = pg_temp.u(21);
SELECT pg_temp.ok('replacing the metadata keeps the corrections', (SELECT provenance_metadata ? 'other' AND jsonb_array_length(provenance_metadata -> 'sale_provenance_corrections') = 2 FROM vehicles WHERE id = pg_temp.u(20))
  AND (SELECT jsonb_array_length(provenance_metadata -> 'sale_provenance_corrections') = 2 FROM vehicles WHERE id = pg_temp.u(21)));
UPDATE vehicles SET sale_price = 7 WHERE id IN (pg_temp.u(20), pg_temp.u(21));
SELECT pg_temp.ok('and the next price write is refused', pg_temp.money(20) = '1386000|EUR|1651973.00|2026-01-30' AND pg_temp.money(21) = '1386000|EUR|1651973.00|2026-01-30');
SELECT pg_temp.ok('a metadata write is not a refused sale', NOT EXISTS (SELECT FROM cited_sale_refusals WHERE offered_price = kept_price AND offered_day IS NOT DISTINCT FROM kept_day AND vehicle_id = pg_temp.u(20)));
UPDATE vehicles SET provenance_metadata = jsonb_set(provenance_metadata, '{sale_provenance_corrections,0,source,ref}', '"masked"') WHERE id = pg_temp.u(20);
SELECT pg_temp.ok('a reference in a correction can still be masked', (SELECT provenance_metadata #>> '{sale_provenance_corrections,0,source,ref}' = 'masked' FROM vehicles WHERE id = pg_temp.u(20)));

-- A car that never sold: the list holds citations of other fields too.
INSERT INTO vehicles (id, provenance_metadata) VALUES (pg_temp.u(26), '{"sale_provenance_corrections":[{"field":"mileage","corrected":37300,"asserted_at":"2026-12-01"}]}');
UPDATE vehicles SET provenance_metadata = '{"other": 1}' WHERE id = pg_temp.u(26);
SELECT pg_temp.ok('a car without a sale keeps its corrections too', (SELECT provenance_metadata ? 'other' AND provenance_metadata #>> '{sale_provenance_corrections,0,field}' = 'mileage'
  FROM vehicles WHERE id = pg_temp.u(26)));
UPDATE vehicles SET sale_price = 5000, sale_date = '2026-12-02', sale_status = 'sold' WHERE id = pg_temp.u(26);
SELECT pg_temp.ok('and takes its first sale', pg_temp.car(26) = '5000|2026-12-02|sold');

-- A re-read lot replaces the sale through the writer. Its currency belongs in that correction: sent in a second request it is refused,
-- because a label on a cited amount needs a source too.
CREATE FUNCTION pg_temp.reread(n integer, p_was_cur text, p_was_day date, p_cur text, p_day date) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO vehicles (id, sale_price, sale_date, sale_status, sale_price_currency) VALUES (pg_temp.u(n), 50000, p_was_day, 'sold', p_was_cur);
  PERFORM correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.u(n), 'source', '{"type":"page","ref":"https://example.org/lot"}'::jsonb,
    'corrections', jsonb_build_object('sale_price', '{"value":"61000","expected":"50000"}'::jsonb, 'sale_date', jsonb_build_object('value', p_day, 'expected', p_was_day))
      || CASE WHEN p_cur IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('sale_price_currency', jsonb_build_object('value', p_cur)) END)), 'contract', 'the page says so'); END $$;
SELECT pg_temp.reread(30, NULL, '2024-01-10', NULL, '2025-08-13');
UPDATE vehicles SET sale_price_currency = 'EUR', extractor_version = 'imp:late' WHERE id = pg_temp.u(30);
SELECT pg_temp.ok('a currency in a second request is refused and counted', pg_temp.money(30) = '61000|-|-|2025-08-13'
  AND (SELECT offered_currency = 'EUR' FROM cited_sale_refusals WHERE vehicle_id = pg_temp.u(30) AND writer = 'imp:late'));
SELECT pg_temp.reread(31, NULL, '2024-01-10', 'EUR', '2025-08-13');
SELECT pg_temp.ok('euros in the same correction, over dollars', pg_temp.money(31) = '61000|EUR|72705.88|2025-08-13');
SELECT pg_temp.reread(32, 'EUR', '2024-01-10', 'USD', '2025-08-13');
SELECT pg_temp.ok('dollars over euros, new day', pg_temp.money(32) = '61000|USD|61000|2025-08-13');
SELECT pg_temp.reread(33, 'EUR', '2024-01-10', 'USD', '2024-01-10');
SELECT pg_temp.ok('dollars over euros, same day', pg_temp.money(33) = '61000|USD|61000|2024-01-10');
SELECT pg_temp.reread(34, NULL, NULL, 'EUR', '2025-08-13');
SELECT pg_temp.ok('euros on a car whose sale had no day', pg_temp.money(34) = '61000|EUR|72705.88|2025-08-13');

-- The undo of a merge: the merge filled an empty day beside a cited amount, unmerge_vehicle() takes it back (its statement of 20261021200000).
SELECT pg_temp.cited(25, 100, 8000, NULL, 'https://other.example/25');
UPDATE vehicles SET sale_date = coalesce(sale_date, '2024-05-01') WHERE id = pg_temp.u(25);
CREATE FUNCTION public.unmerge_vehicle(p uuid, v_key text, v_val jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE format('UPDATE vehicles SET %1$I = NULL WHERE id = $1 AND to_jsonb(%1$I) = $2', v_key) USING p, v_val; END $$;
SELECT unmerge_vehicle(pg_temp.u(25), 'sale_price', '8000');
SELECT pg_temp.ok('the undo of a merge never takes the amount', pg_temp.car(25) = '8000|2024-05-01|sold');
SELECT unmerge_vehicle(pg_temp.u(25), 'sale_date', '"2024-05-01"');
SELECT pg_temp.ok('it takes back the day the merge filled', pg_temp.car(25) = '8000|-|sold');

-- A signed-in person who saves the form.
DO $$ DECLARE said text; BEGIN
  PERFORM set_config('test.uid', '30000000-0000-0000-0000-000000000001', true);
  BEGIN UPDATE vehicles SET sale_price = 1000000, color = 'Green' WHERE id = pg_temp.u(20); EXCEPTION WHEN raise_exception THEN said := SQLERRM; END;
  PERFORM pg_temp.ok('is told where the price comes from: ' || coalesce(said, 'nothing'),
    said = 'Not saved: the sale on this car (EUR 1,386,000 on 2026-01-30) has a source: https://house.example/lot/7. A new sale needs its own source.');
  UPDATE vehicles SET sale_price = 1386000, sale_price_currency = 'EUR', color = 'Green' WHERE id = pg_temp.u(20);
  PERFORM pg_temp.ok('a form that leaves the sale alone saves', (SELECT color = 'Green' FROM vehicles WHERE id = pg_temp.u(20)));
  UPDATE vehicles SET sale_price = 95000 WHERE id = pg_temp.u(23);
  PERFORM pg_temp.ok('an uncited price stays editable', (SELECT sale_price = 95000 FROM vehicles WHERE id = pg_temp.u(23)));
  PERFORM set_config('test.uid', '', true);
END $$;

-- Who wrote it: a SQL function by its name, a job by app.writer, a function that a signed-in person called.
CREATE FUNCTION public.some_importer(p uuid) RETURNS void LANGUAGE plpgsql AS $$ BEGIN UPDATE vehicles SET sale_price = 2 WHERE id = p; END $$;
SELECT some_importer(pg_temp.u(7));
SET app.writer = 'job:x'; UPDATE vehicles SET sale_price = 3 WHERE id = pg_temp.u(7); RESET app.writer;
CREATE FUNCTION public.some_screen(p uuid) RETURNS void LANGUAGE plpgsql AS $$ BEGIN UPDATE vehicles SET sale_price = 4 WHERE id = p; END $$;
SET test.uid = '30000000-0000-0000-0000-000000000001'; SELECT some_screen(pg_temp.u(7)); RESET test.uid;
SELECT pg_temp.ok('the writer is named', (SELECT array_agg(writer || ':' || offered_price || ':' || signed_in ORDER BY offered_price)
  FROM cited_sale_refusals WHERE vehicle_id = pg_temp.u(7) AND offered_price BETWEEN 2 AND 4) = ARRAY['some_importer:2:false', 'job:x:3:false', 'some_screen:4:true']);

-- A log that cannot be written never stops the write.
ALTER TABLE cited_sale_refusals ADD CONSTRAINT broken CHECK (offered_price <> 5);
UPDATE vehicles SET sale_price = 5, color = 'Blue' WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('the write lands without the log', pg_temp.car(7) = '9000|2024-01-05|sold' AND (SELECT color = 'Blue' FROM vehicles WHERE id = pg_temp.u(7)));

SELECT pg_temp.ok('it runs before every other sale trigger', (SELECT min(tgname) = 'trg_01_keep_cited_sale' FROM pg_trigger
  WHERE tgrelid = 'public.vehicles'::regclass AND NOT tgisinternal AND tgtype & 2 = 2));
SELECT pg_temp.ok('the log is closed to visitors', NOT has_table_privilege('anon', 'public.cited_sale_refusals', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.cited_sale_refusals', 'SELECT') AND has_table_privilege('service_role', 'public.cited_sale_refusals', 'SELECT'));
DO $$ DECLARE r record; BEGIN
  EXECUTE (SELECT count_sql FROM done_checks WHERE key = 'cited-sales-not-overwritten') INTO r;
  PERFORM pg_temp.ok('the daily count reads it', r.left_n = 7 AND r.of_n = 7);
END $$;

-- The last bid of a sold lot (20261231161900_bat_last_bid_on_sold_lot.sql).
CREATE FUNCTION pg_temp.bids(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', sale_price, high_bid) FROM vehicles WHERE id = pg_temp.u(n) $$;
CREATE FUNCTION pg_temp.sold(n integer, p_car_bid integer, p_reserve text, p_event_bid numeric, p_price numeric, p_raw jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO vehicles (id, sale_price, sale_date, sale_status, auction_outcome, reserve_status, high_bid, listing_url)
  VALUES (pg_temp.u(n), p_price, '2025-01-21', 'sold', 'sold', p_reserve, p_car_bid, 'https://bringatrailer.com/listing/bid-' || n);
  INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, winning_bid, raw_data, auction_end_date)
  VALUES (pg_temp.e(n), pg_temp.u(n), 'bat', 'https://bringatrailer.com/listing/bid-' || n, 'sold', p_event_bid, p_price, p_raw, '2025-01-21 20:37Z'); END $$;
SELECT pg_temp.sold(40, 8400, 'reserve_not_met', 10500, 10500, '{"reserve_result":{"amount":8400}}');
SELECT pg_temp.sold(41, 6000, 'reserve_met', 500000, 6000, '{}');
SELECT pg_temp.ok('before: a sale after the close raises the last bid to the price', pg_temp.bids(40) = '10500|10500');
SELECT pg_temp.ok('before: another lot''s bid lands on the car', pg_temp.bids(41) = '6000|500000');
\ir ../migrations/20261231161900_bat_last_bid_on_sold_lot.sql
\ir ../migrations/20261231161900_bat_last_bid_on_sold_lot.sql
SELECT pg_temp.sold(42, 8400, 'reserve_not_met', 10500, 10500, '{"reserve_result":{"amount":8400}}');
SELECT pg_temp.ok('a sale after the close keeps what the auction closed at', pg_temp.bids(42) = '10500|8400');
SELECT pg_temp.sold(43, NULL, 'reserve_not_met', 10500, 10500, '{"reserve_result":{"amount":8400}}');
SELECT pg_temp.ok('and fills it from the lot row when the car has none', pg_temp.bids(43) = '10500|8400');
SELECT pg_temp.sold(44, 8400, 'reserve_not_met', 10500, 10500, '{}');
SELECT pg_temp.ok('closing amount not on record: the car''s last bid stays', pg_temp.bids(44) = '10500|8400');
SELECT pg_temp.sold(45, 6000, 'reserve_met', 500000, 6000, '{}');
SELECT pg_temp.ok('another lot''s bid on the row never reaches the car', pg_temp.bids(45) = '6000|6000');
SELECT pg_temp.sold(46, 58000, 'reserve_met', 58000, 65500, '{}');
SELECT pg_temp.ok('an earlier lot''s bid is raised to the price of the lot that sold', pg_temp.bids(46) = '65500|65500');
INSERT INTO vehicles (id, sale_status, high_bid, listing_url) VALUES (pg_temp.u(47), 'ended', 350000, 'https://bringatrailer.com/listing/bid-47');
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, raw_data, auction_end_date)
  VALUES (pg_temp.e(47), pg_temp.u(47), 'bat', 'https://bringatrailer.com/listing/bid-47', 'reserve_not_met', 430000, '{}', '2025-01-21 20:37Z');
SELECT pg_temp.ok('an unsold lot still raises the last bid to its close', (SELECT high_bid = 430000 AND sale_price IS NULL FROM vehicles WHERE id = pg_temp.u(47)));
\ir ../rollbacks/20261231161900_bat_last_bid_on_sold_lot_down.sql
SELECT pg_temp.ok('its rollback is the body before it', pg_get_functiondef('public.project_bat_result_to_vehicle(uuid,boolean,text)'::regprocedure) NOT LIKE '%v_closed%');

\ir ../rollbacks/20261231134500_keep_cited_sale_down.sql
UPDATE vehicles SET sale_price = 6 WHERE id = pg_temp.u(7);
SELECT pg_temp.ok('the rollback opens it again and keeps the log', pg_temp.car(7) = '6|2024-01-05|sold' AND (SELECT count(*) > 0 FROM cited_sale_refusals));
\echo PASS keep_cited_sale
