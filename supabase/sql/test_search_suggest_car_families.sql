-- Contract for 20261213151900_search_suggest_car_families_of_non_auto_makes in a fresh database: a make on the
-- non-auto list keeps its car families in the search suggestions; its motorcycle families, makes with no car
-- family, and a heavy-truck make's trucks stay out.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
\set ON_ERROR_STOP on
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  aliases text[], is_active boolean);
CREATE TABLE public.canonical_make_labels (make_l text PRIMARY KEY, display_name text);
CREATE TABLE public.non_auto_makes_excluded (make text, category text);
CREATE TABLE public.mv_vehicle_name_dictionary (make_l text, model_l text, name_l text, vehicles bigint);
CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text, model text, sold bigint, usd bigint);
CREATE TABLE public.model_name_decodes (brand text, family_key text, model_key text, family text, sub_model text, sub_model_key text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, model text, canonical_vehicle_type text);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid REFERENCES public.vehicles (id), brand text, family_id uuid, family text,
  model_key text, sold_amount numeric);
CREATE TABLE public.search_suggest (category text NOT NULL, key text COLLATE "C" NOT NULL, label text NOT NULL, value text NOT NULL,
  count bigint NOT NULL, PRIMARY KEY (category, key, value));

INSERT INTO public.canonical_makes (canonical_name, display_name, aliases, is_active) VALUES
  ('suzuki', 'Suzuki', '{}', true), ('yamaha', 'Yamaha', '{}', true), ('peterbilt', 'Peterbilt', '{}', true), ('ford', 'Ford', '{}', true);
INSERT INTO public.mv_vehicle_name_dictionary VALUES ('suzuki', 'samurai', 'suzuki samurai', 900), ('yamaha', 'rd350', 'yamaha rd350', 500),
  ('peterbilt', '359', 'peterbilt 359', 40), ('ford', 'bronco', 'ford bronco', 7000);
INSERT INTO public.non_auto_makes_excluded VALUES ('SUZUKI', 'motorcycle'), ('YAMAHA', 'motorcycle'), ('PETERBILT', 'heavy_truck');

-- families: (brand, family id, label, vehicle type, sold rows)
CREATE TEMP TABLE fx (brand text, fid uuid, family text, vtype text, n int);
INSERT INTO fx VALUES
  ('Suzuki',    'f0000000-0000-0000-0000-000000000001', 'Samurai', 'SUV',        25),
  ('Suzuki',    'f0000000-0000-0000-0000-000000000002', 'Carry',   'TRUCK',      22),
  ('Suzuki',    'f0000000-0000-0000-0000-000000000003', 'GSX-R',   'MOTORCYCLE', 30),
  ('Suzuki',    'f0000000-0000-0000-0000-000000000004', 'Jimny',   'SUV',        10),   -- under 20 typed car sales
  ('Yamaha',    'f0000000-0000-0000-0000-000000000005', 'RD350',   'MOTORCYCLE', 40),
  ('Peterbilt', 'f0000000-0000-0000-0000-000000000006', '359',     'TRUCK',      28),   -- a heavy-truck make's truck
  ('Ford',      'f0000000-0000-0000-0000-000000000007', 'Bronco',  'SUV',        50);
-- Samurai also has 5 motorcycle-typed rows (25 of 30 = 83%) and 4 untyped rows
INSERT INTO fx VALUES ('Suzuki', 'f0000000-0000-0000-0000-000000000001', 'Samurai', 'MOTORCYCLE', 5),
                      ('Suzuki', 'f0000000-0000-0000-0000-000000000001', 'Samurai', NULL, 4);
WITH v AS (
  INSERT INTO public.vehicles (make, model, canonical_vehicle_type)
  SELECT fx.brand, fx.family || '#' || fx.fid, fx.vtype FROM fx, generate_series(1, fx.n)
  RETURNING id, make, model
)
INSERT INTO public.mv_family_outcomes (vehicle_id, brand, family_id, family, model_key, sold_amount)
SELECT v.id, v.make, split_part(v.model, '#', 2)::uuid, split_part(v.model, '#', 1), lower(split_part(v.model, '#', 1)), 10000 FROM v;
INSERT INTO public.mv_family_market (brand, family_key, family, model_key, model, sold, usd)
SELECT brand, fid::text, family, lower(family), family, sum(n), sum(n) * 10000 FROM fx GROUP BY brand, fid, family;
INSERT INTO public.model_name_decodes VALUES
  ('Suzuki', 'f0000000-0000-0000-0000-000000000001', 'samurai', 'Samurai', 'Samurai JX', 'samurai jx'),
  ('Suzuki', 'f0000000-0000-0000-0000-000000000003', 'gsx-r', 'GSX-R', 'GSX-R 750', 'gsx r 750');

\ir ../migrations/20261213151900_search_suggest_car_families_of_non_auto_makes.sql

DO $t$
DECLARE v_txt text;
BEGIN
  SELECT string_agg(DISTINCT label, '|' ORDER BY label) INTO v_txt FROM public.search_suggest;
  IF v_txt IS DISTINCT FROM 'Ford|Ford Bronco|Suzuki|Suzuki Carry|Suzuki Samurai|Suzuki Samurai JX' THEN
    RAISE EXCEPTION 'suggestions: %', v_txt;
  END IF;
  IF (SELECT max(count) FROM public.search_suggest WHERE category = 'make' AND value = 'Suzuki') <> 900
     OR (SELECT max(count) FROM public.search_suggest WHERE label = 'Suzuki Samurai') <> 34 THEN RAISE EXCEPTION 'counts'; END IF;
  IF (SELECT count(*) FROM public.non_auto_makes_excluded) <> 3 THEN RAISE EXCEPTION 'rule table changed'; END IF;
END
$t$;
SELECT 'search_suggest_car_families contract ok' AS result;
