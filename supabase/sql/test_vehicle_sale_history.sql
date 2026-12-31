-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_sale_history -f this-file.sql (scripts/ci/run-db-contracts.sh)
-- Contract for 20261230235623_vehicle_sale_history.sql, read as anon under the live row policies:
--   * a Mecum sale with no timeline row appears, once, with its house name;
--   * a Bring a Trailer sale on the timeline does not double, on the same day, a day apart, or at the hammer price;
--   * one sale held by two sources shows once, hammer and total alike; two real sales three weeks apart both show;
--   * a house no label function knows appears under its own name; nothing in the view names a house;
--   * unsold, zero-price, unpriced, undated, future, duplicate, suspect, mismatched, withdrawn, asked, contradicted and
--     doubted rows are not sales;
--   * a foreign sale is converted, with its own amount beside it, and has no dollar price without a rate;
--   * dollars only where dollars are on record: an unrecorded currency is given as such, on either table's rows, and a
--     euro sale the timeline prints as dollars is converted;
--   * an unrecorded currency matches any, and the row that states one is kept; two stated currencies are two sales;
--   * private and deleted cars show nothing; a merged car shows what vehicle_timeline_events shows of it;
--   * nobody writes through it; vehicle_timeline_events still takes writes; apply twice, undo twice.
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
INSERT INTO public.timeline_events (vehicle_id, event_type, source, title, event_date, cost_amount, metadata) VALUES
  (public.car(2), 'auction_sold', 'bat', 'sold', '2026-12-10', 27750, '{"sale_price":27750,"source_url":"https://bringatrailer.com/listing/a/"}'),
  (public.car(3), 'auction_sold', 'bat', 'sold', '2026-12-09', NULL, '{"high_bid":31000}'),
  (public.car(4), 'auction_sold', 'rm', 'sold', '2026-12-10', NULL, '{"final_price":100000,"platform":"rm-sothebys"}'),
  (public.car(12), 'auction_sold', 'bat', 'sold', '2026-12-10', 131500, '{"sale_price":131500,"high_bid":131500,"source_url":"https://bringatrailer.com/listing/e"}'),
  (public.car(14), 'auction_sold', 'bat', 'sold', '2026-12-10', 5200, '{"final_price":5200}'),
  (public.car(17), 'auction_sold', 'bat', 'sold', '2026-12-10', 8000, '{"sale_price":8000}'),
  (public.car(18), 'auction_sold', 'bat', 'sold', '2026-12-10', 9700, '{"sale_price":9700}'),
  (public.car(19), 'sale', 'user', 'sold', '2026-12-10', NULL, '{"final_price":4000,"currency":"cad","platform":"private"}'),
  (public.car(34), 'auction_sold', 'bat', 'sold', '2026-12-10', 6400, '{"sale_price":6400}'),
  (public.car(43), 'auction_sold', 'bat', 'sold', '2026-11-13', 5000, '{"sale_price":5000}'),
  (public.car(2), 'maintenance', 'user', 'oil', '2026-12-11', 50, '{}'),
  (public.car(41), 'auction_sold', 'bat', 'sold', '2026-12-10', 1, '{"sale_price":1}');
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, final_price, hammer_price, gross_price, currency_code, fx_to_usd, sold_at) VALUES
  (public.car(1), 'mecum', 'https://www.mecum.com/lots/1/x/', 17600, 16000, 17600, 'USD', NULL, '2026-12-05'),
  (public.car(2), 'bat', 'https://bringatrailer.com/listing/a', 27750, NULL, NULL, 'USD', NULL, '2026-12-10 20:00Z'),
  (public.car(3), 'bat', 'https://bringatrailer.com/listing/b', 31000, NULL, NULL, 'USD', NULL, '2026-12-10 00:10Z'),
  (public.car(4), 'rm-sothebys', 'https://rmsothebys.com/c', 112000, 100000, 112000, 'USD', NULL, '2026-12-10'),
  (public.car(5), 'bonhams', 'https://cars.bonhams.com/1', 34500, 30000, 34500, 'EUR', 1.1, '2026-11-29'),
  (public.car(5), 'some-aggregator', 'https://agg.test/1', 30000, 30000, 34500, 'EUR', 1.1, '2026-11-30'),
  (public.car(6), 'cars_and_bids', 'https://carsandbids.com/auctions/1', 20000, NULL, NULL, NULL, NULL, '2026-11-01'),
  (public.car(6), 'cars_and_bids', 'https://carsandbids.com/auctions/2', 20800, NULL, NULL, NULL, NULL, '2026-11-22'),
  (public.car(7), 'gaa-classic-cars', 'https://gaa.test/1', 9000, NULL, NULL, 'USD', NULL, '2026-11-01'),
  (public.car(8), 'collecting_cars', 'https://collectingcars.com/1', 14010, NULL, NULL, 'NZD', NULL, '2026-12-29'),
  (public.car(9), 'mecum', 'https://www.mecum.com/lots/9/x/', 5000, NULL, NULL, 'USD', NULL, '2026-11-13'),
  (public.car(9), 'mecum', 'https://www.mecum.com/lots/9/y/', 5000, NULL, NULL, 'USD', NULL, '2026-11-13'),
  (public.car(12), 'bat', 'https://bringatrailer.com/listing/e/', 131500, NULL, NULL, 'EUR', 1.16, '2026-12-10'),
  (public.car(10), 'bat', 'https://bringatrailer.com/listing/ten', 6100, NULL, NULL, NULL, NULL, '2026-12-10'),
  (public.car(11), 'bat', 'https://bringatrailer.com/listing/eleven', 6200, NULL, NULL, NULL, NULL, '2026-12-10'),
  (public.car(13), 'some-aggregator', 'https://agg.test/13', 72000, NULL, NULL, NULL, NULL, '2026-12-09'),
  (public.car(13), 'bonhams', 'https://cars.bonhams.com/13', 72000, NULL, NULL, 'EUR', 1.1, '2026-12-10'),
  (public.car(14), 'bat', 'https://bringatrailer.com/listing/n', 5200, NULL, NULL, NULL, NULL, '2026-12-10'),
  (public.car(15), 'mecum', 'https://www.mecum.com/lots/15/', 9000, NULL, NULL, 'USD', NULL, '2026-12-09'),
  (public.car(15), 'bonhams', 'https://cars.bonhams.com/15', 9000, NULL, NULL, 'EUR', 1.1, '2026-12-10'),
  (public.car(41), 'mecum', 'https://www.mecum.com/p', 5000, NULL, NULL, 'USD', NULL, '2026-11-13'),
  (public.car(42), 'mecum', 'https://www.mecum.com/d', 5000, NULL, NULL, 'USD', NULL, '2026-11-13'),
  (public.car(43), 'mecum', 'https://www.mecum.com/m', 5000, NULL, NULL, 'USD', NULL, '2026-11-13');
-- 34: another house's lot of the same car, two days away and in dollars, says nothing about this sale's currency.
-- 16: the writer stated the currency in metadata only. 17 and 18: the timeline's sale, and the same lot held as an ended event.
INSERT INTO public.vehicle_events (vehicle_id, source_platform, event_status, final_price, currency_code, sold_at, ended_at, metadata) VALUES
  (public.car(16), 'gooding', 'sold', 31900, NULL, '2026-12-10', NULL, '{"currency":"USD"}'),
  (public.car(17), 'bat', 'ended', 8000, 'USD', NULL, '2026-12-10', '{}'),
  (public.car(17), 'bat', 'ended', 8000, 'EUR', NULL, '2026-12-10', '{}'),
  (public.car(34), 'mecum', 'ended', 7100, 'USD', NULL, '2026-12-08', '{}'),
  (public.car(18), 'bat', 'ended', 9700, 'USD', NULL, '2026-12-10', '{}');
UPDATE public.vehicle_events SET fx_to_usd = 1.1 WHERE vehicle_id = public.car(17) AND currency_code = 'EUR';
-- Cars 20 to 33 each hold one row that is not a sale.
INSERT INTO public.vehicle_events (vehicle_id, source_platform, event_status, final_price, sold_at, sale_outcome, sale_truth_role,
  duplicate_of_event_id, source_suspect, identity_check, price_basis_conflict, price_verification, metadata) VALUES
  (public.car(20), 'mecum', 'unsold',  5000, '2026-11-13', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(21), 'mecum', 'sold',       0, '2026-11-13', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(22), 'mecum', 'sold',    NULL, '2026-11-13', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(23), 'mecum', 'sold',    5000, NULL,         NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(24), 'mecum', 'sold',    5000, 'infinity',   NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(25), 'mecum', 'sold',    5000, '2026-11-13', 'bid_to', NULL, NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(26), 'mecum', 'sold',    5000, '2026-11-13', NULL, 'unverified_sale', NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(27), 'conceptcarz', 'sold', 5000, '2026-11-13', NULL, 'ask', NULL, NULL, NULL, NULL, NULL, '{}'),
  (public.car(28), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, gen_random_uuid(), NULL, NULL, NULL, NULL, '{}'),
  (public.car(29), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, NULL, '{vehicle_id}', NULL, NULL, NULL, '{}'),
  (public.car(30), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, NULL, NULL, 'mismatch', NULL, NULL, '{}'),
  (public.car(31), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, NULL, NULL, NULL, true, NULL, '{}'),
  (public.car(32), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, NULL, NULL, NULL, NULL, 'contradicted', '{}'),
  (public.car(33), 'mecum', 'sold',    5000, '2026-11-13', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"withdrawn_at":"2026-11-14"}');
-- The clock of this contract is the server's; every sale above is dated against 2026-12-30 or later.
DO $$ BEGIN
  IF now() < '2026-12-30' THEN
    UPDATE public.vehicle_events SET sold_at = sold_at - interval '10 years' WHERE isfinite(sold_at);
    UPDATE public.vehicle_events SET ended_at = ended_at - interval '10 years';
    UPDATE public.timeline_events SET event_date = (event_date - interval '10 years')::date;
  END IF;
END $$;

\ir ../migrations/20261230235623_vehicle_sale_history.sql
\ir ../migrations/20261230235623_vehicle_sale_history.sql
-- Its successor folds copies of one sale; every rule below holds over it unchanged.
\ir ../migrations/20261230235930_vehicle_sale_history_once.sql

CREATE FUNCTION public.seen(n int) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(concat_ws('/', to_char(event_date, 'MM-DD'), coalesce(metadata->>'final_price',
    metadata->>'sale_price', metadata->>'high_bid', '?' || (metadata->>'price_currency_unrecorded'), '-'), metadata->>'platform', metadata->>'native_price',
    metadata->>'currency', held_in), ' ; ' ORDER BY event_date, id), 'none')
  FROM public.vehicle_sale_history WHERE vehicle_id = public.car(n) $$;
SET ROLE anon;
DO $$
DECLARE want record; got text;
BEGIN
  FOR want IN SELECT * FROM (VALUES
    (1, '12-05/17600/Mecum/USD/vehicle_events'),
    (2, '12-10/27750/Bring a Trailer/timeline_events'),
    (3, '12-09/31000/Bring a Trailer/timeline_events'),
    (4, '12-10/100000/rm-sothebys/timeline_events'),
    (5, '11-29/37950/Bonhams/34500/EUR/vehicle_events'),
    (6, '11-01/?20000/Cars & Bids/vehicle_events ; 11-22/?20800/Cars & Bids/vehicle_events'),
    (7, '11-01/9000/Gaa Classic Cars/USD/vehicle_events'),
    (8, '12-29/-/Collecting Cars/14010/NZD/vehicle_events'),
    (10, '12-10/-/Bring a Trailer/6100/EUR/vehicle_events'),
    (11, '12-10/?6200/Bring a Trailer/vehicle_events'),
    (12, '12-10/152540/Bring a Trailer/131500/EUR/timeline_events'),
    (13, '12-10/79200/Bonhams/72000/EUR/vehicle_events'),
    (14, '12-10/?5200/Bring a Trailer/timeline_events'),
    (15, '12-09/9000/Mecum/USD/vehicle_events ; 12-10/9900/Bonhams/9000/EUR/vehicle_events'),
    (16, '12-10/31900/Gooding & Co/USD/vehicle_events'),
    (17, '12-10/?8000/Bring a Trailer/timeline_events'),
    (18, '12-10/9700/Bring a Trailer/timeline_events'),
    (19, '12-10/-/private/4000/CAD/timeline_events'),
    (34, '12-10/?6400/Bring a Trailer/timeline_events')) w(n, shown)
  LOOP
    got := public.seen(want.n);
    IF got <> want.shown THEN RAISE EXCEPTION 'car %: got %, want %', want.n, got, want.shown; END IF;
  END LOOP;
  IF (SELECT count(*) FROM public.vehicle_sale_history WHERE vehicle_id = public.car(9)) <> 1 THEN
    RAISE EXCEPTION 'one Mecum sale under two addresses must show once'; END IF;
  FOR i IN 20..33 LOOP
    IF public.seen(i) <> 'none' THEN RAISE EXCEPTION 'car % is not a sale: %', i, public.seen(i); END IF;
  END LOOP;
  IF public.seen(43) = 'none' OR NOT EXISTS (SELECT FROM public.vehicle_timeline_events WHERE vehicle_id = public.car(43)) THEN
    RAISE EXCEPTION 'a merged car shows here what it shows on the timeline: %', public.seen(43); END IF;
  FOR i IN 41..42 LOOP
    IF public.seen(i) <> 'none' THEN RAISE EXCEPTION 'car % must stay hidden: %', i, public.seen(i); END IF;
  END LOOP;
  -- vehicle_timeline_events keeps taking writes under its policies; this view takes none.
  INSERT INTO public.vehicle_timeline_events (vehicle_id, event_type, source, title, event_date, metadata)
    VALUES (public.car(10), 'maintenance', 'user', 'belt', '2026-12-01', '{}');
  BEGIN
    INSERT INTO public.vehicle_sale_history (vehicle_id) VALUES (public.car(10));
    RAISE EXCEPTION 'vehicle_sale_history took a write';
  EXCEPTION WHEN insufficient_privilege OR object_not_in_prerequisite_state OR feature_not_supported THEN NULL;
  END;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF pg_get_viewdef('public.vehicle_sale_history'::regclass) ~* '(mecum|bonhams|cars_and_bids|collecting|bringatrailer)' THEN
    RAISE EXCEPTION 'the view names a house';
  END IF;
  IF has_table_privilege('anon', 'public.vehicle_sale_history', 'INSERT, UPDATE, DELETE, TRUNCATE') THEN
    RAISE EXCEPTION 'anon keeps a write grant';
  END IF;
END $$;

\ir ../rollbacks/20261230235623_vehicle_sale_history_down.sql
\ir ../rollbacks/20261230235623_vehicle_sale_history_down.sql
DO $$ BEGIN
  IF to_regclass('public.vehicle_sale_history') IS NOT NULL THEN RAISE EXCEPTION 'rollback left the view'; END IF;
END $$;
SELECT 'vehicle_sale_history contract passed' AS result;
