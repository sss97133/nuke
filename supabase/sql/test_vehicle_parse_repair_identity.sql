-- Contract for 20261213061100_vehicle_parse_repair_identity_rules in a fresh dm_refinement_* database: stub vehicles,
-- canonical_makes and cron, apply the queue migration and this one, then check the two model-text functions on fixed
-- strings, the insert hook, and what the URL rules propose.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_identity: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, vin text, sale_price numeric,
  asking_price numeric, title text, listing_title text, body_style text, auction_source text, discovery_url text, listing_url text,
  listing_kind text DEFAULT 'vehicle', origin_metadata jsonb, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  source_url text, metadata jsonb);
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  short_name text, aliases text[], is_active boolean DEFAULT true);
INSERT INTO public.canonical_makes (canonical_name, display_name, short_name, aliases) VALUES
  ('MAZDA', 'Mazda', NULL, '{}'), ('CHEVROLET', 'Chevrolet', 'Chevy', '{chev}'), ('FORD', 'Ford', NULL, '{}'),
  ('AUSTIN', 'Austin', NULL, '{}'), ('AUSTIN-HEALEY', 'Austin-Healey', NULL, '{}'), ('VOLVO', 'Volvo', NULL, '{}'),
  ('MERCEDES-BENZ', 'Mercedes-Benz', 'Mercedes', '{MB,AMG}'), ('MG', 'MG', NULL, '{MGB,MGA}'), ('PORSCHE', 'Porsche', NULL, '{}'),
  ('TOYOTA', 'Toyota', NULL, '{}'), ('RILEY', 'Riley', NULL, '{}');
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": []}');
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_asserted_by text, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"vehicles_corrected": 0, "stale": [], "missing": []}'::jsonb $$;
CREATE FUNCTION public.correct_vehicle_vin(p_vehicle_id uuid, p_expected text, p_value text, p_source jsonb, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"status": "stale"}'::jsonb $$;

-- stored rows (before the hook exists, so they keep their text)
INSERT INTO public.vehicles (id, year, make, model, title, auction_source, discovery_url, listing_url) VALUES
  ('00000000-0000-0000-0000-000000000001', 1991, 'Ford', 'F-250 With 22k Original Miles!', NULL, 'unknown', 'https://barnfinds.com/1991-ford-f-250-22k-original-miles', NULL),
  ('00000000-0000-0000-0000-000000000002', 2006, 'Mazda', 'MAZDA MAZDA6', NULL, 'facebook_marketplace', NULL, 'https://www.facebook.com/marketplace/item/1500555904811168'),
  ('00000000-0000-0000-0000-000000000003', 1972, 'BMW', '2002', NULL, 'bat', 'https://bringatrailer.com/listing/1972-bmw-2002-53', NULL),
  ('00000000-0000-0000-0000-000000000004', 1970, 'Volvo', NULL, NULL, 'unknown', NULL, 'https://www.erclassics.com/volvo-p1800e-1970-1702/'),
  ('00000000-0000-0000-0000-000000000005', 1966, 'Austin', '', NULL, 'unknown', NULL, 'https://www.erclassics.com/austin-healey-3000-mk3-1966-a8121/'),
  ('00000000-0000-0000-0000-000000000006', 1981, 'Porsche', NULL, NULL, 'unknown', NULL, 'https://www.erclassics.com/porsche-1981-1045/'),
  ('00000000-0000-0000-0000-000000000007', NULL, 'Riley', NULL, NULL, 'unknown', NULL, 'https://www.erclassics.com/riley-kestrel-1934-r4781/'),
  ('00000000-0000-0000-0000-000000000008', 1967, 'Mercedes-Benz', NULL, NULL, 'unknown', NULL, 'https://www.erclassics.com/mercedes-1967-1431/'),
  ('00000000-0000-0000-0000-000000000009', NULL, NULL, NULL, 'The World''s   Luxury Marketplace', 'jamesedition',
     'https://jamesedition.com/cars/toyota/supra/2022-toyota-gr-supra-a91-cf-edition-coupe-2d-for-sale-17330334 "2022 toyota gr supra a91-cf edition coupe 2d"', NULL),
  ('00000000-0000-0000-0000-00000000000a', NULL, NULL, NULL, NULL, 'jamesedition',
     'https://www.jamesedition.com/cars/mercedes/g-63-amg/2025-mercedes-benz-g-63-amg-awd-for-sale-17363582 "2025 Mercedes-Benz G 63 AMG awd"', NULL),
  ('00000000-0000-0000-0000-00000000000b', NULL, NULL, NULL, NULL, 'jamesedition',
     'https://jamesedition.com/cars/ford/coupe/old-blue-for-sale-17394213 "\"old blue\""', NULL),
  ('00000000-0000-0000-0000-00000000000c', 1800, 'Volvo', 'P1800 Race Car', 'Former Solo 2 Champ: Volvo P1800 Race Car', 'unknown', 'https://barnfinds.com/former-solo-2-champ-volvo-p1800-race-car', NULL),
  ('00000000-0000-0000-0000-00000000000d', 1955, 'Chevrolet', 'Bel Air', NULL, 'unknown', NULL, 'https://www.erclassics.com/ford-thunderbird-1955-2001/');

\i supabase/migrations/20261213053900_vehicle_parse_repair_queue.sql
\i supabase/migrations/20261213061100_vehicle_parse_repair_identity_rules.sql
\i supabase/migrations/20261213063700_vehicle_model_strip_repeated_make_fast.sql

DO $t$
DECLARE r record; got text; k jsonb;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('F-250 With 22k Original Miles!', 'F-250'),
    ('Corvette Indy Pace Car With 7 Miles!!!', 'Corvette Indy Pace Car'),
    ('RS Project For $800!', 'RS Project'),
    ('Mustang SVT Cobra For Sale With No Reserve!', 'Mustang SVT Cobra'),
    ('Alpine for $2k', 'Alpine'),
    ('Silverado 1500 LT 🤘 6 Miles', 'Silverado 1500 LT'),
    ('Silverado 2500HD 4x4. 58,000 miles', 'Silverado 2500HD 4x4'),
    ('Impala Limited 130,000 Miles Runs Great  WILL TRADE', 'Impala Limited'),
    ('Mustang GT Premium Fastback RWD - 33k Miles, 1 Owner', 'Mustang GT Premium Fastback RWD'),
    ('Equinox 131.000 miles', 'Equinox'),
    ('EQUINOX LT 43K MILES', 'EQUINOX LT'),
    ('Mustang S650 Rear Spoiler – White – $150 OBO', 'Mustang S650 Rear Spoiler – White'),
    ('Tahoe LT, One Owner', 'Tahoe LT'),
    ('260Z For Just $400', '260Z'),
    ('Cullinan One Owner', 'Cullinan'),
    ('E350 4MATIC 1 Owner | Clean Title | AMG Sport Package', 'E350 4MATIC'),
    ('Comet Low Miles', 'Comet'),
    ('Silverado 1500 LT - 5.3L V8, Low Miles', 'Silverado 1500 LT - 5.3L V8'),
    ('F-150 Https://www.example.com/used Cars', 'F-150'),
    ('1500 Bighorn SOLD', '1500 Bighorn'),
    (E'SUBURBAN Z71\n🖤 Black Exterior\n📍 67,326 Miles', 'SUBURBAN Z71'),
    -- nothing to strip, or nothing would be left
    ('For $3,500!', NULL), ('2002', NULL), ('Cobra Ken Miles Edition', NULL), ('Mille Miglia', NULL),
    ('One-Owner Roadster', NULL), ('F-250', NULL), ('300 SL', NULL), ('Low Miles', NULL), ('Sold', NULL), ('Soldier Blue Bronco', NULL)
  ) AS t(model, want)
  LOOP
    got := public.vehicle_model_strip_listing_noise(r.model);
    IF got IS DISTINCT FROM r.want THEN RAISE EXCEPTION 'strip_listing_noise(%): got %, want %', r.model, got, r.want; END IF;
  END LOOP;

  FOR r IN SELECT * FROM (VALUES
    ('Mazda', 'MAZDA MAZDA6', 'MAZDA6'), ('Chevy', 'chevy C10', 'C10'), ('Mercedes-Benz', 'Mercedes-Benz 300 SL', '300 SL'),
    ('Mazda', 'MAZDA6', NULL), ('Mazda', 'Mazda', NULL), ('Mustang', 'mustang gt', NULL), ('F250', 'f250 4x4', NULL), (NULL, 'Blazer', NULL)
  ) AS t(make, model, want)
  LOOP
    got := public.vehicle_model_strip_repeated_make(r.make, r.model);
    IF got IS DISTINCT FROM r.want THEN RAISE EXCEPTION 'strip_repeated_make(%, %): got %, want %', r.make, r.model, got, r.want; END IF;
  END LOOP;

  -- the longest make wins; an alias that is a model name is not a make
  IF (SELECT make FROM public.vehicle_text_make_prefix('austin healey 3000 mk3')) <> 'Austin-Healey'
     OR (SELECT make FROM public.vehicle_text_make_prefix('mercedes 1967')) <> 'Mercedes-Benz'
     OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix('mgb gt'))
     OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix('fordson major')) THEN
    RAISE EXCEPTION 'vehicle_text_make_prefix is wrong';
  END IF;

  SELECT jsonb_object_agg(right(c.vehicle_id::text, 1), jsonb_build_object('r', c.repair, 'c', c.corrections)) INTO k
    FROM public.vehicle_parse_repair_candidates('00000000-0000-0000-0000-000000000000', 'ffffffff-ffff-ffff-ffff-ffffffffffff') c
   WHERE c.corrections <> '{}'::jsonb;
  IF k IS DISTINCT FROM $j${
    "1": {"r": "model_listing_noise", "c": {"model": {"value": "F-250", "expected": "F-250 With 22k Original Miles!"}}},
    "2": {"r": "model_listing_noise", "c": {"model": {"value": "MAZDA6", "expected": "MAZDA MAZDA6"}}},
    "4": {"r": "erclassics_identity_from_url", "c": {"model": {"value": "P1800E", "expected": null}}},
    "5": {"r": "erclassics_identity_from_url", "c": {"model": {"value": "3000 MK3", "expected": ""}, "make": {"value": "Austin-Healey", "expected": "Austin"}}},
    "7": {"r": "erclassics_identity_from_url", "c": {"model": {"value": "Kestrel", "expected": null}, "year": {"value": 1934, "expected": null}}},
    "9": {"r": "jamesedition_identity_from_url", "c": {"year": {"value": 2022, "expected": null}, "make": {"value": "Toyota", "expected": null}, "model": {"value": "Gr Supra A91-CF Edition Coupe 2D", "expected": null}}},
    "a": {"r": "jamesedition_identity_from_url", "c": {"year": {"value": 2025, "expected": null}, "make": {"value": "Mercedes-Benz", "expected": null}, "model": {"value": "G 63 AMG awd", "expected": null}}},
    "c": {"r": "volvo_1800_read_as_year", "c": {"year": {"value": null, "expected": 1800}}}
  }$j$::jsonb THEN
    RAISE EXCEPTION 'candidates: %', jsonb_pretty(k);
  END IF;

  -- the insert hook cleans a row on arrival and keeps the text as written; a clean row and a non-vehicle lot pass untouched
  INSERT INTO public.vehicles (id, year, make, model) VALUES
    ('00000000-0000-0000-0000-0000000000f1', 2016, 'Chevrolet', 'Chevrolet Suburban LTZ - 72k Miles'),
    ('00000000-0000-0000-0000-0000000000f2', 1969, 'Chevrolet', 'Camaro');
  INSERT INTO public.vehicles (id, make, model, listing_kind) VALUES
    ('00000000-0000-0000-0000-0000000000f3', 'Ford', 'Mustang S650 Rear Spoiler – White – $150 OBO', 'non_vehicle_item');
  IF (SELECT model FROM public.vehicles WHERE id = '00000000-0000-0000-0000-0000000000f1') <> 'Suburban LTZ'
     OR (SELECT origin_metadata -> 'model_text_fix' ->> 'old_model' FROM public.vehicles WHERE id = '00000000-0000-0000-0000-0000000000f1') <> 'Chevrolet Suburban LTZ - 72k Miles'
     OR (SELECT origin_metadata -> 'model_text_fix' -> 'rules' FROM public.vehicles WHERE id = '00000000-0000-0000-0000-0000000000f1') <> '["listing_noise", "repeated_make"]'::jsonb
     OR (SELECT (model, origin_metadata) IS DISTINCT FROM ('Camaro'::text, NULL::jsonb) FROM public.vehicles WHERE id = '00000000-0000-0000-0000-0000000000f2')
     OR (SELECT model FROM public.vehicles WHERE id = '00000000-0000-0000-0000-0000000000f3') NOT LIKE '%OBO' THEN
    RAISE EXCEPTION 'insert hook: %', (SELECT jsonb_agg(to_jsonb(v)) FROM public.vehicles v WHERE id::text LIKE '%f_');
  END IF;
  IF public.vehicle_parse_repair_rules_version() <> '20261213061100' THEN RAISE EXCEPTION 'rules version not bumped'; END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname IN ('vehicle-parse-repair', 'vehicle-parse-repair-sweep')
        AND schedule = '20 seconds' AND command LIKE 'SET client_min_messages = error;%') <> 2 THEN
    RAISE EXCEPTION 'crons not on the 20-second beat: %', (SELECT jsonb_agg(to_jsonb(j)) FROM cron.job j);
  END IF;
  -- the first rules still hold on the shared scan
  UPDATE public.vehicles SET auction_source = 'mecum', body_style = 'Road Art' WHERE id = '00000000-0000-0000-0000-000000000003';
  IF (SELECT c.repair FROM public.vehicle_parse_repair_candidates('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000003') c)
     <> 'mecum_road_art_not_a_vehicle' THEN RAISE EXCEPTION 'road art rule lost on the shared scan'; END IF;
END $t$;
SELECT 'test_vehicle_parse_repair_identity: ok' AS result;
