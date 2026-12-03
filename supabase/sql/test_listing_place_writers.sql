-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_listing_place_writers -f this-file.sql
-- Contract for 20261203033000_listing_place_writers.sql. Synthetic rows only; never production.
-- land_marketplace_listing_places writes one city-grain row per stored Facebook listing with a vehicle and "City, ST"
-- (point from city_geocode_lookup, 0.8; none, 0.6), never twice, never for a listing whose URL already has a row, and
-- walks by id with a wrapping cursor. land_classiccars_url_places reads the ZIP, state and city from the listing URL,
-- skips non-US slugs and URLs that already have a row. Both receipt. Only service_role executes them.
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

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text,
  created_at timestamptz DEFAULT now(), metadata jsonb DEFAULT '{}');
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), facebook_id text, location text,
  last_seen_at timestamptz, first_seen_at timestamptz, scraped_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_location_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  source_type text, source_platform text, source_url text, observed_at timestamptz, location_text_raw text,
  location_text_clean text, country_code text, region_code text, city text, postal_code text, latitude double precision,
  longitude double precision, "precision" text, confidence real, metadata jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.listing_page_snapshots (id uuid PRIMARY KEY, platform text, listing_url text, fetched_at timestamptz, html text);
CREATE TABLE public.city_geocode_lookup (city text, state text, latitude numeric, longitude numeric, sample_size integer, source text);
CREATE TABLE public.us_states (fips text PRIMARY KEY, usps text, name text);
CREATE TABLE public.write_receipts (id bigserial PRIMARY KEY, tbl text, op text, rows integer, writer text, db_role text,
  app_name text, txid bigint);

INSERT INTO public.us_states VALUES ('17', 'IL', 'Illinois'), ('26', 'MI', 'Michigan'), ('48', 'TX', 'Texas'), ('54', 'WV', 'West Virginia'),
  ('51', 'VA', 'Virginia');
INSERT INTO public.city_geocode_lookup VALUES ('Dallas', 'TX', 32.78, -96.80, 900, 'fb_marketplace_gps');
INSERT INTO public.vehicles VALUES ('00000000-0000-4000-a000-000000000001'), ('00000000-0000-4000-a000-000000000002'),
  ('00000000-0000-4000-a000-000000000003'), ('00000000-0000-4000-a000-000000000004'), ('00000000-0000-4000-a000-000000000005');

\i supabase/migrations/20261203033000_listing_place_writers.sql

INSERT INTO public.marketplace_listings (id, vehicle_id, facebook_id, location, last_seen_at) VALUES
  ('10000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000001', '111', 'Dallas, TX', '2026-11-01'),
  ('10000000-0000-4000-a000-000000000002', '00000000-0000-4000-a000-000000000002', '222', 'Nowhere Town, TX', '2026-11-02'),
  ('10000000-0000-4000-a000-000000000003', '00000000-0000-4000-a000-000000000003', '333', 'Dallas', '2026-11-03'),
  ('10000000-0000-4000-a000-000000000004', NULL, '444', 'Dallas, TX', '2026-11-04'),
  ('10000000-0000-4000-a000-000000000005', '00000000-0000-4000-a000-000000000005', '555', 'Dallas, TX', '2026-11-05');
-- 555 already has its place row from the capture path
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_platform, source_url, observed_at, city, region_code)
VALUES ('00000000-0000-4000-a000-000000000005', 'listing', 'facebook_marketplace', 'https://www.facebook.com/marketplace/item/555/', now(), 'Dallas', 'TX');

CREATE TEMP TABLE r1 AS SELECT public.land_marketplace_listing_places(3) AS j;
CREATE TEMP TABLE r2 AS SELECT public.land_marketplace_listing_places(3) AS j;
CREATE TEMP TABLE r3 AS SELECT public.land_marketplace_listing_places(3) AS j;
SELECT pg_temp.ok('first batch reads three listings and places two',
  (SELECT (j->>'listings')::int = 3 AND (j->>'place_rows')::int = 2 FROM r1));
SELECT pg_temp.ok('second batch skips the no-vehicle and already-placed listings',
  (SELECT (j->>'listings')::int = 2 AND (j->>'place_rows')::int = 0 FROM r2));
SELECT pg_temp.ok('third batch finds nothing and wraps the pass',
  (SELECT (j->>'listings')::int = 0 FROM r3)
  AND (SELECT pass = 2 AND after_id IS NULL FROM public.listing_place_writer_cursors WHERE writer = 'land_marketplace_listing_places'));
SELECT pg_temp.ok('geocoded city: point, 0.8, the item URL, the sighting time',
  EXISTS (SELECT FROM public.vehicle_location_observations
          WHERE vehicle_id = '00000000-0000-4000-a000-000000000001' AND source_url = 'https://www.facebook.com/marketplace/item/111/'
            AND latitude = 32.78 AND confidence = 0.8::real AND "precision" = 'city' AND region_code = 'TX' AND country_code = 'US'
            AND observed_at = '2026-11-01' AND metadata->>'method' = 'fb_displayed_city'));
SELECT pg_temp.ok('unknown city: no point, 0.6',
  EXISTS (SELECT FROM public.vehicle_location_observations
          WHERE vehicle_id = '00000000-0000-4000-a000-000000000002' AND latitude IS NULL AND confidence = 0.6::real));
SELECT pg_temp.ok('a town without a state and an already placed URL get nothing',
  NOT EXISTS (SELECT FROM public.vehicle_location_observations WHERE vehicle_id = '00000000-0000-4000-a000-000000000003')
  AND (SELECT count(*) FROM public.vehicle_location_observations WHERE vehicle_id = '00000000-0000-4000-a000-000000000005') = 1);
SELECT public.land_marketplace_listing_places(10);
SELECT pg_temp.ok('a second pass writes nothing twice',
  (SELECT count(*) FROM public.vehicle_location_observations WHERE source_platform = 'facebook_marketplace') = 3);

INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url) VALUES
  ('20000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000001', 'classiccars',
   'https://classiccars.com/listings/view/2130797/1965-chevrolet-chevelle-malibu-ss-for-sale-in-goodrich-michigan-48438'),
  ('20000000-0000-4000-a000-000000000002', '00000000-0000-4000-a000-000000000002', 'classiccars',
   'https://classiccars.com/listings/view/2130992/1971-dodge-challenger-r-t-for-sale-in-halton-hills-ontario-l7g-4s6'),
  ('20000000-0000-4000-a000-000000000003', '00000000-0000-4000-a000-000000000003', 'classiccars',
   'https://classiccars.com/listings/view/1/1969-ford-mustang-for-sale-in-charles-town-west-virginia-25414'),
  ('20000000-0000-4000-a000-000000000004', '00000000-0000-4000-a000-000000000004', 'bat',
   'https://bringatrailer.com/listing/x-for-sale-in-austin-texas-78701');
CREATE TEMP TABLE c1 AS SELECT public.land_classiccars_url_places(100) AS j;
SELECT pg_temp.ok('classiccars: two US URLs placed, the Ontario one and other platforms skipped',
  (SELECT (j->>'events')::int = 3 AND (j->>'place_rows')::int = 2 FROM c1));
SELECT pg_temp.ok('zip, state and city read from the URL',
  EXISTS (SELECT FROM public.vehicle_location_observations
          WHERE vehicle_id = '00000000-0000-4000-a000-000000000001' AND source_platform = 'classiccars'
            AND postal_code = '48438' AND region_code = 'MI' AND city = 'Goodrich' AND "precision" = 'zip' AND latitude IS NULL));
SELECT pg_temp.ok('the longest state name wins (West Virginia, not Virginia)',
  EXISTS (SELECT FROM public.vehicle_location_observations
          WHERE vehicle_id = '00000000-0000-4000-a000-000000000003' AND region_code = 'WV' AND city = 'Charles Town'));
SELECT pg_temp.ok('receipts written',
  (SELECT sum(rows) FROM public.write_receipts WHERE tbl = 'vehicle_location_observations') = 4);
SELECT pg_temp.ok('service role only',
  NOT has_function_privilege('anon', 'public.land_marketplace_listing_places(integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.land_classiccars_url_places(integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.land_classiccars_url_places(integer)', 'EXECUTE'));
SELECT pg_temp.ok('jobs scheduled',
  (SELECT count(*) FROM cron.job WHERE jobname IN ('listing-place-facebook', 'listing-place-classiccars', 'listing-place-dealers')) = 3);

-- Dealer pages: the stored page states the showroom; one ZIP places the car, two ZIPs or none place nothing.
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url) VALUES
  ('30000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000001', 'www.gatewayclassiccars.com',
   'https://www.gatewayclassiccars.com/vehicles/chi/1/1970-ford-torino'),
  ('30000000-0000-4000-a000-000000000002', '00000000-0000-4000-a000-000000000002', 'GR Auto Gallery',
   'https://www.grautogallery.com/vehicles/b1-j/1953-ford-f100'),
  ('30000000-0000-4000-a000-000000000003', '00000000-0000-4000-a000-000000000003', 'Streetside Classics',
   'https://www.streetsideclassics.com/vehicles/1-dfw/1972-dodge-charger'),
  ('30000000-0000-4000-a000-000000000004', '00000000-0000-4000-a000-000000000004', 'Streetside Classics',
   'https://www.streetsideclassics.com/vehicles/2-phx/1939-chevrolet-master');
INSERT INTO public.listing_page_snapshots VALUES
  (gen_random_uuid(), 'gateway_classics', 'https://www.gatewayclassiccars.com/vehicles/chi/1/1970-ford-torino', '2026-11-01',
   '<p>Visit us in Crete IL, 60417</p><footer>Crete, IL 60417</footer>'),
  (gen_random_uuid(), 'gateway_classics', 'https://www.gatewayclassiccars.com/vehicles/chi/1/1970-ford-torino', '2026-12-01',
   '<p>Ave Crete, IL 60417</p><footer>Crete, IL 60417</footer>'),
  (gen_random_uuid(), 'gr_auto_gallery', 'https://www.grautogallery.com/vehicles/b1-j/1953-ford-f100', '2026-12-01',
   '<p>located at our Grand Rapids facility.</p>'),
  (gen_random_uuid(), 'streetside_classics', 'https://www.streetsideclassics.com/vehicles/1-dfw/1972-dodge-charger', '2026-12-01',
   '<p>Fort Worth, TX, 76137</p><p>Mesa, AZ, 85204</p>');
CREATE TEMP TABLE d1 AS SELECT public.land_dealer_page_places(100) AS j;
SELECT pg_temp.ok('dealers: four events read, one placed (one ZIP); no address, two ZIPs or no page place nothing',
  (SELECT (j->>'events')::int = 4 AND (j->>'place_rows')::int = 1 FROM d1));
SELECT pg_temp.ok('dealer row: newest page, its ZIP and state, shortest city, the snapshot cited',
  EXISTS (SELECT FROM public.vehicle_location_observations
          WHERE vehicle_id = '00000000-0000-4000-a000-000000000001' AND source_platform = 'www.gatewayclassiccars.com'
            AND postal_code = '60417' AND region_code = 'IL' AND city = 'Crete' AND observed_at = '2026-12-01'
            AND "precision" = 'zip' AND metadata ? 'listing_page_snapshot_id'));
CREATE TEMP TABLE d2 AS SELECT public.land_dealer_page_places(100) AS j;
CREATE TEMP TABLE d3 AS SELECT public.land_dealer_page_places(100) AS j;
SELECT pg_temp.ok('dealers: the next pass writes nothing twice',
  (SELECT (j->>'place_rows')::int = 0 FROM d3)
  AND (SELECT count(*) FROM public.vehicle_location_observations WHERE source_platform = 'www.gatewayclassiccars.com') = 1);
