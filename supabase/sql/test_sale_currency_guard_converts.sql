-- Contract for 20261230235910_sale_currency_guard_converts.sql. Synthetic rows in an empty disposable database only.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below never reach production.
-- Proves: a sale written without a currency on a car whose event is EUR lands in EUR with dollars beside it (before, the
-- check refused the row); with no rate the row still lands, without the amount; dollar sales, supplied conversions,
-- contradictions and stored rows behave as before.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles: disposable fixture with the columns the guard touches
-- guardrail-allow(center-key-fk): vehicle_events: disposable fixture with the columns the guard touches
CREATE TABLE public.vehicles (id int PRIMARY KEY, sale_price integer, sale_date date, sale_status text, color text,
  sale_price_currency text, sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date,
  sale_price_fx_source text, sale_price_fx_provider text,
  -- both checks as 20261025231000 and 20261026100000 write them
  CONSTRAINT vehicles_sale_price_usd_required CHECK (sale_price IS NULL OR sale_price_currency IS NULL OR sale_price_currency = 'USD'
    OR (sale_price_usd IS NOT NULL AND sale_price_fx_rate IS NOT NULL AND sale_price_fx_date IS NOT NULL AND sale_price_fx_source IS NOT NULL)),
  CONSTRAINT vehicles_sale_price_fx_consistent CHECK (sale_price_currency IS NULL OR upper(sale_price_currency) = 'USD' OR sale_price_fx_rate IS NULL
    OR (sale_price IS NOT NULL AND sale_date IS NOT NULL AND sale_price_usd = round(sale_price::numeric * sale_price_fx_rate, 2)
        AND sale_price_fx_date BETWEEN sale_date - 7 AND sale_date)));
CREATE TABLE public.vehicle_events (id int GENERATED ALWAYS AS IDENTITY, vehicle_id int, final_price numeric, hammer_price numeric,
  sold_at timestamptz, ended_at timestamptz, currency_code text);
CREATE TABLE public.fx_rates (rate_date date, base_currency text, quote_currency text, rate numeric, source text, source_url text, provider text);
INSERT INTO public.fx_rates VALUES ('2026-12-18', 'EUR', 'USD', 1.17, 'ECB', 'https://example.org/ecb', 'ecb'),
                                   ('2025-06-02', 'EUR', 'USD', 1.14, 'ECB', 'https://example.org/ecb', 'ecb');
CREATE FUNCTION public.fx_provider_rank(p_currency text, p_provider text) RETURNS int LANGUAGE sql IMMUTABLE AS 'SELECT 1';
-- The body of 20261026080000, verbatim.
create or replace function public.vehicle_sale_price_fx_usd_preferred(p_amount numeric, p_currency text, p_sale_date date)
 RETURNS TABLE(amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text)
 LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_fx fx_rates%ROWTYPE;
BEGIN
  IF p_amount IS NULL OR p_currency IS NULL OR upper(p_currency) = 'USD' THEN
    RETURN QUERY SELECT NULL::numeric, NULL::numeric, NULL::date, NULL::text, NULL::text;
    RETURN;
  END IF;
  IF p_sale_date IS NULL THEN
    RAISE EXCEPTION 'vehicle_sale_price_fx_usd: % % has no sale_date to convert at', p_amount, p_currency;
  END IF;
  SELECT * INTO v_fx FROM fx_rates f
  WHERE f.base_currency = upper(p_currency) AND f.quote_currency = 'USD'
    AND f.rate_date <= p_sale_date AND f.rate_date >= p_sale_date - 7
  ORDER BY fx_provider_rank(f.base_currency, f.provider), f.rate_date DESC LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'vehicle_sale_price_fx_usd: no % -> USD rate in fx_rates within 7 days before %', upper(p_currency), p_sale_date;
  END IF;
  RETURN QUERY SELECT round(p_amount * v_fx.rate, 2), v_fx.rate, v_fx.rate_date,
    v_fx.source || COALESCE(' (' || v_fx.source_url || ')', ''), v_fx.provider;
END;
$function$;
CREATE FUNCTION pg_temp.car(p int) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', coalesce(sale_price::text, '-'), coalesce(sale_price_currency, '-'), coalesce(sale_price_usd::text, '-'),
    coalesce(sale_date::text, '-'), coalesce(sale_status, '-')) FROM public.vehicles WHERE id = p $$;
CREATE FUNCTION pg_temp.eq(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION '%: got %, want %', label, got, want; END IF; RAISE NOTICE 'PASS %', label; END $$;

\ir ../migrations/20261026002000_vehicles_sale_currency_guard.sql
INSERT INTO public.vehicles (id) SELECT generate_series(1, 20);
INSERT INTO public.vehicle_events (vehicle_id, final_price, hammer_price, sold_at, currency_code) VALUES
  (1, 72000, NULL, '2026-12-20 18:00+00', 'EUR'), (2, 72000, NULL, '2026-12-20 18:00+00', 'EUR'), (3, 17500, NULL, '2026-12-20 18:00+00', 'USD'),
  (4, 50000, NULL, '2026-12-20 18:00+00', 'GBP'), (5, 50000, NULL, '2026-12-20 18:00+00', 'GBP'), (6, 72000, NULL, '2026-12-20 18:00+00', 'EUR'),
  (6, 90000, NULL, '2026-12-25 18:00+00', 'USD'), (7, 72000, 65000, '2026-12-20 18:00+00', 'EUR'), (8, 72000, NULL, '2026-12-20 18:00+00', 'EUR'),
  (8, 72000, NULL, '2026-12-20 18:00+00', NULL), (9, 72000, NULL, '2026-12-20 18:00+00', 'EUR'), (30, 72000, NULL, '2026-12-20 18:00+00', 'EUR');
UPDATE public.vehicles SET sale_price = 40000, sale_date = '2024-01-05', sale_status = 'sold' WHERE id = 5;
-- a stored row that shows euros as dollars today: written before its event had a label
UPDATE public.vehicle_events SET currency_code = NULL WHERE vehicle_id = 9;
UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 9;
UPDATE public.vehicle_events SET currency_code = 'EUR' WHERE vehicle_id = 9;

-- The defect: a writer that states no currency is refused outright.
DO $$ BEGIN
  UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 1;
  RAISE EXCEPTION 'expected today''s guard to refuse the sale';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS before: the sale is refused (%)', SQLERRM; END $$;

SELECT md5(pg_get_functiondef('public.vehicles_sale_currency_guard()'::regprocedure)) AS old_def \gset
\ir ../migrations/20261230235910_sale_currency_guard_converts.sql
\ir ../migrations/20261230235910_sale_currency_guard_converts.sql

UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 1;
SELECT pg_temp.eq('no currency stated: EUR with dollars', pg_temp.car(1), '72000|EUR|84240.00|2026-12-20|sold');
SELECT pg_temp.eq('the conversion is cited', (SELECT concat_ws('|', sale_price_fx_rate, sale_price_fx_date, sale_price_fx_source, sale_price_fx_provider) FROM public.vehicles WHERE id = 1),
  '1.17|2026-12-18|ECB (https://example.org/ecb)|ecb');
UPDATE public.vehicles SET sale_price = 72000, sale_status = 'sold' WHERE id = 2;
SELECT pg_temp.eq('no day stated: the event''s day', pg_temp.car(2), '72000|EUR|84240.00|2026-12-20|sold');
INSERT INTO public.vehicles (id, sale_price, sale_status) VALUES (30, 72000, 'sold');
SELECT pg_temp.eq('on insert', pg_temp.car(30), '72000|EUR|84240.00|2026-12-20|sold');
UPDATE public.vehicles SET sale_price = 17500, sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 3;
SELECT pg_temp.eq('a dollar sale is written as before', pg_temp.car(3), '17500|-|-|2026-12-20|sold');

UPDATE public.vehicles SET sale_price = 50000, sale_date = '2026-12-20', sale_status = 'sold', color = 'red' WHERE id = 4;
SELECT pg_temp.eq('no rate: the row lands without the amount', pg_temp.car(4), '-|-|-|2026-12-20|sold');
SELECT pg_temp.eq('no rate: the gap is named', (SELECT color || '|' || sale_price_fx_source FROM public.vehicles WHERE id = 4),
  'red|currency_guard: GBP 50000 not written, no dollar rate for its day');
UPDATE public.vehicles SET sale_price = 50000, sale_date = '2026-12-20', color = 'red' WHERE id = 5;
SELECT pg_temp.eq('no rate over an earlier sale: that sale stays whole', pg_temp.car(5), '40000|-|-|2024-01-05|sold');
INSERT INTO public.fx_rates VALUES ('2026-12-18', 'GBP', 'USD', 1.33, 'BoE', 'https://example.org/boe', 'boe');
UPDATE public.vehicles SET sale_price = 50000, sale_date = '2026-12-20' WHERE id = 4;
SELECT pg_temp.eq('the next write after the rate lands completes it', pg_temp.car(4), '50000|GBP|66500.00|2026-12-20|sold');

UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 6;
UPDATE public.vehicles SET sale_price = 90000, sale_date = '2026-12-25' WHERE id = 6;
SELECT pg_temp.eq('a later dollar sale drops the euro label and its dollars', pg_temp.car(6), '90000|-|-|2026-12-25|sold');
UPDATE public.vehicles SET sale_price = 65000, sale_date = '2026-12-20' WHERE id = 7;
UPDATE public.vehicles SET sale_price = 72000 WHERE id = 7;
SELECT pg_temp.eq('hammer replaced by the total: dollars follow the amount', pg_temp.car(7), '72000|EUR|84240.00|2026-12-20|-');
UPDATE public.vehicles SET sale_price = 71000 WHERE id = 7;
SELECT pg_temp.eq('an amount no event states, same day: label kept, dollars follow', pg_temp.car(7), '71000|EUR|83070.00|2026-12-20|-');
UPDATE public.vehicles SET sale_price = 30000, sale_date = '2027-03-01' WHERE id = 7;
SELECT pg_temp.eq('an amount no event states, another day: the old label goes', pg_temp.car(7), '30000|-|-|2027-03-01|-');
UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20' WHERE id = 8;
SELECT pg_temp.eq('a labelled and an unlabelled event: left alone, as before', pg_temp.car(8), '72000|-|-|2026-12-20|-');
UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20', color = 'blue' WHERE id = 9;
SELECT pg_temp.eq('a stored row written again unchanged is not touched', pg_temp.car(9), '72000|-|-|2026-12-20|sold');
UPDATE public.vehicles SET sale_date = '2025-06-04' WHERE id = 1;
SELECT pg_temp.eq('the day moves alone: the rate of the new day', pg_temp.car(1), '72000|EUR|82080.00|2025-06-04|sold');

-- ALLOW_RAW_TESTIMONY_WRITE: synthetic row, disposable database only.
-- The order a BaT euro lot really takes: the page read labels the open lot, the stream closes it with no amount (its reader
-- knows only dollar amounts), the page read writes the car before the event has the amount, then the event.
INSERT INTO public.vehicle_events (vehicle_id, ended_at, currency_code) VALUES (12, '2026-12-20 18:00+00', 'EUR');
UPDATE public.vehicle_events SET sold_at = ended_at, final_price = NULL WHERE vehicle_id = 12;
UPDATE public.vehicles SET sale_price = 10000, sale_price_currency = 'EUR', sale_date = '2026-12-20', sale_status = 'sold' WHERE id = 12;
UPDATE public.vehicle_events SET final_price = 10000 WHERE vehicle_id = 12;
UPDATE public.vehicles SET sale_price = 10000, sale_date = '2026-12-20' WHERE id = 12;
SELECT pg_temp.eq('label, close without an amount, read again: one sale in EUR with dollars', pg_temp.car(12), '10000|EUR|11700.00|2026-12-20|sold');

-- A writer's own conversion stands; a contradiction is still refused.
UPDATE public.vehicles SET sale_price = 10000, sale_price_currency = 'EUR', sale_date = '2026-12-20', sale_price_usd = 11800.00, sale_price_fx_rate = 1.18,
  sale_price_fx_date = '2026-12-19', sale_price_fx_source = 'another provider' WHERE id = 10;
SELECT pg_temp.eq('a supplied conversion stands', pg_temp.car(10), '10000|EUR|11800.00|2026-12-20|-');
UPDATE public.vehicles SET sale_price = 10000, sale_price_currency = 'EUR', sale_date = '2026-12-20' WHERE id = 11;
SELECT pg_temp.eq('a stated currency alone is converted', pg_temp.car(11), '10000|EUR|11700.00|2026-12-20|-');
DO $$ BEGIN
  UPDATE public.vehicles SET sale_price = 72000, sale_price_currency = 'USD', sale_date = '2026-12-20' WHERE id = 2;
  RAISE EXCEPTION 'expected the contradiction to be refused';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS a contradiction is refused (%)', SQLERRM; END $$;

DO $$ BEGIN
  UPDATE public.vehicles SET sale_price = 17500, sale_price_currency = 'EUR', sale_date = '2026-12-21' WHERE id = 3;
  RAISE EXCEPTION 'expected the contradiction to be refused';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS a contradiction is refused, euros over a dollar event (%)', SQLERRM; END $$;

\ir ../rollbacks/20261230235910_sale_currency_guard_converts_down.sql
\ir ../rollbacks/20261230235910_sale_currency_guard_converts_down.sql
DO $$ BEGIN
  UPDATE public.vehicles SET sale_price = 72000, sale_price_currency = NULL, sale_price_usd = NULL, sale_price_fx_rate = NULL,
    sale_price_fx_date = NULL, sale_price_fx_source = NULL, sale_date = '2026-12-20' WHERE id = 1;
  RAISE EXCEPTION 'expected the undo to refuse again';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS undo: refused as before'; END $$;
SELECT pg_temp.eq('undo: the guard is the one before', md5(pg_get_functiondef('public.vehicles_sale_currency_guard()'::regprocedure)), :'old_def');
SELECT 'ok' AS sale_currency_guard_converts;
