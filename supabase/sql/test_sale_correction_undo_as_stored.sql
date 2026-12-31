-- Isolated PostgreSQL 17 contract for 20261231092500_sale_correction_undo_as_stored.sql. Synthetic vehicles only; never production.
-- scripts/ci/run-db-contracts.sh test_sale_correction_undo_as_stored.sql
-- Proves: a write keeps the columns it changes without an entry; its undo gives them back digit for digit, where converting
-- again would not; a car with no currency goes back to none; an open auction mark goes back; a car that moved since, a write
-- from before this file, a second undo and a half undo are refused and change nothing; rows without undo_of write as before.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
SET TimeZone = 'UTC';
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable test fixture
CREATE TABLE public.vehicles(
  id uuid PRIMARY KEY, sale_price integer, sale_status text, auction_outcome text, reserve_status text,
  high_bid integer, winning_bid integer, bat_sold_price numeric, sold_price integer, auction_status text,
  sale_date date, bat_sale_date date, auction_end_date text, bat_buyer text, bat_seller text, seller_name text,
  canonical_platform text, platform_source text, msrp numeric, msrp_source text, listing_kind text,
  year integer, make text, model text, bat_auction_url text, asking_price numeric, interior_color text, color text,
  provenance_metadata jsonb, discovery_url text, auction_source text, normalized_model text, normalized_series text,
  listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid, is_for_sale boolean, sale_price_currency text,
  sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date, sale_price_fx_source text, sale_price_fx_provider text);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, is_superseded boolean);
\ir helpers/sale_writers_live_20261224.sql
-- Two providers for one day; the preferred one is not the one the car was stored with.
CREATE OR REPLACE FUNCTION public.vehicle_sale_price_fx_usd_preferred(p_amount numeric, p_cur text, p_date date, p_provider text)
 RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS $$
  SELECT CASE WHEN p_cur = 'USD' THEN p_amount ELSE round(p_amount * r.rate, 2) END, CASE WHEN p_cur <> 'USD' THEN r.rate END,
         CASE WHEN p_cur <> 'USD' THEN p_date END, CASE WHEN p_cur <> 'USD' THEN r.p || ' ' || p_cur END, CASE WHEN p_cur <> 'USD' THEN r.p END
  FROM (VALUES ('boe', 1.5402), ('ecb', 1.5423)) r(p, rate) WHERE p_cur IS NOT NULL AND r.p = coalesce(p_provider, 'boe') $$;
\ir ../migrations/20261230235400_settled_lot_not_active.sql
\ir ../migrations/20261231001500_auction_status_correctable.sql
-- auction_event_result_car() as 20261231005330 defines it; the rest of that file needs the lots.
CREATE FUNCTION public.auction_event_result_car(v public.vehicles) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_build_object('auction_status', v.auction_status, 'sale_price_currency', v.sale_price_currency, 'sale_price_usd', v.sale_price_usd,
    'sale_price_fx_rate', v.sale_price_fx_rate, 'sale_price_fx_date', v.sale_price_fx_date, 'sale_price_fx_source', v.sale_price_fx_source,
    'sale_price_fx_provider', v.sale_price_fx_provider) $$;
CREATE TABLE public.body AS SELECT pg_get_functiondef('public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure) AS def;

CREATE FUNCTION public.car(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- 1: pounds with a rate no provider gives today. 2: no currency on record. 3: an open mark past its close. 4: moves after the
-- write. 5: written before this file. 6: corrected twice. 7: half an undo. 8: a stored currency no provider has a rate for.
INSERT INTO public.vehicles (id, sale_price, sale_status, sale_date, sale_price_currency, sale_price_usd, sale_price_fx_rate, sale_price_fx_date,
    sale_price_fx_source, sale_price_fx_provider, high_bid, auction_status, auction_end_date)
SELECT public.car(n), CASE WHEN n <> 3 THEN 105000 END, CASE WHEN n = 3 THEN 'active' ELSE 'sold' END, '2015-09-12', CASE WHEN n NOT IN (2, 3) THEN 'GBP' END,
    CASE WHEN n NOT IN (2, 3) THEN 161940.87 END, CASE WHEN n NOT IN (2, 3) THEN 1.5422940049 END, CASE WHEN n NOT IN (2, 3) THEN date '2015-09-11' END,
    CASE WHEN n NOT IN (2, 3) THEN 'kept rate' END, CASE WHEN n NOT IN (2, 3) THEN 'ecb' END, 90000, CASE WHEN n = 3 THEN 'active' END, '2015-09-12'
FROM generate_series(1, 8) n;
CREATE TABLE public.start AS SELECT * FROM public.vehicles;
CREATE FUNCTION public.fix(n int, c jsonb, extra jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', public.car(n), 'fx_rerate', true,
    'source', '{"type":"auction_page","ref":"page/1","run_id":"contract"}'::jsonb, 'corrections', c) || extra), 'contract', 'the page states it') $$;
CREATE FUNCTION public.facts(v public.vehicles) RETURNS jsonb LANGUAGE sql AS $$ SELECT to_jsonb(v) - 'provenance_metadata' $$;
CREATE FUNCTION public.at(n int, last boolean DEFAULT true) RETURNS timestamptz LANGUAGE sql AS $$
  SELECT CASE WHEN last THEN max((c ->> 'asserted_at')::timestamptz) ELSE min((c ->> 'asserted_at')::timestamptz) END
  FROM public.vehicles v, jsonb_array_elements(v.provenance_metadata -> 'sale_provenance_corrections') c WHERE v.id = public.car(n) $$;
CREATE FUNCTION public.refused(q text, why text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE was text := (SELECT jsonb_agg(to_jsonb(v) ORDER BY id)::text FROM public.vehicles v); said text;
BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN raise_exception THEN said := SQLERRM; END;
  IF said IS NULL OR said !~ why THEN RAISE EXCEPTION 'want a refusal like "%", got: %', why, coalesce(said, 'none'); END IF;
  IF was IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(v) ORDER BY id)::text FROM public.vehicles v) THEN RAISE EXCEPTION 'a refusal changed a car'; END IF;
END $$;

SELECT public.fix(5, '{"sale_price":{"value":100000,"expected":105000}}');
\ir ../migrations/20261231092500_sale_correction_undo_as_stored.sql
\ir ../migrations/20261231092500_sale_correction_undo_as_stored.sql

SELECT public.fix(1, '{"sale_price":{"value":100000,"expected":105000},"high_bid":{"value":95000,"expected":90000}}');
SELECT public.fix(2, '{"sale_price_currency":{"value":"GBP","expected":null}}');
SELECT public.fix(3, '{"sale_status":{"value":"sold","expected":"active"},"sale_price":{"value":105000,"expected":null}}');
SELECT public.fix(n, '{"sale_price":{"value":100000,"expected":105000}}') FROM unnest(ARRAY[4, 6, 7]) n;
SELECT public.fix(6, '{"sale_price":{"value":99000,"expected":100000}}');
UPDATE public.vehicles SET sale_price_usd = 1 WHERE id = public.car(4);
DO $$
DECLARE v public.vehicles; e jsonb;
BEGIN
  SELECT * INTO v FROM public.vehicles WHERE id = public.car(1); e := v.provenance_metadata #> '{sale_provenance_corrections,0}';
  IF (v.sale_price, v.high_bid, v.sale_price_usd, v.sale_price_fx_provider) IS DISTINCT FROM (100000, 95000, 154020.00, 'boe') THEN RAISE EXCEPTION 'the write itself: %', v; END IF;
  IF e #>> '{car_before,sale_price_usd}' <> '161940.87' OR e #>> '{car_before,sale_price_fx_rate}' <> '1.5422940049' OR (e #>> '{dollars_after,sale_price_usd}')::numeric <> 154020
     OR v.provenance_metadata #> '{sale_provenance_corrections,1}' ? 'car_before' THEN RAISE EXCEPTION 'the audit entry: %', v.provenance_metadata; END IF;
  IF (SELECT auction_status FROM public.vehicles WHERE id = public.car(3)) <> 'ended' THEN RAISE EXCEPTION 'car 3 must start from an ended mark'; END IF;
END $$;

SELECT public.undo_vehicle_sale_correction(public.car(n), public.at(n), 'contract', 'undo it') FROM unnest(ARRAY[1, 2, 3]) n;
DO $$ DECLARE bad record; BEGIN
  SELECT s.id, public.facts(v) AS got, to_jsonb(s) - 'provenance_metadata' AS want INTO bad FROM public.start s JOIN public.vehicles v USING (id)
   WHERE s.id IN (public.car(1), public.car(2), public.car(3)) AND public.facts(v) IS DISTINCT FROM to_jsonb(s) - 'provenance_metadata';
  IF FOUND THEN RAISE EXCEPTION E'not as stored\n got %\nwant %', bad.got, bad.want; END IF;
  IF (SELECT jsonb_array_length(provenance_metadata -> 'sale_provenance_corrections') FROM public.vehicles WHERE id = public.car(1)) <> 4 THEN
    RAISE EXCEPTION 'the correction and its undo both stay on record'; END IF;
END $$;
-- The undo is a write like any other: undoing it lands the correction again.
SELECT public.undo_vehicle_sale_correction(public.car(1), public.at(1), 'contract', 'redo it');
DO $$ BEGIN
  IF (SELECT (sale_price, high_bid, sale_price_usd, sale_price_fx_provider) FROM public.vehicles WHERE id = public.car(1))
     IS DISTINCT FROM (100000, 95000, 154020.00, 'boe'::text) THEN RAISE EXCEPTION 'redo'; END IF;
END $$;

SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(1), public.at(1, false), %L, %L)', 'contract', 'again'), 'corrected again since: .*sale_price');
SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(4), public.at(4), %L, %L)', 'contract', 'moved'), 'changed since: sale_price_usd');
SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(5), public.at(5), %L, %L)', 'contract', 'older'), 'did not keep the stored dollars');
SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(6), public.at(6, false), %L, %L)', 'contract', 'first of two'), 'corrected again since: sale_price');
SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(8), now(), %L, %L)', 'contract', 'never'), 'has no correction asserted at');
SELECT public.refused(format('SELECT public.undo_vehicle_sale_correction(public.car(7), public.at(7), %L, %L)', 'contract', ''), 'who undoes it and why');
SELECT public.refused($q$SELECT public.fix(7, '{"sale_price":{"value":104000}}', jsonb_build_object('undo_of', public.at(7)))$q$, 'does not go back whole');
SELECT public.refused($q$SELECT public.fix(7, '{"high_bid":{"value":1}}', jsonb_build_object('undo_of', public.at(7)))$q$, 'does not go back whole');
SELECT public.refused($q$SELECT public.fix(5, '{"sale_price":{"value":105000}}', jsonb_build_object('undo_of', public.at(5)))$q$, 'keeps no car_before');
-- Undoing the second of two gives back the first.
SELECT public.undo_vehicle_sale_correction(public.car(6), public.at(6), 'contract', 'second of two');
DO $$ BEGIN
  IF (SELECT (sale_price, sale_price_usd) FROM public.vehicles WHERE id = public.car(6)) IS DISTINCT FROM (100000, 154020.00) THEN RAISE EXCEPTION 'car 6'; END IF;
  IF has_function_privilege('anon', 'public.undo_vehicle_sale_correction(uuid,timestamptz,text,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.undo_vehicle_sale_correction(uuid,timestamptz,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'only the service may undo'; END IF;
END $$;

\ir ../rollbacks/20261231092500_sale_correction_undo_as_stored_down.sql
\ir ../rollbacks/20261231092500_sale_correction_undo_as_stored_down.sql
DO $$ BEGIN
  IF pg_get_functiondef('public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure) IS DISTINCT FROM (SELECT def FROM public.body) THEN
    RAISE EXCEPTION 'the undo of this file left the writer changed'; END IF;
  IF to_regprocedure('public.undo_vehicle_sale_correction(uuid,timestamptz,text,text)') IS NOT NULL THEN RAISE EXCEPTION 'the undo function stayed'; END IF;
END $$;
SELECT 'sale_correction_undo_as_stored contract passed' AS result;
