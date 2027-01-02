-- Contract for 20261231061300_label_vehicle_sales_retries_held_rate.sql. Synthetic rows in an empty disposable database only.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below never reach production.
-- Runs over the real correction writer (the settled-lot contract's fixture) and the real currency guard. Proves: a sale held for
-- want of a rate lands once a rate exists, cited to its event; one with no rate, another amount, another day, no sold status or
-- a sale that arrived meanwhile is left; a second run changes nothing; the undo gives back production's body.
\set ON_ERROR_STOP on
\ir test_settled_lot_not_active.sql
RESET ROLE;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
ALTER TABLE public.vehicles ADD COLUMN deleted_at timestamptz,
  ADD CONSTRAINT vehicles_sale_price_usd_required CHECK (sale_price IS NULL OR sale_price_currency IS NULL OR sale_price_currency = 'USD'
    OR (sale_price_usd IS NOT NULL AND sale_price_fx_rate IS NOT NULL AND sale_price_fx_date IS NOT NULL AND sale_price_fx_source IS NOT NULL)) NOT VALID;
ALTER TABLE public.vehicle_events ADD COLUMN source_platform text, ADD COLUMN source_url text, ADD COLUMN duplicate_of_event_id uuid,
  ADD COLUMN fx_to_usd numeric, ADD COLUMN fx_to_usd_source text, ADD COLUMN sale_outcome text;
CREATE TABLE public.backup_currency_fx_v2_20261023 (tbl text, id uuid, row_data jsonb, batch_id text, backed_up_at timestamptz);
CREATE TABLE public.fx_rates (rate_date date, base_currency text, quote_currency text, rate numeric, source text, source_url text, provider text);
CREATE FUNCTION public.fx_provider_rank(p_currency text, p_provider text) RETURNS int LANGUAGE sql IMMUTABLE AS 'SELECT 1';
-- The body of 20261026080000, verbatim, and its provider overload when no provider is recorded.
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
CREATE OR REPLACE FUNCTION public.vehicle_sale_price_fx_usd_preferred(numeric, text, date, text)
RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS
$$ SELECT * FROM public.vehicle_sale_price_fx_usd_preferred($1, $2, $3) $$;
\ir ../migrations/20261230235910_sale_currency_guard_converts.sql

CREATE FUNCTION pg_temp.car(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT ('cccccccc-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.says(n int) RETURNS text LANGUAGE sql AS $$ SELECT concat_ws('|', coalesce(sale_price::text, '-'), coalesce(sale_price_currency, '-'),
  coalesce(sale_price_usd::text, '-'), coalesce(sale_date::text, '-'), CASE WHEN sale_price_fx_source LIKE 'currency_guard:%' THEN 'held' END) FROM public.vehicles WHERE id = pg_temp.car(n) $$;
CREATE FUNCTION pg_temp.eq(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION '%: got %, want %', label, got, want; END IF; RAISE NOTICE 'PASS %', label; END $$;

-- no rate is held for any currency: each car's sale is written as a writer writes it, and the guard holds it
INSERT INTO public.vehicles (id, sale_status) SELECT pg_temp.car(n), 'sold' FROM generate_series(1, 7) n;
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url, event_status, sale_outcome, final_price, currency_code, sold_at)
  SELECT gen_random_uuid(), pg_temp.car(n), 'house', 'https://example.org/lot/' || n, 'sold', 'sold', 72000, CASE n WHEN 2 THEN 'JPY' ELSE 'NZD' END, '2026-12-20 18:00Z' FROM generate_series(1, 7) n;
UPDATE public.vehicles SET sale_price = 72000, sale_date = '2026-12-20' WHERE id IN (SELECT pg_temp.car(n) FROM generate_series(1, 7) n);
SELECT pg_temp.eq('held ' || n, pg_temp.says(n), '-|-|-|2026-12-20|held') FROM generate_series(1, 7) n;
UPDATE public.vehicle_events SET final_price = 71000 WHERE vehicle_id = pg_temp.car(3);              -- the event was corrected since
UPDATE public.vehicles SET sale_date = '2026-12-24' WHERE id = pg_temp.car(4);                       -- the car holds another day
UPDATE public.vehicles SET sale_status = 'not_sold' WHERE id = pg_temp.car(5);                       -- the sale fell through
UPDATE public.vehicles SET sale_price = 50000, sale_date = '2026-12-28' WHERE id = pg_temp.car(6);   -- a later dollar sale arrived
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.car(7);

\ir ../migrations/20261231061300_label_vehicle_sales_retries_held_rate.sql
\ir ../migrations/20261231061300_label_vehicle_sales_retries_held_rate.sql
SELECT pg_temp.eq('no rate, nothing retried', public.fx_label_vehicle_sales() ->> 'held_sales_retried', '0');
INSERT INTO public.fx_rates VALUES ('2026-12-18', 'NZD', 'USD', 0.6, 'ECB', 'https://example.org/ecb', 'ecb');
SELECT pg_temp.eq('one retried', public.fx_label_vehicle_sales() ->> 'held_sales_retried', '1');
SELECT pg_temp.eq('landed with dollars', pg_temp.says(1), '72000|NZD|43200.00|2026-12-20');
SELECT pg_temp.eq('cited to its event', (SELECT v.provenance_metadata::text ~ 'example.org/lot/1' FROM public.vehicles v WHERE id = pg_temp.car(1))::text, 'true');
SELECT pg_temp.eq('left alone ' || n, pg_temp.says(n), want) FROM (VALUES (2, '-|-|-|2026-12-20|held'), (3, '-|-|-|2026-12-20|held'),
  (4, '-|-|-|2026-12-24|held'), (5, '-|-|-|2026-12-20|held'), (7, '-|-|-|2026-12-20|held')) x(n, want);
SELECT pg_temp.eq('the later sale stands', split_part(pg_temp.says(6), '|', 1), '50000');
SELECT pg_temp.eq('a second run does nothing', public.fx_label_vehicle_sales() ->> 'held_sales_retried', '0');
SELECT pg_temp.eq('grants', has_function_privilege('anon', 'public.fx_label_vehicle_sales(integer)', 'EXECUTE')::text, 'false');
\ir ../rollbacks/20261231061300_label_vehicle_sales_retries_held_rate_down.sql
SELECT pg_temp.eq('undo', (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.fx_label_vehicle_sales(integer)'::regprocedure), 'a9c992991da73ab221bd08c996eaf17a');
SELECT 'ok' AS label_vehicle_sales_retries_held_rate;
