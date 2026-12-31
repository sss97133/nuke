-- Contract of 20261231235700_sale_abroad_has_its_day, on an empty disposable database: a sale in another currency is found by the
-- house's own amount when it is asked for in dollars, every other answer stays, and the undo restores both readers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, sale_price integer, sale_price_currency text, sale_price_usd numeric);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  source_platform text, source_url text, event_status text, sold_at timestamptz, sold_at_precision text, final_price numeric, current_price numeric,
  currency_code text, duplicate_of_event_id uuid, identity_check text, source_suspect text[], sale_truth_role text, sale_outcome text,
  price_basis_conflict boolean, metadata jsonb, created_at timestamptz DEFAULT now());
GRANT USAGE ON SCHEMA public TO anon; GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;

-- The profile reader is a stand-in that holds production's text at the place the migration edits.
CREATE FUNCTION public.vehicle_sold_event_source(uuid, numeric) RETURNS jsonb LANGUAGE sql STABLE AS 'SELECT NULL::jsonb';
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $function$
BEGIN RETURN (
  SELECT jsonb_build_object('value', coalesce(p.sale_price_usd, p.sale_price),
           'source', CASE WHEN ev.s IS NOT NULL
                          THEN jsonb_build_object('kind', 'listing', 'url', ev.s->>'url', 'label', ev.s->>'label', 'method', 'sold',
                                 -- The selected sale and the vehicle summary can describe different lots.
                                 'eventDate', ev.s->'event_date')
                          ELSE '{"kind": "listing"}'::jsonb END)
  FROM public.vehicles p LEFT JOIN LATERAL (SELECT public.vehicle_sold_event_source(p.id, coalesce(p.sale_price_usd, p.sale_price)) AS s) ev ON true
  WHERE p.id = p_vehicle_id);
END $function$;
CREATE TEMP TABLE was_profile AS SELECT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) d;
-- The undo file holds production's text of the other reader from before the change.
DROP FUNCTION public.vehicle_sold_event_source(uuid, numeric);
\ir ../rollbacks/20261231235700_sale_abroad_has_its_day_down.sql
CREATE TEMP TABLE was AS SELECT pg_get_functiondef('public.vehicle_sold_event_source(uuid,numeric)'::regprocedure) d;

INSERT INTO public.vehicles VALUES
  ('00000000-0000-0000-0000-000000000001', 48000, 'GBP', 60954.85),   -- sold in pounds
  ('00000000-0000-0000-0000-000000000002', 60500, NULL, NULL),        -- sold in dollars
  ('00000000-0000-0000-0000-000000000003', 135000, 'GBP', 175902.47), -- the hammer and the price with the fee, both on file
  ('00000000-0000-0000-0000-000000000004', 50000, 'EUR', 55000),      -- the record says pounds, the car's row says euros
  ('00000000-0000-0000-0000-000000000005', 1235, 'EUR', 1400.10),     -- the house states cents
  ('00000000-0000-0000-0000-000000000006', 9000, 'CHF', 10000),       -- another sale of the car is on file with the same number in dollars
  ('00000000-0000-0000-0000-000000000007', 7000, 'GBP', 9070.61);     -- the record names no day of its own
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, event_status, sold_at, sold_at_precision, final_price, currency_code)
SELECT ('00000000-0000-0000-0000-00000000000' || k)::uuid, p, 'https://house.example/lot/' || n, 'sold', at::timestamptz, prec, price, ccy FROM (VALUES
  (1, 'collecting_cars', 1, '2026-12-14 05:57+00', NULL, 48000, 'GBP'),
  (2, 'mecum', 2, '2025-07-25 12:00+00', 'day', 60500, 'USD'),
  (3, 'bonhams', 3, '2022-04-10 12:00+00', 'day', 135000, 'GBP'), (3, 'bonhams', 4, '2022-04-10 13:00+00', 'day', 155250, 'GBP'),
  (4, 'bonhams', 5, '2022-04-10 12:00+00', 'day', 50000, 'GBP'),
  (5, 'bat', 6, '2026-06-10 21:26+00', 'day', 1234.50, 'eur'),
  (6, 'bonhams', 7, '2019-09-26 10:00+00', 'day', 9000, 'CHF'), (6, 'bat', 8, '2024-01-01 10:00+00', 'day', 10000, 'USD'),
  (7, 'broad_arrow', 9, '2025-11-01 00:00+00', 'auction_level', 7000, 'GBP')) t(k, p, n, at, prec, price, ccy);
CREATE FUNCTION public.head(k int) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT public.vehicle_profile_read(('00000000-0000-0000-0000-00000000000' || k)::uuid) $$;
CREATE TABLE public.before AS SELECT k, public.head(k) h FROM generate_series(1, 7) k;
GRANT SELECT ON public.before TO anon;
DO $$ BEGIN
  ASSERT (SELECT h->'source' FROM public.before WHERE k = 1) = '{"kind": "listing"}', 'before: a sale in pounds has no house and no day';
END $$;

\ir ../migrations/20261231235700_sale_abroad_has_its_day.sql
\ir ../migrations/20261231235700_sale_abroad_has_its_day.sql

SET ROLE anon;
DO $$ BEGIN
  ASSERT public.head(1) = '{"value": 60954.85, "source": {"kind": "listing", "method": "sold", "label": "Collecting Cars", "url": "https://house.example/lot/1",
    "eventDate": {"on": "2026-12-14", "precision": "unrecorded"}, "reported": {"amount": 48000, "currency": "GBP"}}}', 'a sale in pounds: ' || public.head(1);
  ASSERT public.head(2) = (SELECT h FROM public.before WHERE k = 2) AND NOT public.head(2)->'source' ? 'reported', 'a sale in dollars answers as before';
  ASSERT public.head(3)#>>'{source,url}' LIKE '%/3' AND public.head(3)#>'{source,reported,amount}' = '135000', 'the record of the price the car carries, not the one with the fee';
  ASSERT public.head(4) = (SELECT h FROM public.before WHERE k = 4), 'the same number in another currency is not this sale';
  ASSERT public.head(5)#>'{source,reported}' = '{"amount": 1234.50, "currency": "EUR"}', 'the house''s own amount, to the cent: ' || public.head(5);
  ASSERT public.head(6)#>>'{source,url}' LIKE '%/7', 'the converted sale goes before another sale of the same number in dollars';
  ASSERT public.head(7)#>'{source,eventDate}' = 'null' AND public.head(7)#>>'{source,label}' = 'Broad Arrow', 'a record without a day of its own is not dated';
  ASSERT NOT public.vehicle_sold_event_source('00000000-0000-0000-0000-000000000001', 48000) ? 'reported'
     AND public.vehicle_sold_event_source('00000000-0000-0000-0000-000000000001', 48000)->>'url' LIKE '%/1', 'asked with the house''s amount: the record, as before';
  ASSERT public.vehicle_sold_event_source('00000000-0000-0000-0000-000000000001', 60955) IS NULL, 'another amount finds nothing';
END $$;
RESET ROLE;
\ir ../rollbacks/20261231235700_sale_abroad_has_its_day_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_sold_event_source(uuid,numeric)'::regprocedure) = (SELECT d FROM was)
     AND pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) = (SELECT d FROM was_profile), 'undo restores both texts';
END $$;
