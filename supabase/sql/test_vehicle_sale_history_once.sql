-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_sale_history_once -f this-file.sql (scripts/ci/run-db-contracts.sh)
-- Contract for 20261230235930_vehicle_sale_history_once.sql, read as anon under the live row policies:
--   * one sale stored many times shows once, with the house, address and currency its copies or its event state;
--   * a row dated the day it was stored takes the date of the sold event at its address; a second offering keeps its own;
--   * two dates, two lots on one date (at one price too), two houses, and a bid that did not sell stay separate;
--   * a title's amount counts only when it says sold, is marked, and is not taken for dollars without a currency on record;
--   * the amount and its currency come from one row; nothing folded is lost: same_sale_ids names it;
--   * a foreign sale shows the car's own dollars when the car holds that sale, else the event's rate, else none;
--   * a car with one row per sale reads exactly as before; undo restores the earlier view.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;

-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: production holds no foreign key on this column (read 2026-12-30); the stand-in matches it.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid,
  listing_url text, origin_metadata jsonb, sale_price integer, sale_price_currency text, sale_price_usd numeric, sale_date date);
CREATE TABLE public.timeline_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, event_type text NOT NULL, source text NOT NULL,
  title text NOT NULL, event_date date NOT NULL, cost_amount numeric, metadata jsonb DEFAULT '{}', created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  source_platform text, source_url text, source_listing_id text,
  event_status text DEFAULT 'sold', final_price numeric, hammer_price numeric, gross_price numeric, high_bid numeric, current_price numeric, price_basis text,
  currency_code text, fx_to_usd numeric, sold_at timestamptz, ended_at timestamptz, bid_count integer, created_at timestamptz DEFAULT now(),
  duplicate_of_event_id uuid, source_suspect text[], identity_check text, sale_outcome text, sale_truth_role text,
  price_basis_conflict boolean, price_verification text, metadata jsonb DEFAULT '{}');
CREATE VIEW public.vehicle_timeline_events WITH (security_invoker = true) AS SELECT * FROM public.timeline_events;
-- The live rule (vehicle_publicly_readable): a public car, not deleted unless merged; each table's rows follow the car.
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.timeline_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY r ON public.vehicles FOR SELECT USING (is_public AND (deleted_at IS NULL OR merged_into_vehicle_id IS NOT NULL));
CREATE POLICY r ON public.timeline_events FOR SELECT USING (EXISTS (SELECT FROM public.vehicles v WHERE v.id = vehicle_id));
CREATE POLICY w ON public.timeline_events FOR INSERT WITH CHECK (EXISTS (SELECT FROM public.vehicles v WHERE v.id = vehicle_id));
CREATE POLICY r ON public.vehicle_events FOR SELECT USING (EXISTS (SELECT FROM public.vehicles v WHERE v.id = vehicle_id));

-- The live label and address functions, as read 2026-12-30.
CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT CASE regexp_replace(regexp_replace(lower(p_source), '^(https?://)?(www\.|m\.)?', ''), '[^a-z0-9]', '', 'g')
    WHEN 'bat' THEN 'Bring a Trailer'
    WHEN 'bringatrailer' THEN 'Bring a Trailer'
    WHEN 'gooding' THEN 'Gooding & Co'
    WHEN 'goodingco' THEN 'Gooding & Co'
    WHEN 'goodingcompany' THEN 'Gooding & Co'
    WHEN 'goodingandcompany' THEN 'Gooding & Co'
    WHEN 'rmsothebys' THEN 'RM Sotheby''s'
    WHEN 'carsandbids' THEN 'Cars & Bids'
    WHEN 'carsbids' THEN 'Cars & Bids'
    WHEN 'mecum' THEN 'Mecum'
    WHEN 'mecumauctions' THEN 'Mecum'
    WHEN 'barrettjackson' THEN 'Barrett-Jackson'
    WHEN 'bonhams' THEN 'Bonhams'
    WHEN 'broadarrow' THEN 'Broad Arrow'
    WHEN 'broadarrowauctions' THEN 'Broad Arrow'
    WHEN 'collectingcars' THEN 'Collecting Cars'
    WHEN 'sbxcars' THEN 'SBX Cars'
    WHEN 'pcarmarket' THEN 'PCarMarket'
    WHEN 'classiccom' THEN 'Classic.com'
    ELSE CASE
      WHEN regexp_replace(regexp_replace(lower(p_source), '^(https?://)?(www\.|m\.)?', ''), '[^a-z0-9]', '', 'g')
           ~ '^(facebook|fb)(com)?(marketplace|mp|saved|saveditems)?$'
        THEN 'Facebook Marketplace'
    END
  END
$function$
;
CREATE OR REPLACE FUNCTION public.feed_source_label(p_source text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(
    public.market_venue_label(p_source),
    CASE regexp_replace(lower(p_source), '[^a-z0-9]', '', 'g')
      WHEN 'craigslist' THEN 'Craigslist'
      WHEN 'ksl' THEN 'KSL'
      WHEN 'classiccars' THEN 'ClassicCars.com'
      WHEN 'facebookmarketplace' THEN 'Facebook Marketplace'
      WHEN 'ebaymotors' THEN 'eBay Motors'
      WHEN 'barnfinds' THEN 'Barn Finds'
      WHEN 'hagerty' THEN 'Hagerty'
    END)
$function$
;
CREATE OR REPLACE FUNCTION public.sale_read_url_key(p_url text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT nullif(regexp_replace(rtrim(lower(split_part(split_part(btrim(p_url), '?', 1), '#', 1)), '/'), '^https?://(www[.])?', ''), '')
$function$

;

CREATE FUNCTION public.car(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid $$;
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id) SELECT public.car(n), n <> 41, CASE WHEN n IN (42, 43) THEN now() END, CASE WHEN n=43 THEN public.car(1) END
  FROM generate_series(1, 43) n;
-- 10: the live board stated euros for this lot on the car's row. 11: it stated dollars, for another lot of the same car.
UPDATE public.vehicles SET listing_url = 'https://bringatrailer.com/listing/ten/', origin_metadata = '{"currency":"EUR"}' WHERE id = public.car(10);
UPDATE public.vehicles SET listing_url = 'https://bringatrailer.com/listing/other/', origin_metadata = '{"currency":"USD"}' WHERE id = public.car(11);

INSERT INTO public.timeline_events (vehicle_id, event_type, source, title, event_date, cost_amount, metadata)
SELECT public.car(n), 'auction_sold', source, title, d::date, cost, m::jsonb FROM (VALUES
  -- 1: seven rows of lot 501 and four of lot 402, two months apart.
  (1, 'bat_import', 'Sold for $29,000', '2022-09-21', NULL, '{"sale_price":29000,"lot_number":"501","view_count":10}'),
  (1, 'bat_import', 'Sold for $29,000', '2022-09-21', NULL, '{"sale_price":29000,"lot_number":"501","view_count":11}'),
  (1, 'bat_import', 'Sold for $29,000', '2022-09-21', NULL, '{"sale_price":29000,"lot_number":"501","view_count":11}'),
  (1, 'bat_import', 'Sold for $29,000', '2022-09-21', NULL, '{"sale_price":29000,"lot_number":"#501","view_count":11}'),
  (1, 'bat_import', 'Sold for $29,000', '2022-09-21', NULL, '{"sale_price":29000,"lot_number":"501","view_count":11}'),
  (1, 'Bring a Trailer', 'Sold at Auction', '2022-09-21', 29000, '{"final_price":29000,"platform":"bat","listing_url":"https://bringatrailer.com/listing/one-2"}'),
  (1, 'bat', 'BaT sold for $29,000', '2022-09-21', 29000, '{"sale_price":29000,"high_bid":29000,"lot_number":"501","source_url":"https://bringatrailer.com/listing/one-2/","bid_count":34,"reserve_status":"reserve_met"}'),
  (1, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"sale_price":27500,"lot_number":"402"}'),
  (1, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"sale_price":27500,"lot_number":"402"}'),
  (1, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"sale_price":27500,"lot_number":"402"}'),
  (1, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"sale_price":27500,"lot_number":"402"}'),
  -- 2, 3: the amount is only in the title; the event of car 3 records dollars.
  (2, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"lot_number":"402"}'),
  (2, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"lot_number":"402"}'),
  (3, 'bat_import', 'Sold for $27,500', '2022-07-23', NULL, '{"lot_number":"402"}'),
  -- 4: two lots on one date at one price, and a row that could be either.
  (4, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":5000,"lot_number":"10"}'),
  (4, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":5000,"lot_number":"11"}'),
  (4, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":5000}'),
  -- 5: a bid that did not sell, beside the sale of the same lot.
  (5, 'bat_import', 'Bid to $20,000', '2022-07-23', NULL, '{"high_bid":20000,"lot_number":"12"}'),
  (5, 'bat_import', 'Sold for $21,000', '2022-07-23', NULL, '{"sale_price":21000,"lot_number":"12"}'),
  -- 6: one lot number at two houses, and a copy that names no house.
  (6, 'mecum', 'Sold', '2022-07-23', NULL, '{"sale_price":7000,"lot_number":"13"}'),
  (6, 'bonhams', 'Sold', '2022-07-23', NULL, '{"sale_price":8000,"lot_number":"13"}'),
  -- 7: hammer and total of one lot; 8: the event holds the total.
  (7, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":10000,"lot_number":"14"}'),
  (7, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":11000,"lot_number":"14","view_count":3,"bid_count":2}'),
  (8, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":10000,"lot_number":"15"}'),
  -- 10: one row states the euros, the fuller one no currency.
  (10, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":10000,"lot_number":"16","view_count":3,"bid_count":2,"x":1}'),
  (10, 'bat_import', 'Sold', '2022-07-23', NULL, '{"sale_price":10000,"lot_number":"16","currency":"EUR"}'),
  -- 11: titles that state no sale amount.
  (11, 'private', 'Sold for $1.2 million', '2022-07-01', NULL, '{}'),
  (11, 'private', 'Not sold for $5,000', '2022-07-02', NULL, '{}'),
  (11, 'private', 'Asking $5,000', '2022-07-03', NULL, NULL),
  -- 12: neither lot nor address, one amount, twice; and one row on another day.
  (12, 'private', 'Sold', '2022-07-01', NULL, '{"sale_price":900}'),
  (12, 'private', 'Sold', '2022-07-01', NULL, '{"sale_price":900}'),
  (12, 'private', 'Sold', '2022-07-02', NULL, '{"sale_price":900}'),
  (41, 'private', 'Sold', '2022-07-01', NULL, '{"sale_price":900,"lot_number":"1"}'),
  (41, 'private', 'Sold', '2022-07-01', NULL, '{"sale_price":900,"lot_number":"1"}')) r(n, source, title, d, cost, m);
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, final_price, currency_code, fx_to_usd, sold_at, metadata) VALUES
  (public.car(1), 'bat', 'https://bringatrailer.com/listing/one-2', '501', 29000, 'USD', NULL, '2022-09-21', '{}'),
  (public.car(1), 'mecum', 'https://www.mecum.com/lots/1/', 'S1', 25300, 'USD', NULL, '2026-12-05', '{"lot_number":"S1"}'),
  (public.car(3), 'bat', 'https://bringatrailer.com/listing/three', '402', 27500, 'USD', NULL, '2022-07-23', '{}'),
  (public.car(8), 'bat', 'https://bringatrailer.com/listing/eight', '15', 11000, 'USD', NULL, '2022-07-23', '{}'),
  (public.car(9), 'mecum', 'https://www.mecum.com/lots/9/', 'F1', 5000, 'USD', NULL, '2022-07-23', '{"lot_number":"F1"}'),
  (public.car(9), 'mecum', 'https://www.mecum.com/lots/10/', 'S2', 5000, 'USD', NULL, '2022-07-24', '{"lot_number":"S2"}'),
  (public.car(10), 'bat', 'https://bringatrailer.com/listing/ten', '16', 10000, 'EUR', 1.1, '2022-07-23', '{}'),
  -- 13: the event has no rate yet; 14: the two rates differ; 15: the car holds another sale; 16: nobody has a rate; 17: a timeline copy.
  (public.car(13), 'collecting_cars', 'https://collectingcars.com/for-sale/13', NULL, 26500, 'EUR', NULL, '2022-12-30 18:48Z', '{}'),
  (public.car(14), 'collecting_cars', 'https://collectingcars.com/for-sale/14', NULL, 10000, 'GBP', 1.25, '2022-12-30', '{}'),
  (public.car(15), 'collecting_cars', 'https://collectingcars.com/for-sale/15', NULL, 10000, 'GBP', 1.25, '2022-06-30', '{}'),
  (public.car(16), 'collecting_cars', 'https://collectingcars.com/for-sale/16', NULL, 9000, 'NZD', NULL, '2022-12-30', '{}'),
  (public.car(17), 'bat', 'https://bringatrailer.com/listing/17', '17', 8000, 'EUR', NULL, '2022-12-30', '{}');
INSERT INTO public.timeline_events (vehicle_id, event_type, source, title, event_date, metadata) VALUES
  (public.car(17), 'auction_sold', 'bat', 'Sold for €8,000', '2022-12-30', '{"sale_price":8000,"lot_number":"17"}');
-- 18: the same lot page again, dated the day an import stored it, and a real second offering stored on its own day;
-- 19: "sold for" beside a stale reserve_status.
INSERT INTO public.timeline_events (vehicle_id, event_type, source, title, event_date, metadata, created_at) VALUES
  (public.car(18), 'auction_sold', 'bat', 'BaT sold for $44,000', '2025-12-16', '{"sale_price":44000,"lot_number":"18","source_url":"https://bringatrailer.com/listing/18"}', '2025-12-20'),
  (public.car(18), 'auction_sold', 'Bring a Trailer', 'Sold at Auction', '2026-01-12', '{"final_price":44000,"listing_url":"https://bringatrailer.com/listing/18/"}', '2026-01-12 09:00Z'),
  (public.car(18), 'auction_sold', 'bat', 'BaT sold for $44,000', '2026-03-12', '{"sale_price":44000,"lot_number":"19","source_url":"https://bringatrailer.com/listing/18-2"}', '2026-03-12 09:00Z'),
  (public.car(19), 'auction_sold', 'bat', 'BaT sold for $44,000', '2025-12-16', '{"sale_price":44000,"lot_number":"20","reserve_status":"reserve_not_met"}', '2025-12-20'),
  (public.car(19), 'auction_sold', 'bat_import', 'Sold for $44,000', '2025-12-16', '{"sale_price":44000,"lot_number":"20"}', '2025-12-20');
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, final_price, currency_code, sold_at) VALUES
  (public.car(18), 'bat', 'https://bringatrailer.com/listing/18', 44000, 'USD', '2025-12-16 20:00Z');
UPDATE public.vehicles v SET sale_price = x.p, sale_price_currency = x.c, sale_price_usd = x.u, sale_date = x.d::date FROM (VALUES
  (13, 26500, 'EUR', 28082.05, '2022-12-30'), (14, 10000, 'GBP', 12600.4, '2022-12-31'), (15, 10000, 'GBP', 12600.4, '2022-12-30'),
  (16, 9000, 'AUD', 6000, '2022-12-30'), (17, 8000, 'EUR', 8480, '2022-12-30')) x(n, p, c, u, d) WHERE v.id = public.car(x.n);

\ir ../migrations/20261230235623_vehicle_sale_history.sql
CREATE TABLE public.before AS SELECT v.vehicle_id, count(*) AS n, pg_get_viewdef('public.vehicle_sale_history'::regclass) AS def,
  (SELECT string_agg(format('%s %s', attname, format_type(atttypid, atttypmod)), ', ' ORDER BY attnum) FROM pg_attribute
    WHERE attrelid = 'public.vehicle_sale_history'::regclass AND attnum > 0) AS cols FROM public.vehicle_sale_history v GROUP BY 1;
\ir ../migrations/20261230235930_vehicle_sale_history_once.sql
\ir ../migrations/20261230235930_vehicle_sale_history_once.sql

CREATE FUNCTION public.seen(n int) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(concat_ws('/', to_char(event_date, 'YY-MM-DD'), coalesce(metadata->>'final_price',
    metadata->>'sale_price', metadata->>'high_bid', '?' || (metadata->>'price_currency_unrecorded'), '-'), metadata->>'platform',
    metadata->>'native_price', metadata->>'currency', 'lot ' || (metadata->>'lot_number'), metadata->>'price_read_from',
    coalesce(metadata->>'listing_url', metadata->>'source_url'), '+' || jsonb_array_length(metadata->'same_sale_ids'), held_in),
    ' ; ' ORDER BY event_date, metadata->>'lot_number', coalesce(metadata->>'sale_price', metadata->>'price_currency_unrecorded')), 'none')
  FROM public.vehicle_sale_history WHERE vehicle_id = public.car(n) $$;
DO $$ BEGIN
  IF (SELECT n FROM public.before WHERE vehicle_id = public.car(1)) <> 12 THEN RAISE EXCEPTION 'the fixture must start at 12 rows'; END IF;
  IF (SELECT cols FROM public.before LIMIT 1) IS DISTINCT FROM (SELECT string_agg(format('%s %s', attname, format_type(atttypid, atttypmod)), ', ' ORDER BY attnum)
      FROM pg_attribute WHERE attrelid = 'public.vehicle_sale_history'::regclass AND attnum > 0) THEN RAISE EXCEPTION 'the columns changed'; END IF;
END $$;
SET ROLE anon;
DO $$
DECLARE want record; got text;
BEGIN
  FOR want IN SELECT * FROM (VALUES
    (1, '22-07-23/?27500/lot 402/+3/timeline_events ; 22-09-21/29000/Bring a Trailer/lot 501/https://bringatrailer.com/listing/one-2/+6/timeline_events ; '
        '26-12-05/25300/Mecum/USD/lot S1/https://www.mecum.com/lots/1//vehicle_events'),
    (2, '22-07-23/?27500/lot 402/title/+1/timeline_events'),
    (3, '22-07-23/27500/Bring a Trailer/lot 402/title/https://bringatrailer.com/listing/three/timeline_events'),
    (4, '22-07-23/?5000/lot 10/timeline_events ; 22-07-23/?5000/lot 11/timeline_events ; 22-07-23/?5000/timeline_events'),
    (5, '22-07-23/?20000/lot 12/timeline_events ; 22-07-23/?21000/lot 12/timeline_events'),
    (6, '22-07-23/?7000/Mecum/lot 13/timeline_events ; 22-07-23/?8000/Bonhams/lot 13/timeline_events'),
    (7, '22-07-23/?11000/lot 14/+1/timeline_events'),
    (8, '22-07-23/10000/Bring a Trailer/lot 15/https://bringatrailer.com/listing/eight/timeline_events'),
    (9, '22-07-23/5000/Mecum/USD/lot F1/https://www.mecum.com/lots/9//vehicle_events ; 22-07-24/5000/Mecum/USD/lot S2/https://www.mecum.com/lots/10//vehicle_events'),
    (10, '22-07-23/11000/Bring a Trailer/10000/EUR/lot 16/https://bringatrailer.com/listing/ten/+1/timeline_events'),
    (11, '22-07-01/-/timeline_events ; 22-07-02/-/timeline_events ; 22-07-03/-/timeline_events'),
    (12, '22-07-01/?900/+1/timeline_events ; 22-07-02/?900/timeline_events'),
    (13, '22-12-30/28082/Collecting Cars/26500/EUR/https://collectingcars.com/for-sale/13/vehicle_events'),
    (14, '22-12-30/12600/Collecting Cars/10000/GBP/https://collectingcars.com/for-sale/14/vehicle_events'),
    (15, '22-06-30/12500/Collecting Cars/10000/GBP/https://collectingcars.com/for-sale/15/vehicle_events'),
    (16, '22-12-30/-/Collecting Cars/9000/NZD/https://collectingcars.com/for-sale/16/vehicle_events'),
    (17, '22-12-30/8480/Bring a Trailer/8000/EUR/lot 17/https://bringatrailer.com/listing/17/timeline_events'),
    (18, '25-12-16/44000/Bring a Trailer/lot 18/https://bringatrailer.com/listing/18//+1/timeline_events ; '
         '26-03-12/?44000/Bring a Trailer/lot 19/https://bringatrailer.com/listing/18-2/timeline_events'),
    (19, '25-12-16/?44000/Bring a Trailer/lot 20/+1/timeline_events'),
    (41, 'none')) w(n, shown)
  LOOP
    got := public.seen(want.n);
    IF got <> want.shown THEN RAISE EXCEPTION E'car %\n got %\nwant %', want.n, got, want.shown; END IF;
  END LOOP;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT array_agg(x ORDER BY x) FROM (SELECT id AS x FROM public.vehicle_sale_history WHERE vehicle_id = public.car(1) AND held_in = 'timeline_events'
        UNION ALL SELECT s::uuid FROM public.vehicle_sale_history, jsonb_array_elements_text(metadata->'same_sale_ids') s WHERE vehicle_id = public.car(1)) q)
     IS DISTINCT FROM (SELECT array_agg(id ORDER BY id) FROM public.timeline_events WHERE vehicle_id = public.car(1)) THEN
    RAISE EXCEPTION 'every stored row is shown or named once'; END IF;
  IF (SELECT array_agg(public.sale_title_amount(s) ORDER BY n) FROM unnest(ARRAY['Sold for $29,000', 'BaT sold for $29,000', 'Sold for €72,000 on day two',
        'Sold for US$9,500.50, to a new owner', 'Sold for $29k', 'Sold for $1.2 million', 'Unsold for $3,000', 'Never sold for $3,000', 'Bid to $4,000', 'Sold for $0', NULL])
        WITH ORDINALITY u(s, n)) IS DISTINCT FROM ARRAY[29000, 29000, 72000, 9500.50, NULL, NULL, NULL, NULL, NULL, NULL, NULL]::numeric[] THEN
    RAISE EXCEPTION 'title amounts: %', (SELECT array_agg(public.sale_title_amount(s)) FROM unnest(ARRAY['Sold for $29,000', 'BaT sold for $29,000',
      'Sold for €72,000 on day two', 'Sold for US$9,500.50, to a new owner', 'Sold for $29k', 'Sold for $1.2 million', 'Unsold for $3,000', 'Never sold for $3,000']) s); END IF;
END $$;

\ir ../rollbacks/20261230235930_vehicle_sale_history_once_down.sql
\ir ../rollbacks/20261230235930_vehicle_sale_history_once_down.sql
DO $$ BEGIN
  IF pg_get_viewdef('public.vehicle_sale_history'::regclass) IS DISTINCT FROM (SELECT def FROM public.before LIMIT 1) THEN RAISE EXCEPTION 'undo did not restore the view'; END IF;
  IF to_regprocedure('public.sale_title_amount(text)') IS NOT NULL THEN RAISE EXCEPTION 'undo left the function'; END IF;
END $$;
SELECT 'vehicle_sale_history_once contract passed' AS result;
