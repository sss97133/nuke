-- Contract: the cars behind a results day (20261230171500, 20261230191500, 20261231060500). Run in a fresh database. Dates count from today in California.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY, canonical_name text, display_name text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, title text, canonical_make_id uuid, primary_image_url text, reserve_status text,
  is_public boolean, deleted_at timestamptz, listing_kind text, origin_metadata jsonb);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source text, auction_end_date timestamptz, outcome text,
  high_bid numeric, winning_bid numeric, currency_code text, duplicate_of uuid);
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
-- the nightly folds the map keys come from, and the day's rate (a currency without one has no rate)
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, make text, family_id uuid, family text, year_start int, year_end int, vehicles int);
CREATE TABLE public.mv_family_market (brand text, family_key text, model_key text, family text);
CREATE FUNCTION public.fx_to_usd(p_amount numeric, p_currency text, p_on date) RETURNS numeric LANGUAGE sql STABLE AS
$$ SELECT p_amount * CASE WHEN p_currency = 'GBP' AND p_on = (now() AT TIME ZONE 'America/Los_Angeles')::date THEN 1.25 END $$;
\ir ../migrations/20261230171500_market_day_cars.sql
\ir ../migrations/20261230191500_market_day_cars_make_as_written.sql
\ir ../migrations/20261231060500_market_day_cars_map_keys.sql

-- noon in California, n days from today
CREATE FUNCTION pg_temp.noon(n int) RETURNS timestamptz LANGUAGE sql AS
$$ SELECT ((now() AT TIME ZONE 'America/Los_Angeles')::date + n + time '12:00') AT TIME ZONE 'America/Los_Angeles' $$;
CREATE FUNCTION pg_temp.lot(k text, outcome text, at timestamptz, high numeric, won numeric DEFAULT NULL, reserve text DEFAULT NULL, pub boolean DEFAULT true) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles VALUES (md5(k)::uuid, 1967, 'shelby', k, 'A title', '00000000-0000-0000-0000-000000000001', 'https://example.com/' || k || '.jpg', reserve, pub);
  INSERT INTO public.auction_events (vehicle_id, source, auction_end_date, outcome, high_bid, winning_bid) VALUES (md5(k)::uuid, 'bat', at, outcome, high, won) $$;
INSERT INTO public.canonical_makes VALUES ('00000000-0000-0000-0000-000000000001', 'SHELBY', 'Shelby');
SELECT pg_temp.lot('sold', 'sold', pg_temp.noon(0), 90, 100);
SELECT pg_temp.lot('unmet', 'reserve_not_met', pg_temp.noon(0) + interval '1 minute', 80);
SELECT pg_temp.lot('free', 'sold', pg_temp.noon(0) + interval '2 minutes', 70, 70, 'no_reserve');
SELECT pg_temp.lot('open', 'live', pg_temp.noon(0) + interval '3 minutes', 60);
SELECT pg_temp.lot('openfree', 'live', pg_temp.noon(0) + interval '4 minutes', 0, NULL, 'no_reserve');
SELECT pg_temp.lot('noprice', 'sold', pg_temp.noon(0) + interval '5 minutes', 50);
SELECT pg_temp.lot('private', 'sold', pg_temp.noon(0), 90, 100, NULL, false);
SELECT pg_temp.lot('cancelled', 'cancelled', pg_temp.noon(0), 90);
SELECT pg_temp.lot('tomorrow', 'live', pg_temp.noon(1), 90);
SELECT pg_temp.lot('before', 'sold', pg_temp.noon(-1), 40, 45);
SELECT pg_temp.lot('gone', 'sold', pg_temp.noon(0), 90, 100);
UPDATE public.vehicles SET deleted_at = now() WHERE model = 'gone';
SELECT pg_temp.lot('sign', 'sold', pg_temp.noon(0), 90, 100);
UPDATE public.vehicles SET listing_kind = 'non_vehicle_item' WHERE model = 'sign';
SELECT pg_temp.lot('wheels', 'sold', pg_temp.noon(0), 90, 100);
UPDATE public.vehicles SET make = 'Parts And Automobilia', canonical_make_id = NULL WHERE model = 'wheels';
SELECT pg_temp.lot('twin', 'sold', pg_temp.noon(0), 90, 100);
UPDATE public.auction_events SET duplicate_of = gen_random_uuid() WHERE vehicle_id = md5('twin')::uuid;
SELECT pg_temp.lot('pounds', 'sold', pg_temp.noon(0) + interval '6 minutes', 30, 35);
UPDATE public.vehicles SET origin_metadata = '{"currency":"gbp"}', model = NULL, primary_image_url = NULL WHERE model = 'pounds';

-- Names of the map. "free" is held under the make as written, "sold" under both, and the make as shown wins. "unmet" is a family the map
-- has no box for. "open" is a family that ended long before the car's year.
INSERT INTO public.mv_model_family_names VALUES
  ('shelby', 'sold', 'SHELBY', md5('gt350')::uuid, 'GT350', 1965, 1970, 9),
  ('ford', 'sold', 'Shelby', md5('wrong')::uuid, 'Wrong', NULL, NULL, 99),
  ('carroll shelby', 'free', 'Shelby', md5('gt500')::uuid, 'GT500', 1968, 1970, 5),
  ('shelby', 'unmet', 'SHELBY', md5('nobox')::uuid, 'No box', NULL, NULL, 5),
  ('shelby', 'open', 'SHELBY', md5('early')::uuid, 'Early', 1950, 1965, 5);
INSERT INTO public.mv_family_market VALUES
  ('Shelby', md5('gt350')::uuid::text, 'a', NULL), ('Shelby', md5('gt350')::uuid::text, 'b', 'GT350'), ('Shelby', md5('wrong')::uuid::text, 'a', 'Wrong'),
  ('Shelby', md5('gt500')::uuid::text, 'a', 'GT500'), ('Shelby', md5('early')::uuid::text, 'a', 'Early');

SET ROLE anon;
DO $$
DECLARE d jsonb := public.market_day_cars(); c jsonb; y jsonb;
BEGIN
  -- by closing time, each with the letter of its result
  ASSERT (SELECT array_agg(coalesce(x->>'model', '-') || ':' || (x->>'code') ORDER BY n) FROM jsonb_array_elements(d->'cars') WITH ORDINALITY t(x, n))
         = ARRAY['sold:s', 'unmet:u', 'free:n', 'open:o', 'openfree:q', 'noprice:s', '-:s'], (d->'cars')::text;
  -- a sale has its price, anything else its highest bid; no bid is no number, and a sale without a price never borrows the bid
  ASSERT (SELECT array_agg(x->>'price' ORDER BY n) FROM jsonb_array_elements(d->'cars') WITH ORDINALITY t(x, n))
         = ARRAY['100', '80', '70', '60', NULL, NULL, '35'], 'prices';
  c := d->'cars'->0;
  ASSERT c->>'make' = 'Shelby' AND c->>'year' = '1967' AND c->>'image' = 'https://example.com/sold.jpg' AND c->>'currency' = 'USD' AND NOT c ? 'title', c::text;
  ASSERT c->>'id' = md5('sold')::uuid::text AND c ? 'lot', 'the car can be opened';
  c := d->'cars'->6;
  ASSERT c->>'currency' = 'GBP' AND c->>'title' = 'A title' AND NOT c ? 'image', c::text;
  -- the box of the map each car is in: by its name under the make, held to the family's years one either side, else 'other'
  ASSERT (SELECT array_agg((x->>'brand') || ':' || (x->>'family_key') || ':' || coalesce(x->>'family', '-') ORDER BY n) FROM jsonb_array_elements(d->'cars') WITH ORDINALITY t(x, n))
         = ARRAY['Shelby:' || md5('gt350')::uuid || ':GT350', 'Shelby:other:-', 'Shelby:' || md5('gt500')::uuid || ':GT500',
                 'Shelby:other:-', 'Shelby:other:-', 'Shelby:other:-', 'Shelby:other:-'], (d->'cars')::text;
  -- dollars only for a sale with a price, at the rate of its own day; a bid has none
  ASSERT (SELECT array_agg(x->>'usd' ORDER BY n) FROM jsonb_array_elements(d->'cars') WITH ORDINALITY t(x, n))
         = ARRAY['100', NULL, '70', NULL, NULL, NULL, '44'], 'dollars';
  -- a day before, a day too far back and a day to come
  y := public.market_day_cars((d->>'day')::date - 1);
  ASSERT jsonb_array_length(y->'cars') = 1 AND y->'cars'->0->>'price' = '45' AND y->>'day' = ((d->>'day')::date - 1)::text, y::text;
  ASSERT jsonb_array_length(public.market_day_cars((d->>'day')::date - 31)->'cars') = 0, 'not before the days the app draws';
  ASSERT jsonb_array_length(public.market_day_cars((d->>'day')::date + 1)->'cars') = 0, 'not after today';
  ASSERT NOT has_function_privilege('public.market_slice_box(text, text, text, integer)', 'EXECUTE'), 'the lookup is not for visitors';
END
$$;
RESET ROLE;

-- A currency without a rate for that day has no dollars, and a car without a make has no box.
UPDATE public.auction_events SET currency_code = 'EUR' WHERE vehicle_id = md5('before')::uuid;
UPDATE public.vehicles SET make = NULL, canonical_make_id = NULL WHERE model = 'before';
DO $$
DECLARE y jsonb := public.market_day_cars((now() AT TIME ZONE 'America/Los_Angeles')::date - 1);
BEGIN
  ASSERT jsonb_array_length(y->'cars') = 1 AND y->'cars'->0->>'price' = '45' AND NOT y->'cars'->0 ?| ARRAY['usd', 'brand', 'family_key', 'family'], y::text;
END
$$;
\echo market_day_cars contract holds
