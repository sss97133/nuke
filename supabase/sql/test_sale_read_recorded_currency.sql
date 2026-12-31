-- Contract: vehicle_sale_read calls an amount USD when the vehicle row records its currency and the amount is its dollars.
-- Builds on the reader's own contract (its fixture and stubs), then applies 20261230235940 twice and undoes it.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
\ir test_vehicle_sale_read.sql
RESET ROLE;
ALTER TABLE public.vehicles ADD COLUMN sale_price integer, ADD COLUMN sale_price_currency text, ADD COLUMN sale_price_usd numeric;

CREATE TEMP TABLE was AS SELECT prosrc FROM pg_proc WHERE oid = 'public.vehicle_sale_read(uuid)'::regprocedure;
CREATE TEMP TABLE before AS SELECT v.id, public.vehicle_sale_read(v.id) AS r FROM public.vehicles v
  WHERE v.id IN ('aaaaaaaa-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000005');
\ir ../migrations/20261230235940_sale_read_recorded_currency.sql
\ir ../migrations/20261230235940_sale_read_recorded_currency.sql

DO $t$
DECLARE r jsonb; c record; k4 constant uuid := 'aaaaaaaa-0000-4000-8000-000000000004'; lone constant uuid := 'aaaaaaaa-0000-4000-8000-0000000000e1';
BEGIN
  -- no currency recorded: every answer stays as it was
  IF EXISTS (SELECT 1 FROM before b WHERE public.vehicle_sale_read(b.id) #- '{worth_now,as_of}' IS DISTINCT FROM b.r #- '{worth_now,as_of}') THEN
    RAISE EXCEPTION 'a car with no recorded currency changed'; END IF;

  FOR c IN SELECT * FROM (VALUES
    (47000, 'USD', NULL::numeric, true,  'dollars recorded'),
    (40000, 'EUR', 47000,         true,  'euros with their dollars'),
    (47000, 'EUR', NULL,          false, 'euros with no rate'),
    (47000, NULL,  NULL,          false, 'no currency'),
    (47000, ' ',   NULL,          false, 'blank currency'),
    (46000, 'USD', NULL,          false, 'dollars, but of another amount'),
    (40000, NULL,  47000,         false, 'dollars with no recorded currency')) x(p, cur, usd, known, what) LOOP
    UPDATE public.vehicles SET sale_price = c.p, sale_price_currency = c.cur, sale_price_usd = c.usd WHERE id = k4;
    SET LOCAL ROLE anon; r := public.vehicle_sale_read(k4); RESET ROLE;
    IF c.known IS DISTINCT FROM NOT (r->'unknowns' ? 'currency') OR c.known IS DISTINCT FROM (r #>> '{sale,currency}' IS NOT DISTINCT FROM 'USD')
       OR c.known IS DISTINCT FROM (jsonb_array_length(r->'rungs') > 0) THEN
      RAISE EXCEPTION '%: % / %', c.what, r->'sale', r->'unknowns'; END IF;
  END LOOP;

  -- a car in no family: the currency is known, and what is unknown is the family
  INSERT INTO public.vehicles (id, make, model, year, sale_price, sale_price_currency, sale_price_usd)
    VALUES (lone, 'Nomake', 'Nomodel', 1990, 26500, 'EUR', 28082.05);
  INSERT INTO public.test_price_facts (vehicle_id, sold_amount, sold_on, platform) VALUES (lone, 28082.05, '2026-01-30', 'collecting_cars');
  SET LOCAL ROLE anon; r := public.vehicle_sale_read(lone); RESET ROLE;
  IF r #>> '{sale,currency}' IS DISTINCT FROM 'USD' OR r #>> '{sale,price}' <> '28082.05' OR r->'unknowns' ? 'currency'
     OR NOT (r->'unknowns' ? 'family') OR r #>> '{verdict_then,label}' <> 'unknown' THEN
    RAISE EXCEPTION 'a car in no family: % / %', r->'sale', r->'unknowns'; END IF;
END
$t$;

\ir ../rollbacks/20261230235940_sale_read_recorded_currency_down.sql
\ir ../rollbacks/20261230235940_sale_read_recorded_currency_down.sql
DO $t$ BEGIN
  IF (SELECT prosrc FROM was) IS DISTINCT FROM (SELECT prosrc FROM pg_proc WHERE oid = 'public.vehicle_sale_read(uuid)'::regprocedure) THEN
    RAISE EXCEPTION 'the undo did not restore the reader'; END IF;
END $t$;
SELECT 'ok' AS sale_read_recorded_currency;
