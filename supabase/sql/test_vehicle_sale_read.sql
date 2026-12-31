-- Contract: vehicle_sale_read places a recorded sale inside its nearest rung with enough like sales, reads the same
-- rank off today's window, cites the rows, carries the like-for-like index beside it, and reads the sold listing's
-- own price remarks through phrase rules, all as anon.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------- existing owners (stubs)
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, transmission text,
                              listing_url text, discovery_url text, is_public boolean NOT NULL DEFAULT true,
                              deleted_at timestamptz, vin text, primary_image_url text,
                              updated_at timestamptz DEFAULT now(), created_at timestamptz DEFAULT now());
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_anon_public_only ON public.vehicles FOR SELECT TO anon USING (is_public = true);
GRANT SELECT ON public.vehicles TO anon, authenticated;
CREATE TABLE public.mv_family_sales (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), brand text, family_key text, model text, year integer,
                                     source text, usd bigint, sale_date date);
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, vehicles bigint, make text, family_id uuid, family text,
                                           matched text, year_start integer, year_end integer);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), event_status text,
                                    ended_at timestamptz, source_url text, created_at timestamptz DEFAULT now());
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), posted_at timestamptz,
                                      is_seller boolean, bid_amount numeric, analyzed_at timestamptz, comment_text text, source_url text);
CREATE TABLE public.test_price_facts (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), sold_amount numeric, sold_on date, platform text,
                                      source_url text, sold_basis text DEFAULT 'status');
CREATE TABLE public.test_index (brand text, family_key text, body jsonb);
GRANT SELECT ON public.mv_family_sales, public.mv_model_family_names, public.vehicle_events, public.auction_comments,
                public.test_price_facts, public.test_index TO anon, authenticated;

CREATE FUNCTION public.classify_transmission(trans text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE WHEN trans IS NULL THEN NULL
              WHEN lower(trans) ~ '(manual|speed manual|stick|mt-|mt$)' THEN 'manual'
              WHEN lower(trans) ~ '(auto|tiptronic|dsg|dct|cvt|pdk|sequential|at-|at$|powerglide)' THEN 'automatic'
              ELSE 'other' END $f$;
-- the existing per-venue listing key, cut down to the two venues the fixture uses and its generic fallback
CREATE FUNCTION public.normalize_listing_url(url text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE WHEN url IS NULL OR url = '' THEN NULL
              WHEN url ILIKE '%mecum.com/lots/%' THEN 'mecum:' || lower((regexp_match(url, '/lots/([A-Za-z0-9-]+)'))[1])
              WHEN url ILIKE '%bringatrailer.com/listing/%' THEN 'bat:' || lower((regexp_match(url, '/listing/([\w-]+)'))[1])
              ELSE lower(regexp_replace(regexp_replace(url, '\?.*$', ''), '/$', '')) END $f$;
CREATE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, sold_amount numeric, sold_on date, sold_basis text, platform text, source_url text) LANGUAGE sql STABLE AS $f$
  SELECT f.vehicle_id, f.sold_amount, f.sold_on, f.sold_basis, f.platform, f.source_url FROM public.test_price_facts f WHERE f.vehicle_id = ANY (p_vehicle_ids) $f$;
CREATE FUNCTION public.family_price_index_read(p_brand text, p_family_key text) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT coalesce((SELECT body FROM public.test_index WHERE brand = p_brand AND family_key = p_family_key),
                  jsonb_build_object('series', '[]'::jsonb, 'change', NULL, 'period_kind', NULL, 'fitted_at', NULL)) $f$;

-- the order production applied them in; each is run twice (idempotent re-run)
\i supabase/migrations/20261204213000_vehicle_sale_read.sql
\i supabase/migrations/20261204213000_vehicle_sale_read.sql
\i supabase/migrations/20261204224300_vehicle_sale_read_review.sql
\i supabase/migrations/20261204224300_vehicle_sale_read_review.sql
\i supabase/migrations/20261204233300_vehicle_sale_read_one_row_a_sale.sql
\i supabase/migrations/20261204233300_vehicle_sale_read_one_row_a_sale.sql
\i supabase/migrations/20261223120000_sale_read_members_hash_join.sql
\i supabase/migrations/20261223120000_sale_read_members_hash_join.sql
-- the definition 20261225021500 replaces, kept under another name so the last block can compare the two
SELECT replace(pg_get_functiondef('public.sale_read_fold_members(uuid,text,text,date,date,integer,integer,boolean)'::regprocedure),
               'public.sale_read_fold_members', 'public.prior_fold_members') \gexec
\i supabase/migrations/20261225021500_sale_read_members_one_fetch.sql
\i supabase/migrations/20261225021500_sale_read_members_one_fetch.sql

-- ---------------------------------------------------------------------------------------------- fixture
-- Family "Rondo" of brand Testa. Subject: a 1965 "Rondo 327 4-Speed", manual. The sale fact says 47,000 on
-- 2015-06-15; the fold carries the same car five days later, and the fact must win.
CREATE FUNCTION pg_temp.add_sale(p_model text, p_year integer, p_trans text, p_usd bigint, p_date date,
                                 p_public boolean DEFAULT true, p_deleted boolean DEFAULT false)
RETURNS uuid LANGUAGE plpgsql AS $f$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, is_public, deleted_at)
    VALUES (v, 'Testa', p_model, p_year, p_trans, 'https://example.test/lot/' || v, p_public, CASE WHEN p_deleted THEN now() END);
  INSERT INTO public.mv_family_sales VALUES (v, 'Testa', '11111111-1111-4111-8111-111111111111', p_model, p_year, 'Test House', p_usd, p_date);
  RETURN v;
END $f$;

INSERT INTO public.mv_model_family_names VALUES
  ('testa', 'rondo 327 4-speed', 1, 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 'rondo', 1960, NULL),
  ('testa', 'rondo', 1, 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 'rondo', 1960, NULL);
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Testa', 'Rondo 327 4-Speed', 1965, '4-Speed Manual', 'https://www.example.test/lot/subject-2/'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Testa', 'Mystery', 1970, NULL, NULL),
  ('aaaaaaaa-0000-4000-8000-000000000004', 'Testa', 'Rondo', 1965, '4-Speed Manual', NULL),
  ('aaaaaaaa-0000-4000-8000-000000000005', 'Testa', 'Rondo', 1965, '4-Speed Manual', NULL),
  ('aaaaaaaa-0000-4000-8000-000000000006', 'Testa', 'Mystery', 1970, NULL, NULL),
  ('aaaaaaaa-0000-4000-8000-000000000007', 'Testa', 'Rondo', 1965, '4-Speed Manual', NULL);
-- a subject the caller may not read (a stale fold row)
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, is_public) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Testa', 'Rondo', 1965, '4-Speed Manual', NULL, false);
INSERT INTO public.mv_family_sales VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo 327 4-Speed', 1965, 'Test House', 47000, '2015-06-20'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Testa', 'other', 'Mystery', 1970, 'Test House', 9000, '2015-06-15'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 1965, 'Test House', 1000000, '2000-01-01'),
  -- 4, 5 and 7 sold after the subject's then window and before its now window, so they are in neither
  ('aaaaaaaa-0000-4000-8000-000000000007', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 1965, 'Test House', 47000, '2016-03-01'),
  ('aaaaaaaa-0000-4000-8000-000000000004', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 1965, 'Test House', 60000, '2016-01-10'),
  ('aaaaaaaa-0000-4000-8000-000000000005', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 1965, 'Test House', 47000, '2016-02-01');
INSERT INTO public.test_price_facts (vehicle_id, sold_amount, sold_on, platform, source_url) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 47000, '2015-06-15', 'testhouse', 'https://www.example.test/lot/subject-2/'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 9000, '2015-06-15', 'testhouse', NULL),
  ('aaaaaaaa-0000-4000-8000-000000000003', 1000000, '2000-01-01', 'testhouse', NULL),
  ('aaaaaaaa-0000-4000-8000-000000000004', 47000, '2016-01-10', 'testhouse', NULL),   -- the fold says 60,000: maybe not USD
  ('aaaaaaaa-0000-4000-8000-000000000005', NULL, '2016-02-01', 'testhouse', NULL),    -- an admitted sale whose amount the fact withholds
  ('aaaaaaaa-0000-4000-8000-000000000006', 9000, '2015-06-15', 'testhouse', 'https://example.test/lot/six-2');

-- 7 was corrected to reserve-not-met after the fold refreshed: the fact no longer admits a sale, the fold still has it
INSERT INTO public.test_price_facts (vehicle_id, sold_amount, sold_on, platform, source_url, sold_basis) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000007', NULL, NULL, 'testhouse', NULL, NULL);

-- then window by the sale fact (2012-06-15 .. 2015-06-14)
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 30000 + 2000 * g, date '2015-06-01' - 30 * g)) FROM generate_series(0, 11) g;  -- 12 plain manual: 30k..52k, 9 below 47k
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Automatic', 10000, date '2015-05-01' - 30 * g)) FROM generate_series(0, 9) g;                       -- 10 plain automatic
SELECT count(pg_temp.add_sale('Rondo SS 396', 1965, 'Four-Speed Manual', 90000, date '2015-05-01' - 30 * g)) FROM generate_series(0, 19) g;       -- 20 SS manual
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 1000000, '2015-01-01', false));                                                -- made private since the fold refreshed
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 900000, '2015-01-03', true, true));                                            -- deleted since the fold refreshed
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 100, '2015-01-02'));                                                           -- under the price floor
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 20000, '2010-01-01'));                                                         -- before the then window
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 31000, '2015-06-17'));                                                         -- after the fact's date, before the fold's
-- now window
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 60000, current_date - 40 * (g + 1))) FROM generate_series(0, 3) g;              -- 4 plain manual 1965 now: thin
SELECT count(pg_temp.add_sale('Rondo', 1966, 'Four-Speed Manual', 40000 + 2000 * g, current_date - 20 * (g + 1))) FROM generate_series(0, 11) g;  -- 12 plain manual 1966 now
SELECT count(pg_temp.add_sale('Rondo', 1966, 'Four-Speed Manual', 5000000, current_date - 5, false));                                            -- private now: never in a now window
-- ten members whose vehicles.make is spelled differently from the fold's brand: the index path must find them by key
UPDATE public.vehicles SET make = 'Testa Motor Co' WHERE transmission = 'Automatic';

INSERT INTO public.vehicle_events (id, vehicle_id, event_status, ended_at, source_url, created_at) VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'sold', '2015-06-15 00:00:00+00', 'https://example.test/lot/subject-2', '2020-01-01'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'sold', '2015-06-15 20:43:07+00', 'https://example.test/lot/subject-2', '2019-01-01'),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', 'ended', '2015-05-24 20:00:00+00', 'https://example.test/lot/subject-1', '2019-01-01');
INSERT INTO public.auction_comments (id, vehicle_id, posted_at, is_seller, bid_amount, comment_text, source_url) VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-10 12:00+00', false, NULL, 'Can''t wait to see the final price .. 40-50 ?', 'https://example.test/lot/subject-2/'),
  ('cccccccc-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 21:00+00', false, NULL, 'Big money for a non ss 327 car', 'https://example.test/lot/subject-2/'),
  ('cccccccc-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-12 12:00+00', true,  NULL, 'It is worth far more than that, @someone_else', 'https://example.test/lot/subject-2/'),
  ('cccccccc-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 20:00+00', false, 45000, 'big money bid', 'https://example.test/lot/subject-2/'),
  ('cccccccc-0000-4000-8000-000000000005', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-11 12:00+00', false, NULL, 'The 65-66 Rondos are the best looking ones', 'https://example.test/lot/subject-2/'),
  ('cccccccc-0000-4000-8000-000000000006', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 21:05+00', false, NULL, '@bob_51 well bought &amp; well presented', 'https://EXAMPLE.test/lot/subject-2?utm=x'),
  ('cccccccc-0000-4000-8000-000000000007', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 20:30+00', false, NULL, 'Big money already', 'https://example.test/lot/subject-2/'),
  -- an earlier listing of the same car, three weeks before: its guess and remark belong to that episode
  ('cccccccc-0000-4000-8000-000000000008', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-05-25 12:00+00', false, NULL, 'I guessed the final price at 45-48, reserve not met', 'https://example.test/lot/subject-1/'),
  ('cccccccc-0000-4000-8000-000000000009', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-05-25 13:00+00', false, NULL, 'would have been well sold at that bid', 'https://example.test/lot/subject-1/'),
  -- a vehicle whose comments carry no page: the date window is the fallback, and the read says so
  ('cccccccc-0000-4000-8000-00000000000a', 'aaaaaaaa-0000-4000-8000-000000000002', '2015-06-18 12:00+00', false, NULL, 'well bought', NULL),
  -- its sale has a date and no end timestamp: a closing-day comment cannot be placed before or after the close
  ('cccccccc-0000-4000-8000-00000000000d', 'aaaaaaaa-0000-4000-8000-000000000002', '2015-06-15 18:00+00', false, NULL, 'strong money', NULL),
  ('cccccccc-0000-4000-8000-00000000000e', 'aaaaaaaa-0000-4000-8000-000000000002', '2015-06-15 10:00+00', false, NULL, 'my final price guess is 8,000-10,000', NULL),
  ('cccccccc-0000-4000-8000-00000000000f', 'aaaaaaaa-0000-4000-8000-000000000002', '2015-06-10 10:00+00', false, NULL, 'I say it will sell for 8,000-10,000', NULL),
  ('cccccccc-0000-4000-8000-00000000000b', 'aaaaaaaa-0000-4000-8000-000000000002', '2012-01-01 12:00+00', false, NULL, 'well sold, years earlier', NULL),
  -- a vehicle whose sold page resolves but carries no comments: another listing's remark inside the dates stays out
  ('cccccccc-0000-4000-8000-00000000000c', 'aaaaaaaa-0000-4000-8000-000000000006', '2015-06-14 12:00+00', false, NULL, 'well bought', 'https://example.test/lot/six-1');

-- ---------------------------------------------------------------------------------------------- fixture: one row a sale
-- Family "Vento" of the same brand. Subject: a 1970 "Vento", manual, 20,000 on 2015-06-15, under every 1970 sale of
-- its then window and inside the 1968-1972 span's prices.
CREATE FUNCTION pg_temp.add_vento(p_model text, p_year integer, p_usd bigint, p_date date, p_source text DEFAULT 'Test House',
                                  p_url text DEFAULT NULL, p_vin text DEFAULT NULL, p_public boolean DEFAULT true)
RETURNS uuid LANGUAGE plpgsql AS $f$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, is_public, vin)
    VALUES (v, 'Testa', p_model, p_year, 'Four-Speed Manual', coalesce(p_url, 'https://example.test/lot/' || v), p_public, p_vin);
  INSERT INTO public.mv_family_sales VALUES (v, 'Testa', '22222222-2222-4222-8222-222222222222', p_model, p_year, p_source, p_usd, p_date);
  RETURN v;
END $f$;
INSERT INTO public.mv_model_family_names VALUES
  ('testa', 'vento', 1, 'Testa', '22222222-2222-4222-8222-222222222222', 'Vento', 'vento', 1960, NULL);
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, vin) VALUES
  ('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', 'Vento', 1970, '4-Speed Manual', 'https://example.test/lot/vento-subject/', NULL),
  -- the subject's sale recorded under a second vehicles row, with a real VIN: the subject's own row still wins
  ('aaaaaaaa-0000-4000-8000-00000000b002', 'Testa', 'Vento', 1970, '4-Speed Manual', 'https://example.test/lot/vento-subject', 'REALVIN0000000001');
INSERT INTO public.mv_family_sales VALUES
  ('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', '22222222-2222-4222-8222-222222222222', 'Vento', 1970, 'Test House', 20000, '2015-06-15'),
  ('aaaaaaaa-0000-4000-8000-00000000b002', 'Testa', '22222222-2222-4222-8222-222222222222', 'Vento', 1970, 'Test House', 20000, '2015-06-15');
INSERT INTO public.test_price_facts (vehicle_id, sold_amount, sold_on, platform, source_url) VALUES
  ('aaaaaaaa-0000-4000-8000-00000000b001', 20000, '2015-06-15', 'testhouse', 'https://example.test/lot/vento-subject/');
-- then window
SELECT count(pg_temp.add_vento('Vento', 1970, 21000 + 1000 * g, date '2015-06-01' - 30 * g)) FROM generate_series(0, 11) g;   -- 12 plain 1970: all above 20,000
SELECT count(pg_temp.add_vento('Vento', 1971, 10000 + 1000 * g, date '2015-06-02' - 30 * g)) FROM generate_series(0, 11) g;   -- 12 plain 1971: 10 below, 1 equal
SELECT count(pg_temp.add_vento('Vento GT', 1972, 50000, date '2015-06-03' - 30 * g)) FROM generate_series(0, 14) g;           -- 15 GT 1972: makes "gt" a variant
CREATE TEMP TABLE vento_ids (k text PRIMARY KEY, id uuid NOT NULL);
GRANT SELECT ON vento_ids TO anon;
-- one Mecum lot under two vehicles rows, its lot id printed with and without the auction code: the row with a VIN survives
INSERT INTO vento_ids SELECT 'mecum_keep', pg_temp.add_vento('Vento', 1970, 25000, '2015-03-01', 'Mecum', 'https://www.mecum.com/lots/536622/1970-testa-vento/', 'REALVIN0000000002');
INSERT INTO vento_ids SELECT 'mecum_drop', pg_temp.add_vento('Vento', 1970, 25000, '2015-03-01', 'Mecum', 'https://www.mecum.com/lots/FL23-536622/1970-testa-vento/');
-- one BaT listing under two vehicles rows and two labels, the page with and without its trailing slash
INSERT INTO vento_ids SELECT 'bat_drop', pg_temp.add_vento('Vento', 1970, 26000, '2015-02-01', 'Bring a Trailer', 'https://bringatrailer.com/listing/1970-testa-vento-7/');
INSERT INTO vento_ids SELECT 'bat_keep', pg_temp.add_vento('Vento GT', 1970, 26000, '2015-02-01', 'Bring a Trailer', 'https://bringatrailer.com/listing/1970-testa-vento-7', 'REALVIN0000000003');
-- two different cars that hammered at the same amount the same day at the same house: both stay
SELECT count(pg_temp.add_vento('Vento', 1970, 27000, '2015-01-15', 'Mecum', 'https://www.mecum.com/lots/60000' || g || '/1970-testa-vento/')) FROM generate_series(1, 2) g;
-- now window
SELECT count(pg_temp.add_vento('Vento', 1970, 30000 + 1000 * g, current_date - 20 * (g + 1))) FROM generate_series(0, 11) g;  -- 12 plain 1970 now
SELECT count(pg_temp.add_vento('Vento', 1971, 15000 + 1000 * g, current_date - 21 * (g + 1))) FROM generate_series(0, 11) g;  -- 12 plain 1971 now
SELECT count(pg_temp.add_vento('Vento', 1970, 5000, current_date + 400));                                                    -- future-dated: in no window
-- the variant floor (15): none of these three words reaches it once hidden rows, repeated sales and future dates are out
SELECT count(pg_temp.add_vento('Vento Zed', 1970, 40000, current_date + 30 + g)) FROM generate_series(0, 14) g;               -- 15 future-dated
SELECT count(pg_temp.add_vento('Vento Hid', 1970, 40000, date '2011-06-01' - 30 * g, 'Test House', NULL, NULL, false)) FROM generate_series(0, 14) g;  -- 15 hidden
SELECT count(pg_temp.add_vento('Vento Dup', 1969, 40000, date '2011-06-01' - 30 * g, 'Mecum', 'https://www.mecum.com/lots/7000' || g || '/1969-testa-vento-dup/')) FROM generate_series(0, 13) g;  -- 14 sales
SELECT count(pg_temp.add_vento('Vento Dup', 1969, 40000, date '2011-06-01', 'Mecum', 'https://www.mecum.com/lots/KC11-70000/1969-testa-vento-dup/'));                                     -- and one of them again
-- one lot recorded under two vehicles rows whose model years sit either side of the trait span (1968-1972): the
-- 1973 row has the VIN and survives, so the 1972 row is no member anywhere and "edge" stays at 14 sales
SELECT count(pg_temp.add_vento('Vento Edge', 1972, 40000, date '2010-06-01' - 30 * g, 'Mecum', 'https://www.mecum.com/lots/8000' || g || '/1972-testa-vento-edge/')) FROM generate_series(0, 13) g;
SELECT count(pg_temp.add_vento('Vento Edge', 1972, 41000, date '2010-07-01', 'Mecum', 'https://www.mecum.com/lots/KC10-81000/1972-testa-vento-edge/'));
SELECT count(pg_temp.add_vento('Vento Edge', 1973, 41000, date '2010-07-01', 'Mecum', 'https://www.mecum.com/lots/81000/1973-testa-vento-edge/', 'REALVIN0000000004'));

-- Family "Largo": 2,100 like sales then, one of them cheaper than the subject. The exact percentile is 0.048, shown as 0.0.
INSERT INTO public.mv_model_family_names VALUES
  ('testa', 'largo', 1, 'Testa', '33333333-3333-4333-8333-333333333333', 'Largo', 'largo', 1960, NULL);
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url) VALUES
  ('aaaaaaaa-0000-4000-8000-00000000c001', 'Testa', 'Largo', 1980, '4-Speed Manual', 'https://example.test/lot/largo-subject');
INSERT INTO public.mv_family_sales VALUES
  ('aaaaaaaa-0000-4000-8000-00000000c001', 'Testa', '33333333-3333-4333-8333-333333333333', 'Largo', 1980, 'Test House', 20000, '2015-06-15');
INSERT INTO public.test_price_facts (vehicle_id, sold_amount, sold_on, platform, source_url) VALUES
  ('aaaaaaaa-0000-4000-8000-00000000c001', 20000, '2015-06-15', 'testhouse', 'https://example.test/lot/largo-subject');
WITH v AS (
  INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url)
  SELECT gen_random_uuid(), 'Testa', 'Largo', 1980, 'Four-Speed Manual', 'https://example.test/lot/largo-' || g
  FROM generate_series(1, 2112) g
  RETURNING id, substring(listing_url FROM 'largo-([0-9]+)$')::integer AS g
)
INSERT INTO public.mv_family_sales
SELECT v.id, 'Testa', '33333333-3333-4333-8333-333333333333', 'Largo', 1980, 'Test House',
       CASE WHEN v.g = 1 THEN 15000 WHEN v.g <= 2100 THEN 30000 + v.g ELSE 40000 + 1000 * v.g END,   -- one cheaper sale then
       CASE WHEN v.g <= 2100 THEN date '2015-06-14' - (v.g % 900) ELSE current_date - 10 * (v.g - 2100) END
FROM v;

-- ---------------------------------------------------------------------------------------------- assertions
DO $t$
DECLARE
  r jsonb; r0 jsonb; g jsonb; n integer; x numeric; skip text; ga text; gm text; gl text;
BEGIN
  SELECT value_text INTO skip FROM public.sale_read_params WHERE param_key = 'variant_skip_pattern';
  SELECT value_text INTO ga FROM public.sale_read_params WHERE param_key = 'gearbox_auto_pattern';
  SELECT value_text INTO gm FROM public.sale_read_params WHERE param_key = 'gearbox_manual_pattern';
  SELECT value_text INTO gl FROM public.sale_read_params WHERE param_key = 'gearbox_label_manual_pattern';
  IF public.sale_read_label_variant('Rondo SS 396', 'rondo', skip) IS DISTINCT FROM 'ss' THEN RAISE EXCEPTION 'variant word: ss expected'; END IF;
  IF public.sale_read_label_variant('Rondo 4-Speed', 'rondo', skip) IS DISTINCT FROM '' THEN RAISE EXCEPTION 'variant word: gearbox word must be skipped'; END IF;
  IF public.sale_read_label_variant('Something Else', 'rondo', skip) IS NOT NULL THEN RAISE EXCEPTION 'variant word: absent phrase is unresolved'; END IF;

  -- gearbox with no transmission field: automated words are read before the speed count
  FOR g IN SELECT * FROM jsonb_array_elements('[
      ["911 Carrera S 7-Speed PDK", "automatic"], ["F430 Spider 6-Speed F1", "automatic"], ["M3 Coupe 7-Speed DCT", "automatic"],
      ["GTI 6-Speed DSG", "automatic"], ["GT-R 6-Speed Dual-Clutch", "automatic"], ["911 Turbo 5-Speed Tiptronic", "automatic"],
      ["M5 7-Speed SMG", "automatic"], ["Mirage 6-Speed Sequential", "automatic"], ["Rondo Automatic", "automatic"],
      ["Rondo 4-Speed", "manual"], ["Rondo 5-Speed Manual", "manual"], ["Rondo", null]]'::jsonb) LOOP
    IF public.sale_read_gearbox(NULL, g->>0, ga, gm, gl) IS DISTINCT FROM (g->>1) THEN
      RAISE EXCEPTION 'gearbox from label %: expected %, got %', g->>0, g->>1, public.sale_read_gearbox(NULL, g->>0, ga, gm, gl);
    END IF;
  END LOOP;
  IF public.sale_read_gearbox('Six-Speed F1 Automated Manual', 'F430', ga, gm, gl) <> 'automatic'
     OR public.sale_read_gearbox('Muncie M21', 'Rondo SS', ga, gm, gl) <> 'manual'
     OR public.sale_read_gearbox('Four-Speed Manual', 'Rondo Automatic', ga, gm, gl) <> 'manual'
     OR public.sale_read_gearbox('unknown', '911 7-Speed PDK', ga, gm, gl) <> 'automatic' THEN
    RAISE EXCEPTION 'gearbox: the transmission field is read first, automated words before manual ones';
  END IF;
  IF public.sale_read_url_key('https://WWW.Example.test/lot/subject-2/?a=1#x') <> 'example.test/lot/subject-2' THEN
    RAISE EXCEPTION 'url key wrong: %', public.sale_read_url_key('https://WWW.Example.test/lot/subject-2/?a=1#x');
  END IF;
  IF (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 75::numeric) <> 'on_the_money'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 75.1::numeric) <> 'over'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 24.9::numeric) <> 'under'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 25::numeric) <> 'on_the_money' THEN
    RAISE EXCEPTION 'verdict ranges do not cover the quartile edges';
  END IF;

  -- the members gate is the same for every caller: as the owner role, hidden and deleted members still stay out
  SELECT count(*) INTO n FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant_gearbox', 'then');
  IF n <> 12 THEN RAISE EXCEPTION 'owner role: members(then) should cite 12 rows, got %', n; END IF;

  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  r0 := r;

  -- one sale fact: amount, date and page from vehicle_price_facts, though the fold dates the sale five days later
  IF r #>> '{sale,price}' <> '47000' OR r #>> '{sale,sold_on}' <> '2015-06-15' OR r #>> '{sale,venue_slug}' <> 'testhouse'
     OR r #>> '{sale,event_id}' <> 'bbbbbbbb-0000-4000-8000-000000000002' OR r #>> '{sale,currency}' <> 'USD'
     OR r #>> '{sale,fold_sold_on}' <> '2015-06-20' OR NOT (r->'unknowns' ? 'fold_sale_date_differs')
     OR r #>> '{sale,source}' <> 'vehicle_price_facts' OR r #>> '{sale,sold_basis}' <> 'status' THEN
    RAISE EXCEPTION 'sale block wrong: % / %', r->'sale', r->'unknowns';
  END IF;
  IF r #>> '{subject,gearbox}' <> 'manual' OR r #>> '{subject,label_variant}' <> 'plain' THEN
    RAISE EXCEPTION 'subject traits wrong: %', r->'subject';
  END IF;

  -- nearest rung decides: 12 plain manual 1965 sales, 9 below 47,000. The private member, the deleted member, the
  -- under-floor row, the row before the window and the row after the fact's date are never counted.
  IF r #>> '{verdict_then,rung_key}' <> 'year_variant_gearbox' OR (r #>> '{verdict_then,n}')::int <> 12
     OR (r #>> '{verdict_then,pct}')::numeric <> 75.0 OR r #>> '{verdict_then,label}' <> 'on_the_money'
     OR r #>> '{verdict_then,rule_id}' <> 'quartile_v1_on' OR r #>> '{verdict_then,condition}' <> 'unmeasured' THEN
    RAISE EXCEPTION 'verdict wrong: %', r->'verdict_then';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_variant';
  IF (g->>'n_before')::int <> 22 THEN RAISE EXCEPTION 'year_variant should hold 12 manual + 10 automatic plain sales: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_gearbox';
  IF (g->>'n_before')::int <> 32 THEN RAISE EXCEPTION 'year_gearbox should hold 12 plain + 20 SS manual sales: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year';
  IF (g->>'n_before')::int <> 42 OR (g->>'p75_before')::numeric >= 900000 THEN RAISE EXCEPTION 'year should hold 42 public sales: %', g; END IF;
  -- the widest rung holds no trait, so its members are outside the trait span's reach: still no hidden or deleted row
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'family';
  IF (g->>'n_before')::int <> 42 OR (g->>'n_now')::int <> 16 THEN RAISE EXCEPTION 'family rung counts a hidden or deleted member: %', g; END IF;
  IF jsonb_array_length(r->'rungs') <> 8 OR (SELECT count(*) FROM jsonb_array_elements(r->'rungs') e WHERE (e->>'decides')::boolean) <> 1 THEN
    RAISE EXCEPTION 'every rung is returned and exactly one decides';
  END IF;

  -- cited rows reproduce the verdict's n, on the same sale date, and never cite a hidden, deleted or late row
  SELECT count(*) INTO n FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', r #>> '{verdict_then,rung_key}', 'then');
  IF n <> (r #>> '{verdict_then,n}')::int THEN RAISE EXCEPTION 'members(then) cite % rows, the verdict counted %', n, r #>> '{verdict_then,n}'; END IF;
  FOR g IN SELECT e FROM jsonb_array_elements(r->'rungs') e LOOP
    IF (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', g->>'rung_key', 'then')) <> (g->>'n_before')::int
       OR (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', g->>'rung_key', 'now')) <> (g->>'n_now')::int THEN
      RAISE EXCEPTION 'cited rows do not reproduce the counts of rung %', g;
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'family', 'then') m
             WHERE m.price >= 900000 OR m.price < 500 OR m.page IS NULL OR m.sold_on < date '2012-06-15' OR m.sold_on > date '2015-06-14') THEN
    RAISE EXCEPTION 'members cite a hidden, deleted, under-floor, pageless or out-of-window row';
  END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'family', 'now') m WHERE m.price >= 900000) THEN
    RAISE EXCEPTION 'members(now) cite a hidden row';
  END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant_gearbox', 'sideways')) THEN
    RAISE EXCEPTION 'an unknown window cites nothing';
  END IF;

  -- worth now: the deciding rung has 4 sales now (thin), so the nearest rung with 10 now carries the rank
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_variant_gearbox';
  IF (g->>'eligible_now')::boolean OR (g->>'n_now')::int <> 4 OR g->>'rank_held_now' IS NOT NULL THEN
    RAISE EXCEPTION 'thin now window must not carry a figure: %', g;
  END IF;
  IF r #>> '{worth_now,mid_rung_key}' <> 'span_variant_gearbox' OR r #>> '{worth_now,method}' <> 'rank_held' THEN
    RAISE EXCEPTION 'worth_now mid rung wrong: %', r->'worth_now';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'span_variant_gearbox';
  SELECT round(percentile_cont((g->>'pct_then')::numeric / 100.0) WITHIN GROUP (ORDER BY m.price)::numeric, -2) INTO x
  FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'span_variant_gearbox', 'now') m;
  IF (g->>'n_now')::int <> 16 OR (g->>'rank_held_now')::numeric IS DISTINCT FROM x OR (r #>> '{worth_now,mid}')::numeric IS DISTINCT FROM x THEN
    RAISE EXCEPTION 'rank held must equal the same percentile of the cited now rows: % vs % / %', x, g, r->'worth_now';
  END IF;
  IF NOT ((r #>> '{worth_now,low}')::numeric <= x AND x <= (r #>> '{worth_now,high}')::numeric) THEN
    RAISE EXCEPTION 'worth_now range must contain its mid: %', r->'worth_now';
  END IF;
  IF r #>> '{worth_now,index}' <> 'unbuilt' OR r #> '{worth_now,index_held}' <> 'null'::jsonb
     OR r #>> '{worth_now,index_held_reason}' <> 'no_index' OR NOT (r->'unknowns' ? 'index_held') THEN
    RAISE EXCEPTION 'no index: index_held must be null with its reason: %', r->'worth_now';
  END IF;

  -- remarks belong to the sold listing's page: the earlier listing's guess and remark stay out; guess before close,
  -- remark after close, seller flagged, bids and cue-less ranges out, handles scrubbed
  IF r #>> '{remarks,bound_by}' <> 'source_url' OR r #>> '{remarks,episode_page}' <> 'example.test/lot/subject-2'
     OR (r->'unknowns' ? 'remark_episode') THEN
    RAISE EXCEPTION 'remarks not bound to the sold listing: %', r->'remarks';
  END IF;
  IF (r #>> '{remarks,n_comments}')::int <> 6 OR (r #>> '{remarks,n_bids}')::int <> 1 OR r #>> '{remarks,method}' <> 'phrase_rule'
     OR (r #>> '{remarks,n_on_other_pages}')::int <> 2 THEN
    RAISE EXCEPTION 'remark counts wrong: %', r->'remarks';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000001';
  IF g->>'kind' <> 'guess' OR (g->>'low')::numeric <> 40000 OR (g->>'high')::numeric <> 50000 OR g->>'stance' <> 'fair'
     OR (g->>'after_close')::boolean IS DISTINCT FROM false OR g->'standing_bid' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'guess item wrong: %', g;
  END IF;
  -- the close instant is the sold event's end timestamp (20:43:07), not the sale date: a comment at 20:30 that day is
  -- before the close, one at 21:00 is after it, and each is read against the bid standing when it was made
  IF r #>> '{remarks,close_basis}' <> 'event_end_timestamp' OR (r #>> '{remarks,closed_at}')::timestamptz <> timestamptz '2015-06-15 20:43:07+00'
     OR (r->'unknowns' ? 'close_instant') THEN
    RAISE EXCEPTION 'close instant wrong: %', r->'remarks';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000007';
  IF g->>'stance' <> 'high' OR (g->>'after_close')::boolean IS DISTINCT FROM false OR (g->>'standing_bid')::numeric <> 45000 THEN
    RAISE EXCEPTION 'a closing-day remark before the hammer must read after_close false at its standing bid: %', g;
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000002';
  IF g->>'kind' <> 'remark' OR g->>'stance' <> 'high' OR (g->>'after_close')::boolean IS DISTINCT FROM true
     OR (g->>'standing_bid')::numeric <> 45000 THEN RAISE EXCEPTION 'post-close remark wrong: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000003';
  IF NOT (g->>'is_seller')::boolean OR g->>'stance' <> 'low' OR g->>'excerpt' LIKE '%someone_else%' THEN RAISE EXCEPTION 'seller claim wrong: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000006';
  IF g->>'stance' <> 'low' OR g->>'excerpt' LIKE '%bob_51%' OR g->>'excerpt' LIKE '%&amp;%' THEN RAISE EXCEPTION 'handle scrub or stance wrong: %', g; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r #> '{remarks,items}') e
             WHERE e->>'comment_id' IN ('cccccccc-0000-4000-8000-000000000004', 'cccccccc-0000-4000-8000-000000000005',
                                        'cccccccc-0000-4000-8000-000000000008', 'cccccccc-0000-4000-8000-000000000009')) THEN
    RAISE EXCEPTION 'a bid, a cue-less number range or another listing''s comment became a remark: %', r #> '{remarks,items}';
  END IF;
  IF (r #> '{remarks,stance_counts}') <> '{"fair": 1, "high": 2, "low": 1}'::jsonb THEN
    RAISE EXCEPTION 'stance counts leave the seller out: %', r #> '{remarks,stance_counts}';
  END IF;

  -- honest unknowns
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000002');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'family') OR r #>> '{sale,price}' <> '9000' OR r->'worth_now'->>'mid' IS NOT NULL
     OR r #>> '{worth_now,index_held_reason}' <> 'no_family' THEN
    RAISE EXCEPTION 'a sale outside every named family is unknown, with its sale kept: %', r;
  END IF;
  -- no page binds its comments: the date window is used, and said
  IF r #>> '{remarks,bound_by}' <> 'date_window' OR NOT (r->'unknowns' ? 'remark_episode') OR (r #>> '{remarks,n_items}')::int <> 3 THEN
    RAISE EXCEPTION 'date-window fallback wrong: % / %', r->'remarks', r->'unknowns';
  END IF;
  -- only a sale date is known: after_close is true or false more than a day clear of it, NULL on the closing day, with
  -- the reason; a closing-day guess is not counted as a guess, one from days before is
  IF r #>> '{remarks,close_basis}' <> 'sale_date_only' OR r #> '{remarks,closed_at}' <> 'null'::jsonb OR NOT (r->'unknowns' ? 'close_instant')
     OR r #>> '{remarks,items,0,comment_id}' <> 'cccccccc-0000-4000-8000-00000000000f' OR r #>> '{remarks,items,0,kind}' <> 'guess'
     OR r #> '{remarks,items,0,after_close}' <> 'false'::jsonb
     OR r #>> '{remarks,items,1,comment_id}' <> 'cccccccc-0000-4000-8000-00000000000d' OR r #> '{remarks,items,1,after_close}' <> 'null'::jsonb
     OR r #>> '{remarks,items,2,comment_id}' <> 'cccccccc-0000-4000-8000-00000000000a' OR r #> '{remarks,items,2,after_close}' <> 'true'::jsonb THEN
    RAISE EXCEPTION 'date-only close must not guess after_close: %', r->'remarks';
  END IF;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000003');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'family') OR jsonb_array_length(r->'rungs') <> 0
     OR EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000003', 'family', 'now')) THEN
    RAISE EXCEPTION 'a subject the caller cannot read gets no ladder and no cited rows: %', r;
  END IF;
  -- a resolved sold page with no comments of its own: nothing is borrowed from the car's other listing
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000006');
  IF r #>> '{remarks,bound_by}' <> 'source_url' OR r #>> '{remarks,episode_page}' <> 'example.test/lot/six-2'
     OR (r #>> '{remarks,n_comments}')::int <> 0 OR (r #>> '{remarks,n_items}')::int <> 0 OR (r->'unknowns' ? 'remark_episode')
     OR (r #>> '{remarks,n_on_other_pages}')::int <> 1 THEN
    RAISE EXCEPTION 'a resolved page without comments must return none: % / %', r->'remarks', r->'unknowns';
  END IF;
  -- the fold's amount disagrees with the sale fact: the fact is shown, the currency is not asserted, and the amount is
  -- not ranked against the ladder's USD sales, though its then window holds enough of them
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000004');
  IF r #>> '{sale,price}' <> '47000' OR r #>> '{sale,fold_usd}' <> '60000' OR r #> '{sale,currency}' <> 'null'::jsonb
     OR NOT (r->'unknowns' ? 'currency') OR r #>> '{verdict_then,label}' <> 'unknown' OR jsonb_array_length(r->'rungs') <> 0
     OR r->'worth_now'->>'mid' IS NOT NULL OR r #>> '{worth_now,index_held_reason}' <> 'currency' THEN
    RAISE EXCEPTION 'an amount that disagrees with the fold must not be ranked: % / % / %', r->'sale', r->'verdict_then', r->'unknowns';
  END IF;
  IF (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000004', 'year_variant_gearbox', 'then')) < 10 THEN
    RAISE EXCEPTION 'fixture: vehicle 4 needs like sales in its window for the test above to mean anything';
  END IF;
  -- an admitted sale whose amount the fact withholds: the fold's amount never stands in, though the fold has one and
  -- the window holds enough like sales
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000005');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'sale_amount_withheld') OR r #> '{sale,price}' <> 'null'::jsonb
     OR r #>> '{sale,sold_on}' <> '2016-02-01' OR r #>> '{sale,fold_usd}' <> '47000' OR jsonb_array_length(r->'rungs') <> 0
     OR r->'worth_now' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'a withheld amount must not be replaced by the fold: %', r;
  END IF;
  -- a sale the fact no longer admits (corrected to reserve-not-met) while the stale fold still carries it
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000007');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'sale_not_admitted') OR r->'sale' <> 'null'::jsonb
     OR jsonb_array_length(r->'rungs') <> 0 OR r->'worth_now' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'a rejected sale must not be read off the stale fold: %', r;
  END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000007', 'family', 'then')) THEN
    RAISE EXCEPTION 'a rejected sale has no then window to cite';
  END IF;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-00000000ffff');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'sale') THEN RAISE EXCEPTION 'no sale: unknown expected: %', r; END IF;

  -- ---------------------------------------------------------------------------------- one row a sale (family Vento)
  IF public.sale_read_sale_key('https://www.mecum.com/lots/FL23-536622/1970-testa-vento/') <> 'mecum:536622'
     OR public.sale_read_sale_key('https://www.mecum.com/lots/536622/1970-testa-vento/') <> 'mecum:536622'
     OR public.sale_read_sale_key('https://bringatrailer.com/listing/1970-testa-vento-7/')
        <> public.sale_read_sale_key('https://bringatrailer.com/listing/1970-testa-vento-7')
     OR public.sale_read_sale_key('  ') IS NOT NULL THEN
    RAISE EXCEPTION 'sale key: one lot must have one key';
  END IF;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-00000000b001');
  -- the Mecum pair is one member; the BaT pair is one member and sits in the GT variant only; the two different cars
  -- at one amount on one day both stay. 12 + 1 + 2 plain 1970 sales, all above 20,000.
  IF r #>> '{verdict_then,rung_key}' <> 'year_variant_gearbox' OR (r #>> '{verdict_then,n}')::int <> 15
     OR (r #>> '{verdict_then,pct}')::numeric <> 0 OR r #>> '{verdict_then,label}' <> 'under' THEN
    RAISE EXCEPTION 'one row a sale: verdict wrong: % / %', r->'verdict_then', r->'rungs';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_gearbox';
  IF (g->>'n_before')::int <> 16 THEN RAISE EXCEPTION 'the two-label sale must be counted once across variants: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'span';
  IF (g->>'n_before')::int <> 43 OR (g->>'n_now')::int <> 24 THEN RAISE EXCEPTION 'span counts a repeated or future-dated sale: %', g; END IF;
  IF (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'year_variant_gearbox', 'then')) <> 15
     OR EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'family', 'then') m
                WHERE m.vehicle_id IN ((SELECT i.id FROM vento_ids i WHERE i.k = 'mecum_drop'), (SELECT i.id FROM vento_ids i WHERE i.k = 'bat_drop')))
     OR (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'family', 'then') m
         WHERE m.vehicle_id IN ((SELECT i.id FROM vento_ids i WHERE i.k = 'mecum_keep'), (SELECT i.id FROM vento_ids i WHERE i.k = 'bat_keep'))) <> 2
     OR EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'family', 'then') m
                GROUP BY m.venue, m.sold_on, m.price, public.sale_read_sale_key(m.page) HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'cited rows repeat a sale or keep the wrong row';
  END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'year_variant', 'then') m
             WHERE m.vehicle_id = (SELECT i.id FROM vento_ids i WHERE i.k = 'bat_keep')) THEN
    RAISE EXCEPTION 'the two-label sale sits in the plain variant though its surviving row is a GT';
  END IF;
  FOR g IN SELECT e FROM jsonb_array_elements(r->'rungs') e LOOP
    IF (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', g->>'rung_key', 'then')) <> (g->>'n_before')::int
       OR (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', g->>'rung_key', 'now')) <> (g->>'n_now')::int THEN
      RAISE EXCEPTION 'one row a sale: cited rows do not reproduce the counts of rung %', g;
    END IF;
  END LOOP;
  -- the subject's own second row is never a comparable of the subject; to any other subject the two rows are one sale
  IF EXISTS (SELECT 1 FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', '22222222-2222-4222-8222-222222222222',
                                                         date '2015-06-15', date '2015-06-15', 1970, 2, false))
     OR (SELECT count(*) FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-00000000ffff', 'Testa', '22222222-2222-4222-8222-222222222222',
                                                            date '2015-06-15', date '2015-06-15', 1970, 2, false)) <> 1 THEN
    RAISE EXCEPTION 'the subject''s second row must not be its own comparable';
  END IF;
  -- the variant floor counts members: "gt" (15 + 1 sales) is a variant; "zed" (15 future-dated), "hid" (15 hidden)
  -- and "dup" (15 rows, 14 sales) are not
  IF (SELECT s.common_words FROM public.sale_read_subject('aaaaaaaa-0000-4000-8000-00000000b001') s) IS DISTINCT FROM ARRAY['gt'] THEN
    RAISE EXCEPTION 'variant floor counts a future-dated, hidden or repeated sale: %',
      (SELECT s.common_words FROM public.sale_read_subject('aaaaaaaa-0000-4000-8000-00000000b001') s);
  END IF;
  -- one lot under a 1972 row and a 1973 row: the variant floor and the ladder keep the same row (the 1973 one), so
  -- the floor does not count the 1972 row the ladder dropped, and the sale is one member of the family
  IF (SELECT count(*) FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', '22222222-2222-4222-8222-222222222222',
                                                         date '2010-07-01', date '2010-07-01', 1970, 2, true)) <> 0
     OR (SELECT count(*) FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', '22222222-2222-4222-8222-222222222222',
                                                            date '2010-07-01', date '2010-07-01', 1970, 2, false) m WHERE m.model_year = 1973) <> 1
     OR (SELECT count(*) FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-00000000b001', 'Testa', '22222222-2222-4222-8222-222222222222',
                                                            date '2010-07-01', date '2010-07-01', 1970, 2, false)) <> 1 THEN
    RAISE EXCEPTION 'a sale recorded either side of the trait span must keep one row for the floor and the ladder alike';
  END IF;
  -- now ends today: the 5,000 sale dated 400 days ahead is in no count and is not the bound
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_variant_gearbox';
  IF (g->>'n_now')::int <> 12 OR (g->>'rank_bound_now')::numeric <> 30000 OR (g->>'newest_now')::date > current_date THEN
    RAISE EXCEPTION 'a future-dated sale reached the now window: %', g;
  END IF;
  -- a rank is carried only from inside the then window's prices: the 1970 rungs hold the sale under every like sale,
  -- so they return a bound and stay out of worth_now; the span rungs (10 below, 1 equal of 27) carry
  IF g->>'rank_extreme' <> 'below' OR (g->>'rank_carried')::boolean OR g->>'rank_held_now' IS NOT NULL OR NOT (g->>'eligible_now')::boolean THEN
    RAISE EXCEPTION 'a rung with the sale under every like sale must not carry a rank: %', g;
  END IF;
  IF r #>> '{worth_now,mid_rung_key}' <> 'span_variant_gearbox'
     OR r #> '{worth_now,rungs_used}' <> '["span_variant_gearbox", "span_variant", "span"]'::jsonb
     OR (r #>> '{worth_now,low}')::numeric <= 15000
     OR r #>> '{worth_now,bound,kind}' <> 'at_most' OR (r #>> '{worth_now,bound,value}')::numeric <> 30000
     OR r #>> '{worth_now,bound,rung_key}' <> 'year_variant_gearbox' OR (r->'unknowns' ? 'rank_outside_cohort') THEN
    RAISE EXCEPTION 'worth_now must leave edge rungs out of its range and return the bound: % / %', r->'worth_now', r->'unknowns';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'span_variant_gearbox';
  SELECT round(percentile_cont((g->>'pct_then')::numeric / 100.0) WITHIN GROUP (ORDER BY m.price)::numeric, -2) INTO x
  FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-00000000b001', 'span_variant_gearbox', 'now') m;
  IF (g->>'n_before')::int <> 27 OR (g->>'pct_then')::numeric <> 38.9 OR NOT (g->>'rank_carried')::boolean
     OR (r #>> '{worth_now,mid}')::numeric IS DISTINCT FROM x THEN
    RAISE EXCEPTION 'the nearest rung that carries its rank gives the mid: % vs % / %', x, g, r->'worth_now';
  END IF;
  RESET ROLE;

  -- a cohort of thousands: one cheaper sale of 2,100 is 0.048%, shown as 0.0. The sale is inside the cohort's prices,
  -- so the rank is carried and no bound is returned
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-00000000c001');
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE (e->>'decides')::boolean;
  IF (g->>'n_before')::int <> 2100 OR (g->>'pct_then')::numeric <> 0.0 OR g->>'rank_extreme' IS NOT NULL
     OR NOT (g->>'rank_carried')::boolean OR g->>'rank_held_now' IS NULL OR r #> '{worth_now,bound}' <> 'null'::jsonb
     OR r #>> '{worth_now,mid}' IS NULL OR (r->'unknowns' ? 'rank_outside_cohort') THEN
    RAISE EXCEPTION 'a sale inside a large cohort''s prices must carry its rank though its percentile shows 0.0: % / %', g, r->'worth_now';
  END IF;
  RESET ROLE;

  -- with every rung at the edge there is no figure, only the bound, and the read says so
  UPDATE public.sale_read_params SET value_num = 50 WHERE param_key = 'rank_carry_min_pct';
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-00000000b001');
  IF r #> '{worth_now,mid}' <> 'null'::jsonb OR r #> '{worth_now,low}' <> 'null'::jsonb OR r #>> '{worth_now,bound,kind}' <> 'at_most'
     OR NOT (r->'unknowns' ? 'rank_outside_cohort') OR NOT (r->'unknowns' ? 'worth_now') OR r #>> '{verdict_then,label}' <> 'under' THEN
    RAISE EXCEPTION 'no rung carries: worth_now must be a bound only: % / %', r->'worth_now', r->'unknowns';
  END IF;
  RESET ROLE;
  UPDATE public.sale_read_params SET value_num = 0 WHERE param_key = 'rank_carry_min_pct';
  SET LOCAL ROLE anon;
  RESET ROLE;

  -- the index path of the members gate gives the same ladder and the same cited rows as the by-key path: ten members
  -- carry a make the index cannot match and are found by key; the hidden and deleted ones are in neither
  UPDATE public.sale_read_params SET value_num = 1 WHERE param_key = 'member_gate_index_min_n';
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  IF r->'rungs' IS DISTINCT FROM r0->'rungs' OR r->'verdict_then' IS DISTINCT FROM r0->'verdict_then' THEN
    RAISE EXCEPTION 'index path and by-key path disagree: % vs %', r->'rungs', r0->'rungs';
  END IF;
  IF (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'family', 'then')) <> 42
     OR (SELECT count(*) FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant', 'then')) <> 22
     OR EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'family', 'then') m WHERE m.price >= 900000) THEN
    RAISE EXCEPTION 'index path cites a hidden member or loses one';
  END IF;
  RESET ROLE;
  UPDATE public.sale_read_params SET value_num = 3000 WHERE param_key = 'member_gate_index_min_n';

  -- a 12-month change with no series cannot carry a sale: index_held stays null, the change is returned beside it
  INSERT INTO public.test_index VALUES ('Testa', '11111111-1111-4111-8111-111111111111', jsonb_build_object(
    'period_kind', NULL, 'fitted_at', now(), 'floor', jsonb_build_object('flat_within', 0.05), 'series', '[]'::jsonb,
    'change', jsonb_build_object('method', 'hedonic_v1', 'change_12m', 0.0442, 'lo', -0.0395, 'hi', 0.1352, 'verdict', 'too few to tell',
                                 'pairs', 10, 'n_last12', 230, 'n_prior12', 209,
                                 'chips', jsonb_build_array(jsonb_build_object('key', '1960s', 'kind', 'decade', 'change', 0.0377, 'lo', -0.0556, 'hi', 0.1402,
                                                                               'verdict', 'too few to tell')))));
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  IF r #>> '{worth_now,index}' <> 'change_only' OR r #> '{worth_now,index_held}' <> 'null'::jsonb
     OR r #>> '{worth_now,index_held_reason}' <> 'no_series' OR (r #>> '{worth_now,index_12m,change}')::numeric <> 0.0442
     OR (r #>> '{worth_now,index_12m,chip,change}')::numeric <> 0.0377 OR (r #>> '{worth_now,index_12m,repeat_sale_pairs}')::int <> 10 THEN
    RAISE EXCEPTION 'change-only index wrong: %', r->'worth_now';
  END IF;
  RESET ROLE;

  -- a series that starts after the sale cannot carry it either
  UPDATE public.test_index SET body = body || jsonb_build_object('period_kind', 'quarter', 'series', jsonb_build_array(
      jsonb_build_object('period_start', '2020-01-01', 'index_usd', 20000, 'lo_usd', 19000, 'hi_usd', 21000, 'n', 30),
      jsonb_build_object('period_start', date_trunc('quarter', now())::date, 'index_usd', 30000, 'lo_usd', 28000, 'hi_usd', 32000, 'n', 40)));
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  IF r #> '{worth_now,index_held}' <> 'null'::jsonb OR r #>> '{worth_now,index_held_reason}' <> 'series_does_not_cover_sale' THEN
    RAISE EXCEPTION 'a series that misses the sale period must not carry the sale: %', r->'worth_now';
  END IF;
  RESET ROLE;

  -- a fitted series that spans the sale and today carries the sale, beside rank held and apart from it
  UPDATE public.test_index SET body = body || jsonb_build_object('period_kind', 'quarter', 'series', jsonb_build_array(
      jsonb_build_object('period_start', '2015-04-01', 'index_usd', 20000, 'lo_usd', 19000, 'hi_usd', 21000, 'n', 30),
      jsonb_build_object('period_start', date_trunc('quarter', now())::date, 'index_usd', 30000, 'lo_usd', 28000, 'hi_usd', 32000, 'n', 40)));
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  IF r #>> '{worth_now,index}' <> 'fitted' OR (r #>> '{worth_now,index_held,mid}')::numeric <> 70500
     OR (r #>> '{worth_now,index_held,low}')::numeric <> 62700 OR (r #>> '{worth_now,index_held,high}')::numeric <> 79200
     OR (r #>> '{worth_now,index_held,change}')::numeric <> 0.5 OR (r #>> '{worth_now,index_held,n}')::int <> 40
     OR r #>> '{worth_now,index_held,verdict}' <> 'up' OR r #>> '{worth_now,index_held,method}' <> 'hedonic_v1'
     OR (r->'unknowns' ? 'index_held') OR r #>> '{worth_now,method}' <> 'rank_held'
     OR (r #>> '{worth_now,mid}')::numeric = 70500 THEN
    RAISE EXCEPTION 'index held wrong or blended into rank held: %', r->'worth_now';
  END IF;
  RESET ROLE;
END
$t$;
-- a large family answers inside the statement timeout (20261223120000). The planner sees one row per brand and family on
-- both sides, as it does live; a nested loop over 15,000 members and 15,000 cars does not finish in the time allowed.
CREATE INDEX ON public.mv_family_sales (brand, family_key, sale_date);
CREATE INDEX ON public.vehicles (lower(make), year) INCLUDE (id) WHERE is_public AND deleted_at IS NULL;
INSERT INTO public.vehicles (id, make, model, year)
SELECT md5('bulk' || i)::uuid, 'Bulk', 'Mass', 1960 + i % 40 FROM generate_series(1, 15000) i
UNION ALL SELECT md5('other' || i)::uuid, 'Other' || i, 'One', 1970 FROM generate_series(1, 3000) i;
INSERT INTO public.mv_family_sales (vehicle_id, brand, family_key, model, year, source, usd, sale_date)
SELECT v.id, v.make, CASE v.make WHEN 'Bulk' THEN 'mass' ELSE v.make END, v.model, v.year, 'bat',
       10000 + row_number() OVER (ORDER BY v.id), date '2025-01-01'
  FROM public.vehicles v WHERE v.make = 'Bulk' OR v.make LIKE 'Other%';
ANALYZE public.vehicles; ANALYZE public.mv_family_sales;
SET statement_timeout = '4s';
DO $t$
DECLARE n bigint;
BEGIN
  SELECT count(*) INTO n FROM public.sale_read_fold_members(md5('bulk1')::uuid, 'Bulk', 'mass', '2024-01-01', '2026-01-01', 1961, 2, false);
  IF n <> 14999 THEN RAISE EXCEPTION 'large family: % members, expected 14999', n; END IF;
END
$t$;
RESET statement_timeout;
-- 20261225021500 returns the rows the definition before it returned, for every family, subject year and window, with the
-- span on and off, by id and through the make and year index. The gearbox may be NULL only where neither caller reads it.
-- Members hidden since the fold refreshed sit both inside the trait span (one page read each) and outside it (index only).
INSERT INTO public.vehicles (id, make, model, year, transmission, is_public, deleted_at) VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'Testa', 'Rondo', 1990, 'Automatic', false, NULL),
  ('cccccccc-0000-4000-8000-000000000002', 'Testa', 'Rondo', 1990, 'Automatic', true, now()),
  ('cccccccc-0000-4000-8000-000000000003', 'Testa', 'Rondo', 1990, 'Automatic', true, NULL);
INSERT INTO public.mv_family_sales
SELECT v.id, 'Testa', '11111111-1111-4111-8111-111111111111', v.model, v.year, 'Test House', 50000 + v.n, date '2014-02-02'
  FROM (SELECT id, model, year, row_number() OVER (ORDER BY id) AS n FROM public.vehicles WHERE id::text LIKE 'cccccccc-%') v;
DO $t$
DECLARE a record; ix numeric; compared bigint := 0; hidden bigint; n bigint; d bigint;
BEGIN
  SELECT count(*) INTO n FROM public.sale_read_fold_members('aaaaaaaa-0000-4000-8000-000000000001', 'Testa',
    '11111111-1111-4111-8111-111111111111', date '2014-02-02', date '2014-02-02', 1965, 2, false) m
   WHERE m.vehicle_id::text LIKE 'cccccccc-%';
  IF n <> 1 THEN RAISE EXCEPTION 'outside the trait span % of 3 members came back, only 1 is public and present', n; END IF;
  FOREACH ix IN ARRAY ARRAY[0, 1000000]::numeric[] LOOP
    INSERT INTO public.sale_read_params (param_key, value_num, note) VALUES ('member_gate_index_min_n', ix, 'contract')
      ON CONFLICT (param_key) DO UPDATE SET value_num = EXCLUDED.value_num;
    FOR a IN SELECT s.*, w.f, w.t, o.span_only
               FROM (SELECT DISTINCT ON (brand, family_key, year) vehicle_id, brand, family_key, year
                       FROM public.mv_family_sales WHERE brand = 'Testa' ORDER BY brand, family_key, year, vehicle_id) s
               CROSS JOIN (VALUES (date '-infinity', current_date), (date '2012-06-15', date '2015-06-14')) w(f, t)
               CROSS JOIN (VALUES (true), (false)) o(span_only) LOOP
      WITH o AS (SELECT p.vehicle_id, p.model_year, p.model, p.sold_on, p.price, p.venue, p.in_span,
                        CASE WHEN p.in_span AND NOT a.span_only THEN p.transmission END AS gearbox
                   FROM public.prior_fold_members(a.vehicle_id, a.brand, a.family_key, a.f, a.t, a.year, 2, a.span_only) p),
           w AS (SELECT p.vehicle_id, p.model_year, p.model, p.sold_on, p.price, p.venue, p.in_span,
                        CASE WHEN p.in_span AND NOT a.span_only THEN p.transmission END AS gearbox
                   FROM public.sale_read_fold_members(a.vehicle_id, a.brand, a.family_key, a.f, a.t, a.year, 2, a.span_only) p)
      SELECT (SELECT count(*) FROM o), (SELECT count(*) FROM ((TABLE o EXCEPT ALL TABLE w) UNION ALL (TABLE w EXCEPT ALL TABLE o)) x)
        INTO n, d;
      IF d <> 0 THEN RAISE EXCEPTION 'index minimum %, %: % rows differ from the definition before', ix, a, d; END IF;
      compared := compared + n;
    END LOOP;
  END LOOP;
  IF compared < 1000 THEN RAISE EXCEPTION 'only % rows compared', compared; END IF;
  RAISE NOTICE 'compared % rows with the definition before', compared;
END
$t$;
SELECT 'ok' AS vehicle_sale_read;
