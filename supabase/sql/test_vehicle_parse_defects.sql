-- Contract for 20261213031100_vehicle_parse_defect_gauge in a fresh dm_refinement_* database: stub vehicles and cron,
-- apply the migration, then check each class on fixed rows and the daily fold's split by listing_kind.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_defects: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.vehicles (id serial PRIMARY KEY, year integer, make text, model text, vin text, sale_price numeric,
  discovery_url text, listing_url text, platform_url text, bat_auction_url text, listing_kind text DEFAULT 'vehicle',
  is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id integer REFERENCES public.vehicles(id));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;

INSERT INTO public.vehicles (year, make, model, vin, sale_price, discovery_url, listing_kind, is_public) VALUES
  (1972, 'BMW', '2002', '2584116', 8500, 'https://bringatrailer.com/listing/1972-bmw-2002-53', 'vehicle', true),
  (NULL, NULL, NULL, NULL, 37000000, 'https://www.jamesedition.com/cars/toyota/supra/2022-toyota-gr-supra-for-sale-17330334', 'vehicle', true),
  (NULL, 'Shelby', 'Cobra', NULL, 55500, 'https://bringatrailer.com/listing/superformance-mkiii-68', 'vehicle', true),
  (NULL, 'Glass Top', 'Coffee Table', NULL, 50, 'https://mecum.com/lots/154509/glass-top-coffee-table', 'non_vehicle_item', true),
  (2016, 'Chevrolet', 'Chevrolet Suburban LTZ - 72k Miles', 'AMS33473', NULL, 'https://facebook.com/marketplace/item/2432970914115885', 'vehicle', true),
  (1800, 'The', 'P1800 For $5,500 ' || repeat('x', 60), NULL, NULL, NULL, 'vehicle', true),
  (1965, 'Ford', 'Mustang', NULL, 100, NULL, 'vehicle', false);

\i supabase/migrations/20261213031100_vehicle_parse_defect_gauge.sql

DO $t$
DECLARE r record; got text[];
BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1972, 'BMW', '2002', '2584116', 8500::numeric, 'https://bringatrailer.com/listing/1972-bmw-2002-53', ARRAY['year_in_model']),
    (1969, 'Chevrolet', 'Camaro', NULL, 45000, 'https://bringatrailer.com/listing/1969-chevrolet-camaro-1', ARRAY[]::text[]),
    (NULL, NULL, ' ', NULL, 37000000, 'https://www.jamesedition.com/cars/toyota/supra/2022-toyota-gr-supra-for-sale-17330334',
       ARRAY['no_make','no_model','no_year','price_over_30m','year_in_url_unparsed']),
    (NULL, 'Shelby', 'Cobra', NULL, 55500, 'https://bringatrailer.com/listing/superformance-mkiii-68', ARRAY['no_year']),
    (NULL, 'Ford', 'Roadster', NULL, NULL, 'https://www.facebook.com/marketplace/item/2383520615479422', ARRAY['no_year']),
    (2016, 'Chevrolet', 'Chevrolet Suburban LTZ - 72k Miles', 'AMS33473', NULL, NULL,
       ARRAY['listing_words_in_model','make_repeated_in_model','vin_not_17_on_1981_plus']),
    (1800, 'The', 'P1800 For $5,500', NULL, 499, NULL, ARRAY['bad_year','listing_words_in_model','junk_make','price_under_500']),
    (1995, 'Toyota', 'Supra', 'JT2JA82J9S0012345', 0, NULL, ARRAY[]::text[]),
    (1970, '1970 Plymouth Road Runner Superbird Tribute', repeat('m', 61), NULL, NULL, NULL, ARRAY['long_model','junk_make'])
  ) AS t(y, mk, md, vin, price, url, want)
  LOOP
    got := public.vehicle_parse_defect_classes(r.y, r.mk, r.md, r.vin, r.price, r.url);
    IF got IS DISTINCT FROM r.want THEN
      RAISE EXCEPTION 'classes of (% % %): got %, want %', r.y, r.mk, r.md, got, r.want;
    END IF;
  END LOOP;

  -- the migration recorded today's baseline: 13 classes x 2 kinds, private row not counted
  IF (SELECT count(*) FROM public.vehicle_parse_defect_daily) <> 26 THEN
    RAISE EXCEPTION 'expected 26 baseline rows, got %', (SELECT count(*) FROM public.vehicle_parse_defect_daily);
  END IF;
  IF (SELECT population FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_year' AND listing_kind = 'vehicle') <> 5 THEN
    RAISE EXCEPTION 'vehicle population should be 5 (the private row is out)';
  END IF;
  IF (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_year' AND listing_kind = 'vehicle') <> 2
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_year' AND listing_kind = 'non_vehicle_item') <> 1
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'price_under_500' AND listing_kind = 'vehicle') <> 0
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'price_under_500' AND listing_kind = 'non_vehicle_item') <> 1
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'year_in_url_unparsed' AND listing_kind = 'vehicle') <> 1 THEN
    RAISE EXCEPTION 'baseline counts wrong: %', (SELECT jsonb_agg(d) FROM public.vehicle_parse_defect_daily d WHERE rows > 0);
  END IF;

  -- a lot moved to non_vehicle_item leaves the vehicle row; the same day is re-measured in place
  UPDATE public.vehicles SET listing_kind = 'non_vehicle_item' WHERE make = 'Shelby';
  PERFORM public.record_vehicle_parse_defects();
  IF (SELECT count(*) FROM public.vehicle_parse_defect_daily) <> 26
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_year' AND listing_kind = 'vehicle') <> 1 THEN
    RAISE EXCEPTION 're-measure did not replace the day in place';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicle-parse-defects' AND command LIKE 'SET client_min_messages = error;%') THEN
    RAISE EXCEPTION 'cron vehicle-parse-defects not scheduled with the notice prefix';
  END IF;
  IF has_table_privilege('anon', 'public.vehicle_parse_defect_daily', 'SELECT') THEN
    RAISE EXCEPTION 'anon can read the gauge table';
  END IF;
END $t$;
SELECT 'test_vehicle_parse_defects: ok' AS result;
