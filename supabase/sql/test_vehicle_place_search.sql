-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_place_search -f this-file.sql
-- Contract for 20261203024000_vehicle_place_search.sql. Synthetic rows only; never production.
-- A listing location row folds its vehicle (trigger); the walk folds rows that landed before; photo rows never fold;
-- on an observed_at tie the row with a point wins; points are rounded; search_vehicles_region answers a state, a ZIP
-- radius and a city radius with words and body words, counts by source, counts state-only rows as unplaced, never
-- returns a non-public vehicle or a coordinate; anon executes the reader and nothing else.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(job_name text, schedule text, command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (job_name, schedule, command) RETURNING jobid $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, "trim" text,
  canonical_body_style text, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id), status text,
  listing_kind text, primary_image_url text, asking_price numeric, sale_price numeric);
CREATE TABLE public.vehicle_location_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  source_type text, source_platform text, source_url text, observed_at timestamptz, country_code text, region_code text,
  city text, postal_code text, latitude double precision, longitude double precision, "precision" text,
  confidence real, county_fips text, zcta text, metadata jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.us_states (fips text PRIMARY KEY, usps text, name text, kind text, source text);
CREATE TABLE public.us_zctas (zcta text PRIMARY KEY, county_fips text, state_fips text, source text,
  latitude double precision, longitude double precision, point_source text);
CREATE TABLE public.us_zip3_points (zip3 text, state_fips text, usps text, latitude double precision,
  longitude double precision, zctas integer, spread_mi integer);
CREATE TABLE public.city_geocode_lookup (city text, state text, latitude numeric, longitude numeric, sample_size integer, source text);
CREATE TABLE public.fb_marketplace_locations (name text, state_code text, latitude numeric, longitude numeric, population integer);

INSERT INTO public.us_states VALUES ('48', 'TX', 'Texas', 'state', 't'), ('32', 'NV', 'Nevada', 'state', 't'),
  ('06', 'CA', 'California', 'state', 't');
INSERT INTO public.us_zctas VALUES ('89101', '32003', '32', 't', 36.172, -115.122, 'census_2020_gazetteer_zcta');
INSERT INTO public.us_zip3_points VALUES ('891', '32', 'NV', 36.15, -115.15, 40, 30);
INSERT INTO public.city_geocode_lookup VALUES ('Las Vegas', 'NV', 36.17, -115.14, 500, 'fb_marketplace_gps');

\i supabase/migrations/20261203024000_vehicle_place_search.sql
CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public;
\i supabase/migrations/20261203040000_vehicle_place_search_words_trgm.sql
\i supabase/migrations/20261203040500_search_vehicles_region_word_key.sql
\i supabase/migrations/20261203061000_vehicle_place_search_folded_at_index.sql
\i supabase/migrations/20261203064500_vehicle_place_search_unplaced_index.sql

-- vehicles: a1 Bronco in Austin TX (point), a2 Bronco stated only "TX" (eBay ZIP3-like, no point), a3 Bronco in Las Vegas
-- (point), a4 F-250 pickup near Las Vegas (Henderson), a5 1950 Chevrolet 3100 Truck no body style in Pahrump (~60 mi),
-- a6 private Bronco in TX, a7 Porsche in LA, a8 truck state-only NV.
INSERT INTO public.vehicles (id, year, make, model, "trim", canonical_body_style, is_public, status) VALUES
  ('00000000-0000-4000-a000-000000000001', 1972, 'Ford', 'Bronco', 'Sport', 'SUV', true, 'active'),
  ('00000000-0000-4000-a000-000000000002', 1974, 'Ford', 'Bronco', NULL, 'SUV', true, 'active'),
  ('00000000-0000-4000-a000-000000000003', 1969, 'Ford', 'Bronco', NULL, 'SUV', true, 'active'),
  ('00000000-0000-4000-a000-000000000004', 1978, 'Ford', 'F-250', 'Ranger', 'pickup', true, 'active'),
  ('00000000-0000-4000-a000-000000000005', 1950, 'Chevrolet', '3100 Truck', NULL, NULL, true, 'active'),
  ('00000000-0000-4000-a000-000000000006', 1975, 'Ford', 'Bronco', NULL, 'SUV', false, 'active'),
  ('00000000-0000-4000-a000-000000000007', 1987, 'Porsche', '911', 'Carrera', 'COUPE', true, 'active'),
  ('00000000-0000-4000-a000-000000000008', 1966, 'Chevrolet', 'C10', NULL, 'PICKUP', true, 'active');

-- a1 lands before the trigger exists in spirit: the walk must find it. Simulate by disabling nothing: insert, then
-- delete its fold row (the fold is derived; deleting it is how a pre-existing row looks).
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, source_url, observed_at,
  region_code, city, latitude, longitude, "precision", confidence) VALUES
  ('00000000-0000-4000-a000-000000000001', 'listing', 'craigslist', 'https://cl/1', now() - interval '2 days', 'TX', 'Austin', 30.26712, -97.74306, 'city', 0.8);
DELETE FROM public.vehicle_place_search;

INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, source_url, observed_at,
  region_code, city, latitude, longitude, "precision", confidence, county_fips) VALUES
  ('00000000-0000-4000-a000-000000000002', 'listing', 'ebay_motors', 'https://eb/2', now() - interval '1 day', 'TX', NULL, NULL, NULL, 'region', 0.6, NULL),
  ('00000000-0000-4000-a000-000000000003', 'listing', 'bat', 'https://bat/3', now() - interval '400 days', 'NV', 'Las Vegas', 36.17, -115.14, 'city', 0.8, '32003'),
  ('00000000-0000-4000-a000-000000000004', 'listing', 'craigslist', 'https://cl/4', now() - interval '3 days', 'NV', 'Henderson', 36.04, -114.98, 'city', 0.8, '32003'),
  ('00000000-0000-4000-a000-000000000005', 'listing', 'facebook_marketplace', 'https://fb/5', now() - interval '5 days', 'NV', 'Pahrump', 36.21, -115.98, 'city', 0.8, '32023'),
  ('00000000-0000-4000-a000-000000000006', 'listing', 'craigslist', 'https://cl/6', now() - interval '1 day', 'TX', 'Dallas', 32.77, -96.79, 'city', 0.8, '48113'),
  ('00000000-0000-4000-a000-000000000007', 'listing', 'bat', 'https://bat/7', now() - interval '10 days', 'CA', 'Los Angeles', 34.05, -118.24, 'city', 0.8, '06037'),
  ('00000000-0000-4000-a000-000000000008', 'listing', 'ebay_motors', 'https://eb/8', now() - interval '1 day', 'NV', NULL, NULL, NULL, 'region', 0.6, NULL);
-- photo rows never fold
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, observed_at, region_code,
  latitude, longitude, "precision", confidence) VALUES
  ('00000000-0000-4000-a000-000000000007', 'sighting', 'photo_exif', now(), 'NV', 36.1, -115.1, 'gps', 0.9),
  ('00000000-0000-4000-a000-000000000007', 'exif', 'photo_exif', now(), 'NV', NULL, NULL, 'county', 0.9);
-- on an observed_at tie, the row with a point wins (a4 gets a later region-only row with the same observed_at)
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, source_url, observed_at,
  region_code, "precision", confidence)
SELECT vehicle_id, 'listing', 'craigslist', source_url, observed_at, 'NV', 'region', 0.6
FROM public.vehicle_location_observations WHERE vehicle_id = '00000000-0000-4000-a000-000000000004';

SELECT pg_temp.ok('trigger folded seven vehicles, the walk-only one absent',
  (SELECT count(*) FROM public.vehicle_place_search) = 7
  AND NOT EXISTS (SELECT FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000001'));
CREATE TEMP TABLE w1 AS SELECT public.walk_vehicle_place_search(100) AS j;
SELECT pg_temp.ok('walk folds the earlier row and advances the cursor',
  (SELECT (j->>'vehicles')::int = 8 FROM w1)
  AND EXISTS (SELECT FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000001'
              AND state_code = 'TX' AND lat = 30.27 AND lng = -97.74));
CREATE TEMP TABLE w2 AS SELECT public.walk_vehicle_place_search(100) AS j;
SELECT pg_temp.ok('walk wraps to the next pass at the end',
  (SELECT (j->>'vehicles')::int = 0 FROM w2)
  AND (SELECT pass FROM public.vehicle_place_search_walk) = 2 AND (SELECT after_vehicle FROM public.vehicle_place_search_walk) IS NULL);
-- No point of its own: a stated ZIP3 (eBay search pages) places at the prefix mean; a five-digit ZIP at its ZCTA point;
-- a disputed place stays unplaced.
INSERT INTO public.vehicles (id, year, make, model, canonical_body_style, is_public, status) VALUES
  ('00000000-0000-4000-a000-000000000009', 1985, 'Chevrolet', 'K5 Blazer', 'SUV', true, 'active'),
  ('00000000-0000-4000-a000-000000000010', 1971, 'Ford', 'Bronco', 'SUV', true, 'active'),
  ('00000000-0000-4000-a000-000000000011', 1979, 'Ford', 'Bronco', 'SUV', true, 'active');
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, source_url, observed_at,
  region_code, postal_code, "precision", confidence, metadata) VALUES
  ('00000000-0000-4000-a000-000000000009', 'listing', 'ebay_motors', 'https://eb/9', now(), 'NV', NULL, 'region', 0.6,
   '{"place":{"grain":"region","prefix":"891","dispute":null},"stated":{"postalCode":"891**"}}'),
  ('00000000-0000-4000-a000-000000000010', 'listing', 'craigslist', 'https://cl/10', now(), 'NV', '89101', 'region', 0.6, '{}'),
  ('00000000-0000-4000-a000-000000000011', 'listing', 'ebay_motors', 'https://eb/11', now(), 'NV', NULL, 'region', 0.6,
   '{"place":{"grain":"region","prefix":"891","dispute":{"zip":"75001"}}}');
SELECT pg_temp.ok('a stated ZIP3 places at the prefix mean, with its spread',
  (SELECT lat = 36.15 AND place_basis = 'zip3_mean' AND place_spread_mi = 30 AND place_precision = 'zip3'
   FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000009'));
SELECT pg_temp.ok('a five-digit ZIP places at its ZCTA point',
  (SELECT lat = 36.17 AND place_basis = 'zcta_point' FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000010'));
SELECT pg_temp.ok('a disputed place is not placed',
  (SELECT lat IS NULL AND place_basis IS NULL FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000011'));
SELECT pg_temp.ok('a stated point is stated_point',
  (SELECT place_basis = 'stated_point' FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000003'));
SELECT pg_temp.ok('photo rows never move the fold',
  (SELECT state_code FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000007') = 'CA');
SELECT pg_temp.ok('observed_at tie keeps the row with a point',
  (SELECT lat FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000004') = 36.04);
SELECT pg_temp.ok('region-only row keeps state, no point',
  (SELECT state_code = 'TX' AND lat IS NULL FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000002'));
SELECT pg_temp.ok('words strip dashes',
  (SELECT words FROM public.vehicle_place_search WHERE vehicle_id = '00000000-0000-4000-a000-000000000004') = '1978 ford f250 ranger');

-- state search
CREATE TEMP TABLE r AS SELECT public.search_vehicles_region(p_query => 'Ford Bronco', p_state => 'Texas') AS j;
SELECT pg_temp.ok('Ford Bronco in Texas: the two public TX Broncos, never the private one',
  (SELECT (j->>'total')::int = 2 AND j->'region'->>'state' = 'TX'
          AND NOT (j->'vehicles') @> '[{"id":"00000000-0000-4000-a000-000000000006"}]' FROM r));
SELECT pg_temp.ok('counts by source', (SELECT j->'by_source' @> '[{"source":"craigslist","vehicles":1},{"source":"ebay_motors","vehicles":1}]' FROM r));
SELECT pg_temp.ok('no coordinate in the answer', (SELECT j::text !~ '"lat"|"lng"|latitude|longitude' FROM r));
DROP TABLE r;

-- ZIP radius with a body word
CREATE TEMP TABLE r AS SELECT public.search_vehicles_region(p_query => 'trucks', p_zip => '89101', p_radius_mi => 100) AS j;
SELECT pg_temp.ok('trucks within 100 mi of 89101: the pickup and the 3100 Truck, nearest first',
  (SELECT (j->>'total')::int = 2
          AND j->'vehicles'->0->>'id' = '00000000-0000-4000-a000-000000000004'
          AND j->'vehicles'->1->>'id' = '00000000-0000-4000-a000-000000000005'
          AND (j->'vehicles'->1->>'distance_mi')::int BETWEEN 45 AND 60
          AND j->'region'->>'center_basis' = 'zcta_internal_point' FROM r));
SELECT pg_temp.ok('state-only NV truck counted as unplaced',
  (SELECT j->'unplaced_in_state'->>'state' = 'NV' AND (j->'unplaced_in_state'->>'vehicles')::int = 1 FROM r));
DROP TABLE r;
SELECT pg_temp.ok('trucks within 25 mi of 89101 drops Pahrump',
  (public.search_vehicles_region(p_query => 'truck', p_zip => '89101', p_radius_mi => 25)->>'total')::int = 1);
SELECT pg_temp.ok('a ZIP that is not a ZCTA falls back to its ZIP3 mean',
  public.search_vehicles_region(p_zip => '89199')->'region'->>'center_basis' = 'zip3_mean');
SELECT pg_temp.ok('city radius', (public.search_vehicles_region(p_query => 'bronco', p_city => 'las vegas')->>'total')::int = 2);
SELECT pg_temp.ok('listed_days filters old listings',
  (public.search_vehicles_region(p_query => 'bronco', p_city => 'Las Vegas', p_listed_days => 30)->>'total')::int = 1);
SELECT pg_temp.ok('Porsche in California', (public.search_vehicles_region(p_query => 'porsche', p_state => 'CA')->>'total')::int = 1);

DO $$ BEGIN
  PERFORM public.search_vehicles_region(p_query => 'ford');
  RAISE EXCEPTION 'Contract failed: a search with no region must refuse';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS no region refuses';
END $$;
DO $$ BEGIN
  PERFORM public.search_vehicles_region(p_state => 'Atlantis');
  RAISE EXCEPTION 'Contract failed: an unknown state must refuse';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS unknown state refuses';
END $$;

SELECT pg_temp.ok('anon executes the reader only',
  has_function_privilege('anon', 'public.search_vehicles_region(text,text,text,text,double precision,double precision,integer,integer,integer,integer)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.walk_vehicle_place_search(integer)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.upsert_vehicle_place_search(uuid[])', 'EXECUTE')
  AND NOT has_table_privilege('anon', 'public.vehicle_place_search', 'SELECT'));
SELECT pg_temp.ok('walk job scheduled', EXISTS (SELECT FROM cron.job WHERE jobname = 'vehicle-place-search-walk'));
SELECT pg_temp.ok('a refold with no change writes no row, so folded_at is a change clock',
  public.upsert_vehicle_place_search(ARRAY(SELECT vehicle_id FROM public.vehicle_place_search)) = 0);
SELECT pg_temp.ok('downstream folds walk (folded_at, vehicle_id)',
  EXISTS (SELECT FROM pg_indexes WHERE indexname = 'vehicle_place_search_folded_at'
          AND indexdef LIKE '%(folded_at, vehicle_id)%'));
SELECT pg_temp.ok('the state-only rows a radius reports as unplaced have their own partial index',
  EXISTS (SELECT FROM pg_indexes WHERE indexname = 'vehicle_place_search_state_unplaced'
          AND indexdef LIKE '%(state_code)%' AND indexdef LIKE '%lat IS NULL%'));
