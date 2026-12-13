-- Isolated PostgreSQL 17 contract for 20261203051300_vehicle_events_listing_updated_index.sql and
-- 20261203051500_classified_asks_live_fold.sql (the classified_ask_sources rule rows, the classified_asks_live fold and its
-- job). Synthetic rows only; never production. Run from the repo root in an empty disposable dm_asks_live_* database:
--   createdb dm_asks_live_ci
--   psql -X -v ON_ERROR_STOP=1 -d dm_asks_live_ci -f supabase/sql/test_classified_asks_live.sql
-- Fixtures keep only the columns the functions read. compute_taste_score is a stub; cron is a stub schema.
-- Covered: both migrations apply and apply again; the rule rows (admitted, requires_price, live hours from observed
-- lifetimes at the quantile once a source has min_endings endings, else the fallback); what is a live ask (open listing,
-- not a running auction bid, priced where the rule asks, witness clock inside live_hours, a scheduled end cut unless read
-- again after it); one row per vehicle (newest seen); public vehicles only; places only from anon-readable listing rows;
-- the change-stream cursor (lag, cap, resume); an ending and an expiry leave the fold; reverify re-folds a vehicle whose
-- car went private; grants (anon reads the fold and the rules, cannot run the job).
-- Not covered: the real taste scorer; production cost (measured on production after deploy, in the PR body).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_asks_live_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable dm_asks_live_* PostgreSQL 17 database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
SET TimeZone = 'UTC';

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql
  AS $$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING jobid $$;

CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL);
INSERT INTO public.observation_sources (slug) VALUES ('craigslist'), ('facebook_marketplace'), ('ksl'), ('ebay_motors'),
  ('classiccars-com'), ('gr-auto-gallery'), ('streetside-classics'), ('gateway-classic-cars'), ('bat');
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb, description text,
  updated_at timestamptz DEFAULT now());
CREATE TABLE public.monitored_auctions (id serial PRIMARY KEY, is_live boolean, auction_end_time timestamptz);
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable test fixture with only the columns read
-- guardrail-allow(center-key-fk): vehicle_events.vehicle_id: disposable test fixture with only the columns read
-- guardrail-allow(center-key-fk): vehicle_location_observations.vehicle_id: disposable test fixture with only the columns read
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable test fixture with only the columns read
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year integer, make text, model text, drivetrain text, body_style text, mileage integer,
  primary_image_url text, location text, is_public boolean, deleted_at timestamptz, listing_kind text,
  merged_into_vehicle_id uuid);
CREATE TABLE public.vehicle_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL, source_platform text, source_url text,
  current_price numeric, event_type text DEFAULT 'listing', event_status text, ended_at timestamptz,
  extraction_method text, extracted_at timestamptz DEFAULT now(), created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now(), metadata jsonb DEFAULT '{}'::jsonb);
CREATE TABLE public.vehicle_location_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL, source_type text NOT NULL,
  source_url text, observed_at timestamptz NOT NULL DEFAULT now(), city text, region_code text,
  latitude double precision, longitude double precision, confidence real, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, vehicles bigint, make text, family_id uuid,
  family text, matched text, year_start integer, year_end integer, PRIMARY KEY (make_l, model_l));
CREATE TABLE public.mv_family_year_prices (family_id uuid, year integer, basis text, year_from integer, year_to integer,
  n integer, offered integer, conflicts integer, thin boolean, p10 integer, p25 integer, p50 integer, p75 integer,
  p90 integer, prices integer[], dated integer, first_on date, last_on date, n_24m integer, by_source jsonb,
  as_of timestamptz, n_miles integer NOT NULL DEFAULT 0, miles integer[] NOT NULL DEFAULT '{}', miles_p50 integer,
  venues jsonb NOT NULL DEFAULT '{}', PRIMARY KEY (family_id, year, basis));
CREATE TABLE public.listing_exit_models (version text PRIMARY KEY, active boolean NOT NULL DEFAULT false,
  horizon_days integer NOT NULL, intercept double precision NOT NULL, features jsonb NOT NULL,
  base_rate double precision NOT NULL);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY, vehicle_id uuid, structured_data jsonb, extraction_method text, submitted_by_user_id uuid);
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS 'SELECT NULL::uuid';
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
CREATE POLICY garage_correction_private_read ON public.vehicle_observations FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'garage_owner_correction_v1' OR submitted_by_user_id = auth.uid());
GRANT SELECT ON public.vehicle_observations TO anon, authenticated;
GRANT SELECT ON public.mv_model_family_names, public.mv_family_year_prices, public.listing_exit_models TO anon, authenticated;
-- One family (Chevrolet c10) with sold prices and odometer readings for 1974.
INSERT INTO public.mv_model_family_names (make_l, model_l, family_id, family, year_start, year_end)
VALUES ('chevrolet', 'c10', '00000000-0000-4000-a000-000000000001', 'C/K', 1960, 1990);
INSERT INTO public.mv_family_year_prices (family_id, year, basis, year_from, year_to, n, offered, conflicts, thin,
  p25, p50, p75, prices, by_source, as_of, n_miles, miles, miles_p50)
VALUES ('00000000-0000-4000-a000-000000000001', 1974, 'sold', 1973, 1975, 20, 25, 0, false, 8000, 10000, 14000,
  ARRAY[5000,6000,7000,8000,9000,10000,11000,12000,14000,20000], '{"bat": 20}', now(), 10,
  ARRAY[10000,20000,30000,40000,50000,60000,70000,80000,90000,100000], 55000);
-- resolve_platform_slug as source_alias_mapping answers live (20261203 #4342) for the admitted platforms.
CREATE FUNCTION public.resolve_platform_slug(p text) RETURNS text LANGUAGE sql STABLE AS $f$
  SELECT CASE p WHEN 'ebay_motors' THEN 'ebay' WHEN 'gatewayclassiccars' THEN 'gateway-classic-cars'
    WHEN 'www.gatewayclassiccars.com' THEN 'gateway-classic-cars' WHEN 'facebook_marketplace' THEN 'facebook-marketplace'
    ELSE p END $f$;
GRANT EXECUTE ON FUNCTION public.resolve_platform_slug(text) TO anon, authenticated;
CREATE FUNCTION public.compute_taste_score(p_title text, p_parsed_year integer, p_parsed_make text, p_parsed_model text,
  p_location text DEFAULT NULL) RETURNS smallint LANGUAGE sql IMMUTABLE
AS $$ SELECT CASE WHEN lower(p_parsed_make) = 'chevrolet' THEN 70 ELSE 10 END::smallint $$;

\ir ../migrations/20261201125000_classified_listing_seen_at_index.sql
\ir ../migrations/20261203051300_vehicle_events_listing_updated_index.sql
\ir ../migrations/20261203051300_vehicle_events_listing_updated_index.sql
\ir ../migrations/20261203051500_classified_asks_live_fold.sql
\ir ../migrations/20261203051500_classified_asks_live_fold.sql

SELECT pg_temp.ok('rule rows: nine platforms, eBay and dealers need a price, craigslist does not',
  (SELECT count(*) FROM public.classified_ask_sources) = 9
  AND (SELECT requires_price FROM public.classified_ask_sources WHERE source_platform = 'ebay_motors')
  AND NOT (SELECT requires_price FROM public.classified_ask_sources WHERE source_platform = 'craigslist')
  AND (SELECT bool_and(live_hours = 168) FROM public.classified_ask_sources));
SELECT pg_temp.ok('one job scheduled', (SELECT count(*) FROM cron.job WHERE jobname = 'classified-asks-live-fold') = 1);

-- Vehicles 1..14 (Chevrolet unless said). 11 private, 12 non-vehicle item.
INSERT INTO public.vehicles (id, year, make, model, is_public, listing_kind)
SELECT ('00000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 1970 + i, 'Chevrolet', 'c10',
  i <> 11, CASE WHEN i = 12 THEN 'non_vehicle_item' END
FROM generate_series(1, 14) i;
CREATE FUNCTION pg_temp.v(i int) RETURNS uuid LANGUAGE sql IMMUTABLE
  AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid $$;

-- Vehicle 4 (1974): the car says 45,000 miles, its listing observation says 65,000 and a clean title.
UPDATE public.vehicles SET mileage = 45000 WHERE id = pg_temp.v(4);
INSERT INTO public.vehicle_observations (id, vehicle_id, structured_data, extraction_method) VALUES
  ('00000000-0000-4000-9000-000000000004', pg_temp.v(4), '{"mileage": "65000", "title_status": "Clean"}', 'ebay');

-- Craigslist endings so craigslist is measured: 40 ended listings that lived 10..49 hours (p75 = 39 h, the 30th of 40).
INSERT INTO public.vehicles (id, year, make, model, is_public)
SELECT ('00000000-0000-4000-8000-1' || lpad(i::text, 11, '0'))::uuid, 1980, 'Ford', 'f100', true FROM generate_series(1, 40) i;
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price, event_status, created_at, ended_at, updated_at)
SELECT ('00000000-0000-4000-8000-1' || lpad(i::text, 11, '0'))::uuid, 'craigslist', 'https://x.craigslist.org/' || i, 1000,
  'ended', now() - interval '20 days', now() - interval '20 days' + make_interval(hours => 9 + i), now() - interval '20 days'
FROM generate_series(1, 40) i;

INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price, created_at, updated_at, metadata) VALUES
  -- 1 eBay fixed price, read 1 h ago: live
  (pg_temp.v(1), 'ebay_motors', 'https://www.ebay.com/itm/1', 20000, now() - interval '1 hour', now() - interval '1 hour',
   '{"price_kind":"buy_it_now","listing_ends_at":"2099-01-01T00:00:00Z","listing_posted_at":"2026-11-30T00:00:00.000Z","source_observed_at":"2000-01-01T00:00:00Z"}'),
  -- 2 eBay auction bid: not an ask
  (pg_temp.v(2), 'ebay_motors', 'https://www.ebay.com/itm/2', 9000, now() - interval '1 hour', now() - interval '1 hour',
   '{"price_kind":"current_bid","listing_ends_at":"2099-01-01T00:00:00Z"}'),
  -- 3 eBay scheduled end passed, not read since: ended
  (pg_temp.v(3), 'ebay_motors', 'https://www.ebay.com/itm/3', 9000, now() - interval '3 days', now() - interval '3 days',
   jsonb_build_object('listing_ends_at', to_char(now() - interval '1 day', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                      'last_checked_at', to_char(now() - interval '2 days', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))),
  -- 4 eBay end passed but read again after it (renewed): live
  (pg_temp.v(4), 'ebay_motors', 'https://www.ebay.com/itm/4', 9000, now() - interval '3 days', now() - interval '3 hours',
   jsonb_build_object('observation_id', '00000000-0000-4000-9000-000000000004', 'listing_ends_at', to_char(now() - interval '1 day', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                      'last_checked_at', to_char(now() - interval '3 hours', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))),
  -- 5 eBay without a price: the rule asks for one
  (pg_temp.v(5), 'ebay_motors', 'https://www.ebay.com/itm/5', NULL, now() - interval '1 hour', now() - interval '1 hour', '{}'),
  -- 6 craigslist without a price: craigslist does not ask for one
  (pg_temp.v(6), 'craigslist', 'https://x.craigslist.org/6', NULL, now() - interval '1 hour', now() - interval '1 hour', '{}'),
  -- 7 eBay first seen 10 days ago, never read again: past 168 h
  (pg_temp.v(7), 'ebay_motors', 'https://www.ebay.com/itm/7', 5000, now() - interval '10 days', now() - interval '10 days', '{}'),
  -- 8 eBay first seen 10 days ago, read again 1 day ago: live
  (pg_temp.v(8), 'ebay_motors', 'https://www.ebay.com/itm/8', 5000, now() - interval '10 days', now() - interval '1 day',
   jsonb_build_object('last_checked_at', to_char(now() - interval '1 day', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))),
  -- 9 Marketplace lander row landed now with an old source sighting: not live
  (pg_temp.v(9), 'facebook_marketplace', 'https://www.facebook.com/marketplace/item/9', 4000, now() - interval '1 hour', now() - interval '1 hour',
   '{"source":"marketplace_listings","source_observed_at":"2026-01-01T00:00:00Z"}'),
  -- 10 dealer priced (live) and 13 dealer unpriced (refused)
  (pg_temp.v(10), 'GR Auto Gallery', 'https://www.grautogallery.com/vehicles/10', 45000, now() - interval '2 hours', now() - interval '2 hours', '{}'),
  (pg_temp.v(13), 'GR Auto Gallery', 'https://www.grautogallery.com/vehicles/13', NULL, now() - interval '2 hours', now() - interval '2 hours', '{}'),
  -- 11 private car, 12 non-vehicle item: never on the board
  (pg_temp.v(11), 'craigslist', 'https://x.craigslist.org/11', 3000, now() - interval '1 hour', now() - interval '1 hour', '{}'),
  (pg_temp.v(12), 'craigslist', 'https://x.craigslist.org/12', 3000, now() - interval '1 hour', now() - interval '1 hour', '{}'),
  -- 14 two live asks: craigslist seen 5 h ago and eBay seen 2 h ago; the newer wins. Plus a BaT listing (not admitted).
  (pg_temp.v(14), 'craigslist', 'https://x.craigslist.org/14', 8000, now() - interval '5 hours', now() - interval '5 hours', '{}'),
  (pg_temp.v(14), 'ebay_motors', 'https://www.ebay.com/itm/14', 8500, now() - interval '2 hours', now() - interval '2 hours', '{}'),
  (pg_temp.v(1), 'bat', 'https://bringatrailer.com/listing/x', 30000, now() - interval '10 minutes', now() - interval '10 minutes', '{}');
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_url, city, region_code, latitude, longitude, confidence) VALUES
  (pg_temp.v(1), 'listing', 'https://www.ebay.com/itm/1', 'Memphis', 'TN', 35.14, -90.05, 0.8),
  (pg_temp.v(6), 'listing', 'https://x.craigslist.org/6', 'Reno', 'NV', 39.5, -119.8, 0.4);
-- vehicle 4: a ZIP3-only listing row and its placed successor share the listing's observed_at; the newer landing wins.
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_url, observed_at, city, region_code, latitude, longitude, confidence, created_at) VALUES
  (pg_temp.v(4), 'listing', 'https://www.ebay.com/itm/4', '2026-11-29T00:00:00Z', NULL, 'NC', NULL, NULL, 0.6, now() - interval '1 day'),
  (pg_temp.v(4), 'listing', 'https://www.ebay.com/itm/4', '2026-11-29T00:00:00Z', 'Greensboro', 'NC', 36.07, -79.79, 0.7, now() - interval '1 hour');

-- craigslist needs 30 endings in this fixture (the live default is 200).
UPDATE public.classified_ask_sources SET min_endings = 30 WHERE source_platform = 'craigslist';
-- Runs until every source is measured, then folds.
DO $$ DECLARE r jsonb; i int := 0; BEGIN
  LOOP
    r := public.classified_asks_live_refold();
    i := i + 1;
    EXIT WHEN r ? 'runs' OR i > 20;
  END LOOP;
END $$;
SELECT public.classified_asks_live_refold();

SELECT pg_temp.ok('craigslist measured from its 40 endings at p75 (39 h); others keep the 168 h fallback',
  (SELECT measured_endings = 40 AND live_hours = 39 FROM public.classified_ask_sources WHERE source_platform = 'craigslist')
  AND (SELECT live_hours = 168 AND measured_endings = 0 FROM public.classified_ask_sources WHERE source_platform = 'ebay_motors'));
SELECT pg_temp.ok('the fold holds exactly vehicles 1, 4, 6, 8, 10, 14',
  (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM public.classified_asks_live)
  = ARRAY[pg_temp.v(1), pg_temp.v(4), pg_temp.v(6), pg_temp.v(8), pg_temp.v(10), pg_temp.v(14)]);
SELECT pg_temp.ok('vehicle 14 shows its newer eBay ask',
  (SELECT source_platform = 'ebay_motors' AND current_price = 8500 FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(14)));
SELECT pg_temp.ok('eBay row 1: posted_at is listed_at, a future scheduled end bounds nothing inside 168 h, place from the listing row',
  (SELECT listed_at = '2026-11-30T00:00:00Z'::timestamptz AND region_code = 'TN' AND latitude = 35.14 AND longitude = -90.05
          AND live_until = witnessed_at + interval '168 hours' AND card->>'price_kind' = 'buy_it_now'
          AND (card->>'lat')::numeric = 35.14 AND card->>'source' = 'ebay_motors'
   FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(1)));
SELECT pg_temp.ok('a placed successor with the same observed_at beats the ZIP3-only row by its newer landing',
  (SELECT region_code = 'NC' AND latitude = 36.07 FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(4)));
SELECT pg_temp.ok('a place under 0.50 confidence is not folded',
  (SELECT region_code IS NULL AND latitude IS NULL FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(6)));
SELECT pg_temp.ok('craigslist row lives 39 h from its witness; renewed eBay row lives from its later read',
  (SELECT live_until = witnessed_at + interval '39 hours' FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(6))
  AND (SELECT witnessed_at > now() - interval '4 hours' FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(4)));
SELECT pg_temp.ok('cursor is behind now by the lag and past the newest event',
  (SELECT (config_value->>'cursor_at')::timestamptz <= now() - interval '120 seconds'
   FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'));

-- An ending reaches the fold through the change stream; a private car leaves through reverify.
UPDATE public.vehicle_events SET ended_at = now() - interval '5 minutes', event_status = 'ended',
  updated_at = now() - interval '5 minutes' WHERE source_url = 'https://www.ebay.com/itm/1';
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.v(10);
UPDATE public.classified_asks_live SET folded_at = now() - interval '1 day' WHERE vehicle_id = pg_temp.v(10);
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('the ended eBay ask and the now-private dealer car left the fold',
  NOT EXISTS (SELECT 1 FROM public.classified_asks_live WHERE vehicle_id IN (pg_temp.v(1), pg_temp.v(10))));
-- An expired clock leaves on the next run.
UPDATE public.classified_asks_live SET live_until = now() - interval '1 minute' WHERE vehicle_id = pg_temp.v(8);
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('an expired row is dropped', NOT EXISTS (SELECT 1 FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(8)));

-- The cap: with fold_vehicles 10, a burst of 30 new asks folds over three runs, the cursor stopping at each cap.
UPDATE public.platform_config SET config_value = config_value || '{"fold_vehicles": 10, "reverify_vehicles": 0}'
 WHERE config_key = 'classified_asks_live_fold';
INSERT INTO public.vehicles (id, year, make, model, is_public)
SELECT ('00000000-0000-4000-8000-2' || lpad(i::text, 11, '0'))::uuid, 1985, 'GMC', 'jimmy', true FROM generate_series(1, 30) i;
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price, created_at, updated_at)
SELECT ('00000000-0000-4000-8000-2' || lpad(i::text, 11, '0'))::uuid, 'craigslist', 'https://x.craigslist.org/b' || i, 7000,
  now() - interval '10 minutes', now() - interval '200 seconds' + make_interval(secs => i) FROM generate_series(1, 30) i;
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('first capped run folds 10', (SELECT count(*) FROM public.classified_asks_live WHERE year = 1985) = 10);
SELECT public.classified_asks_live_refold();
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('three capped runs fold all 30', (SELECT count(*) FROM public.classified_asks_live WHERE year = 1985) = 30);

-- Grants.
SET ROLE anon;
SELECT pg_temp.ok('anon reads the fold and the rules',
  (SELECT count(*) FROM public.classified_asks_live) > 0 AND (SELECT count(*) FROM public.classified_ask_sources) = 9);
DO $$ BEGIN
  PERFORM public.classified_asks_live_refold();
  RAISE EXCEPTION 'anon ran the job';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS anon cannot run the job';
END $$;
RESET ROLE;
SELECT pg_temp.ok('gauge reports rows by source', (public.classified_asks_live_gauge()->'by_source') ? 'craigslist');

-- The board on the fold (20261203051700).
\ir ../migrations/20261203051700_classified_ask_board_reads_fold.sql
\ir ../migrations/20261203051700_classified_ask_board_reads_fold.sql
SET ROLE anon;
SELECT pg_temp.ok('board: every fold row in a 720 h window, by source and by region',
  (SELECT (b->>'matching')::int = (SELECT count(*) FROM public.classified_asks_live)
          AND (b->'population'->'by_source') ? 'ebay' AND NOT (b->'population'->'by_source') ? 'ebay_motors'
          AND (b->'population'->'by_source') ? 'craigslist'
          AND (b->>'window_hours')::int = 720 AND jsonb_array_length(b->'rows') = 5
          AND (b->'population'->'by_region') ? 'unplaced'
   FROM (SELECT public.classified_ask_board(p_hours => 720, p_limit => 5) b) x));
SELECT pg_temp.ok('board: the old nine-argument call shape still answers',
  (SELECT jsonb_typeof(public.classified_ask_board(72, NULL, NULL, NULL, NULL, NULL, 'newest', 40, 0)->'rows') = 'array'));
SELECT pg_temp.ok('board: window clamps at 2160 h',
  (SELECT (public.classified_ask_board(p_hours => 100000)->>'window_hours')::int = 2160));
SELECT pg_temp.ok('board: sources filter',
  (SELECT bool_and(r->>'source' = 'craigslist') AND count(*) > 0
   FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_limit => 200, p_sources => ARRAY['craigslist'])->'rows') r));
SELECT pg_temp.ok('board: sources filter takes a canonical slug',
  (SELECT bool_and(r->>'source' = 'ebay_motors') AND count(*) > 0
   FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_limit => 200, p_sources => ARRAY['ebay'])->'rows') r));
SELECT pg_temp.ok('board: keyset walks every row once, newest first, and next is null at the end',
  (WITH RECURSIVE walk(n, b) AS (
     SELECT 1, public.classified_ask_board(p_hours => 720, p_limit => 7)
     UNION ALL
     SELECT n + 1, public.classified_ask_board(p_hours => 720, p_limit => 7,
       p_before_listed_at => (b->'next'->>'listed_at')::timestamptz, p_before_id => (b->'next'->>'id')::uuid)
     FROM walk WHERE jsonb_typeof(b->'next') = 'object' AND n < 20)
   SELECT count(DISTINCT r->>'event_id') = count(*) AND count(*) = (SELECT count(*) FROM public.classified_asks_live)
   FROM walk, jsonb_array_elements(walk.b->'rows') r));
SELECT pg_temp.ok('board: new_since counts asks first seen after the cursor',
  (SELECT (public.classified_ask_board(p_hours => 720, p_new_since => now() - interval '90 minutes')->>'new_since')::int
          = (SELECT count(*) FROM public.classified_asks_live WHERE seen_at > now() - interval '90 minutes')));
RESET ROLE;
INSERT INTO public.vehicle_location_observations (vehicle_id, source_type, source_url, city, region_code, latitude, longitude, confidence)
VALUES (pg_temp.v(4), 'listing', 'https://www.ebay.com/itm/4', 'Las Vegas', 'NV', 36.17, -115.14, 0.9);
UPDATE public.classified_asks_live SET folded_at = now() - interval '2 days' WHERE vehicle_id = pg_temp.v(4);
UPDATE public.platform_config SET config_value = config_value || '{"reverify_vehicles": 50}' WHERE config_key = 'classified_asks_live_fold';
SELECT public.classified_asks_live_refold();
SET ROLE anon;
SELECT pg_temp.ok('board: region filter (case-insensitive) finds the reverified place',
  (SELECT jsonb_array_length(b->'rows') = 1 AND b->'rows'->0->>'vehicle_id' = pg_temp.v(4)::text
   FROM (SELECT public.classified_ask_board(p_hours => 720, p_regions => ARRAY['nv']) b) x));
SELECT pg_temp.ok('board: a page row carries what the listing says and places its miles among the family odometers',
  (SELECT bool_and(r->>'listing_mileage' = '65000' AND r->>'title_status' = 'clean' AND (r->>'read_miles')::int = 65000
          AND (r->'position'->'sold'->'miles'->>'at_or_below')::int = 6 AND (r->>'distance_mi') IS NOT NULL)
   FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_lat => 36.1, p_lng => -115.1,
          p_regions => ARRAY['NV'])->'rows') r));
DO $$ BEGIN
  PERFORM public.classified_ask_board(p_before_id => gen_random_uuid());
  RAISE EXCEPTION 'half a keyset was accepted';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS board: half a keyset is refused';
END $$;
RESET ROLE;

-- Canonical slug on page rows (20261203094300); the raw platform stays in 'source' for link rules.
\ir ../migrations/20261203094300_classified_ask_board_canonical_slug.sql
SET ROLE anon;
SELECT pg_temp.ok('board: a page row carries source (raw) and source_slug (canonical)',
  (SELECT bool_and(CASE r->>'source' WHEN 'ebay_motors' THEN r->>'source_slug' = 'ebay' ELSE r->>'source_slug' = r->>'source' END)
          AND bool_or(r->>'source' = 'ebay_motors')
   FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_limit => 200)->'rows') r));
RESET ROLE;

-- 20261203123700: unpriced dealer asks with a photo, source sweeps, places from vehicle_place_search (same listing URL),
-- the place drain, and the board population table.
-- guardrail-allow(center-key-fk): vehicle_place_search.vehicle_id: disposable test fixture with only the columns read
CREATE TABLE public.vehicle_place_search (
  vehicle_id uuid PRIMARY KEY, listing_url text, city text, state_code text, lat double precision, lng double precision,
  place_basis text, place_spread_mi integer, is_public boolean, folded_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.vehicle_place_search VALUES
  (pg_temp.v(14), 'https://www.ebay.com/itm/14', NULL, 'NC', 36.02, -79.91, 'zip3_mean', 40, true, now() - interval '3 hours'),
  (pg_temp.v(4), 'https://www.ebay.com/itm/4', 'Raleigh', 'NC', 35.78, -78.64, 'stated_point', NULL, true, now() - interval '3 hours'),
  -- another listing's place for vehicle 6 (not its craigslist URL): never this ask's point
  (pg_temp.v(6), 'https://www.ebay.com/itm/66', 'Sparks', 'NV', 39.53, -119.75, 'zcta_point', NULL, true, now() - interval '3 days');
-- Vehicle 13's unpriced GR Auto Gallery ask: its car has a photo. Its event's updated_at is behind the change cursor.
UPDATE public.vehicles SET primary_image_url = 'https://img.example/13.jpg' WHERE id = pg_temp.v(13);
SELECT pg_temp.ok('before: the unpriced dealer ask is not in the fold',
  NOT EXISTS (SELECT 1 FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(13)));
\ir ../migrations/20261203123700_classified_asks_live_more_sources_places.sql
\ir ../migrations/20261203123700_classified_asks_live_more_sources_places.sql
-- Exercise the replacement through the existing refold, board, stale fallback and grant tests.
\ir ../migrations/20261213043800_classified_ask_population_one_pass.sql
\ir ../migrations/20261213043800_classified_ask_population_one_pass.sql
SELECT pg_temp.ok('rules: dealer rows take the photo rule and a 6 h sweep and are due; change-stream sources are swept',
  (SELECT bool_and(admit_unpriced_with_photo AND sweep_every_hours = 6 AND swept_at IS NULL)
   FROM public.classified_ask_sources WHERE source_platform IN ('GR Auto Gallery', 'Streetside Classics', 'classiccars'))
  AND (SELECT bool_and(swept_at IS NOT NULL AND NOT admit_unpriced_with_photo)
       FROM public.classified_ask_sources WHERE source_platform IN ('ebay_motors', 'craigslist')));
SELECT pg_temp.ok('population table filled by the migration, one row per window',
  (SELECT count(*) FROM public.classified_ask_board_population) = 6);
UPDATE public.platform_config SET config_value = config_value || jsonb_build_object('place_cursor_at', now() - interval '1 day')
 WHERE config_key = 'classified_asks_live_fold_state';
UPDATE public.platform_config SET config_value = config_value || '{"reverify_vehicles": 0}' WHERE config_key = 'classified_asks_live_fold';
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('place: a changed place re-folds through its own cursor, only for vehicles in the fold',
  (SELECT (config_value->>'last_placed')::int = 2 AND (config_value->>'place_cursor_at')::timestamptz > now() - interval '4 hours'
   FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'));
SELECT pg_temp.ok('place: an ask whose listing row states no point takes the place fold''s, labelled zip3_mean with its spread',
  (SELECT latitude = 36.02 AND region_code = 'NC' AND card->>'place_basis' = 'zip3_mean' AND (card->>'place_spread_mi')::int = 40
   FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(14)));
SELECT pg_temp.ok('place: the listing''s own point still wins over the place fold',
  (SELECT latitude = 36.17 AND card->>'place_basis' = 'listing_point' FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(4)));
-- Every dealer source is swept, one a run.
SELECT public.classified_asks_live_refold();
SELECT public.classified_asks_live_refold();
SELECT public.classified_asks_live_refold();
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('sweep: the unpriced dealer ask with a photo is folded by its source''s sweep, unpriced',
  (SELECT current_price IS NULL AND tier IS NULL AND card->>'image' = 'https://img.example/13.jpg'
   FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(13)));
SELECT pg_temp.ok('sweep: every admitted source is swept and no sweep cursor is left',
  (SELECT bool_and(swept_at IS NOT NULL) FROM public.classified_ask_sources WHERE admitted)
  AND (SELECT NOT config_value ? 'sweep_platform' FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'));
UPDATE public.vehicles SET primary_image_url = NULL WHERE id = pg_temp.v(13);
SELECT pg_temp.ok('photo rule: without the photo the compute yields no row for it',
  NOT EXISTS (SELECT 1 FROM public.classified_asks_live_compute(ARRAY[pg_temp.v(13)])));
UPDATE public.vehicles SET primary_image_url = 'https://img.example/13.jpg' WHERE id = pg_temp.v(13);
UPDATE public.classified_ask_sources SET requires_price = true WHERE source_platform = 'craigslist';
SELECT pg_temp.ok('trigger: narrowing a rule keeps swept_at',
  (SELECT swept_at IS NOT NULL FROM public.classified_ask_sources WHERE source_platform = 'craigslist'));
UPDATE public.classified_ask_sources SET requires_price = false WHERE source_platform = 'craigslist';
SELECT pg_temp.ok('trigger: widening a rule clears swept_at (the next run walks the source)',
  (SELECT swept_at IS NULL FROM public.classified_ask_sources WHERE source_platform = 'craigslist'));
UPDATE public.classified_ask_sources SET swept_at = now() WHERE source_platform = 'craigslist';
SELECT pg_temp.ok('place: another listing''s place is not this ask''s point',
  (SELECT latitude IS NULL FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(6)));
-- The drain: vehicle 6's place fold now names its own craigslist URL, stamped before the place cursor.
UPDATE public.vehicle_place_search SET listing_url = 'https://x.craigslist.org/6', folded_at = now() - interval '3 days'
 WHERE vehicle_id = pg_temp.v(6);
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('drain: a fold row without a point takes its listing''s place on the next run',
  (SELECT latitude = 39.53 AND card->>'place_basis' = 'zcta_point' FROM public.classified_asks_live WHERE vehicle_id = pg_temp.v(6))
  AND (SELECT (config_value->>'last_drained')::int = 1 FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'));
SELECT public.classified_asks_live_refold();
SELECT pg_temp.ok('drain: nothing left to drain re-folds nothing; an unchanged place re-folds nothing',
  (SELECT (config_value->>'last_drained')::int = 0 AND (config_value->>'last_placed')::int = 0
   FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'));
SELECT pg_temp.ok('population: each run restates every window as the live aggregate',
  (SELECT bool_and(p.as_of > now() - interval '1 minute'
                   AND p.population = public.classified_ask_board_population_of(p.window_hours)->'population')
   FROM public.classified_ask_board_population p));

-- 20261203123900: the board reads the stored population; unfiltered newest pages from the index; filters stay exact.
\ir ../migrations/20261203123900_classified_ask_board_population_fast_path.sql
\ir ../migrations/20261203123900_classified_ask_board_population_fast_path.sql
SET ROLE anon;
SELECT pg_temp.ok('board: stored population and its as_of; matching is the stored asks',
  (SELECT b->'population' = p.population AND (b->>'population_as_of')::timestamptz = p.as_of
          AND (b->>'matching')::int = (p.population->>'asks')::int
          AND (b->>'matching')::int = (SELECT count(*) FROM public.classified_asks_live)
          AND (b->>'newest_seen_at')::timestamptz = p.newest_seen_at
   FROM (SELECT public.classified_ask_board(p_hours => 720, p_limit => 5) b) x
   JOIN public.classified_ask_board_population p ON p.window_hours = 720));
SELECT pg_temp.ok('board: a window not stored is aggregated live',
  (SELECT (b->>'population_as_of')::timestamptz = now() AND (b->>'matching')::int = (b->'population'->>'asks')::int
   FROM (SELECT public.classified_ask_board(p_hours => 700, p_limit => 5) b) x));
SELECT pg_temp.ok('board: keyset still walks every row once on the fast path',
  (WITH RECURSIVE walk(n, b) AS (
     SELECT 1, public.classified_ask_board(p_hours => 720, p_limit => 7)
     UNION ALL
     SELECT n + 1, public.classified_ask_board(p_hours => 720, p_limit => 7,
       p_before_listed_at => (b->'next'->>'listed_at')::timestamptz, p_before_id => (b->'next'->>'id')::uuid)
     FROM walk WHERE jsonb_typeof(b->'next') = 'object' AND n < 20)
   SELECT count(DISTINCT r->>'event_id') = count(*) AND count(*) = (SELECT count(*) FROM public.classified_asks_live)
   FROM walk, jsonb_array_elements(walk.b->'rows') r));
SELECT pg_temp.ok('board: rows come newest first on the fast path',
  (SELECT bool_and(a >= b) FROM (
     SELECT (r->>'listed_at')::timestamptz a, lead((r->>'listed_at')::timestamptz) OVER (ORDER BY o) b
     FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_limit => 200)->'rows') WITH ORDINALITY t(r, o)) z
   WHERE b IS NOT NULL));
SELECT pg_temp.ok('board: new_since on the fast path',
  (SELECT (public.classified_ask_board(p_hours => 720, p_new_since => now() - interval '90 minutes')->>'new_since')::int
          = (SELECT count(*) FROM public.classified_asks_live WHERE seen_at > now() - interval '90 minutes')));
SELECT pg_temp.ok('board: radius search is exact and counts only rows inside it (zip3 point labelled)',
  (SELECT (b->>'matching')::int = 1 AND b->'rows'->0->>'vehicle_id' = pg_temp.v(14)::text
          AND b->'rows'->0->>'place_basis' = 'zip3_mean' AND (b->'rows'->0->>'distance_mi')::numeric <= 100
          AND (b->'population'->>'asks')::int = (SELECT count(*) FROM public.classified_asks_live)
   FROM (SELECT public.classified_ask_board(p_hours => 720, p_lat => 36.07, p_lng => -79.79, p_radius_mi => 100) b) x));
SELECT pg_temp.ok('board: nearest sort with a point orders by distance',
  (SELECT bool_and(a <= b) FROM (
     SELECT (r->>'distance_mi')::numeric a, lead((r->>'distance_mi')::numeric) OVER (ORDER BY o) b
     FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_lat => 36.1, p_lng => -115.1, p_sort => 'nearest',
            p_limit => 200)->'rows') WITH ORDINALITY t(r, o)) z
   WHERE b IS NOT NULL));
SELECT pg_temp.ok('board: sources filter by slug, exact matching',
  (SELECT (b->>'matching')::int = (SELECT count(*) FROM public.classified_asks_live WHERE source_platform = 'ebay_motors')
          AND (SELECT bool_and(r->>'source' = 'ebay_motors') FROM jsonb_array_elements(b->'rows') r)
   FROM (SELECT public.classified_ask_board(p_hours => 720, p_limit => 200, p_sources => ARRAY['ebay']) b) x));
SELECT pg_temp.ok('board: page rows keep what the listing says and the canonical slug',
  (SELECT bool_and(r->>'listing_mileage' = '65000' AND r->>'title_status' = 'clean' AND r->>'source_slug' = 'ebay')
   FROM jsonb_array_elements(public.classified_ask_board(p_hours => 720, p_regions => ARRAY['NV'])->'rows') r
   WHERE r->>'vehicle_id' = pg_temp.v(4)::text));
DO $$ BEGIN
  PERFORM public.classified_ask_board_population_refresh();
  RAISE EXCEPTION 'anon refreshed the population';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS anon cannot refresh the population';
END $$;
RESET ROLE;
UPDATE public.classified_ask_board_population SET as_of = now() - interval '1 hour' WHERE window_hours = 72;
SET ROLE anon;
SELECT pg_temp.ok('board: a stale stored window falls back to the live aggregate',
  (SELECT (b->>'population_as_of')::timestamptz = now() FROM (SELECT public.classified_ask_board(p_hours => 72) b) x));
RESET ROLE;

-- Compare all keys and clocks to the independent live fallback in one transaction.
BEGIN;
SET LOCAL TimeZone = 'America/New_York';
CREATE TEMP TABLE saved_asks ON COMMIT DROP AS TABLE public.classified_asks_live;
SELECT public.classified_ask_board_population_refresh();
SELECT pg_temp.ok('refresh keeps every fold row, card and witness intact',
  NOT EXISTS (TABLE saved_asks EXCEPT TABLE public.classified_asks_live)
  AND NOT EXISTS (TABLE public.classified_asks_live EXCEPT TABLE saved_asks));
UPDATE public.platform_config SET config_value = config_value ||
  '{"population_windows":[0,1,"3",3,"bad",25,9999]}'::jsonb WHERE config_key = 'classified_asks_live_fold';

-- Two source spellings, exact left edge, just outside, exact expiry and an empty narrow window.
WITH numbered AS (
  SELECT vehicle_id, row_number() OVER (ORDER BY vehicle_id) AS n FROM public.classified_asks_live
)
UPDATE public.classified_asks_live f SET
  seen_at = now() - CASE n WHEN 1 THEN interval '3 hours' WHEN 2 THEN interval '2 hours'
                       WHEN 3 THEN interval '3 hours 1 microsecond' ELSE interval '25 hours' END,
  live_until = CASE WHEN n > 3 THEN now() ELSE now() + interval '1 minute' END,
  source_platform = CASE WHEN n = 1 THEN 'gatewayclassiccars' ELSE 'www.gatewayclassiccars.com' END,
  region_code = CASE WHEN n = 1 THEN NULL ELSE 'nv' END,
  tier = CASE WHEN n = 1 THEN NULL ELSE 'A' END,
  taste = CASE WHEN n = 1 THEN 59 ELSE 60 END
FROM numbered WHERE numbered.vehicle_id = f.vehicle_id;
SELECT pg_temp.ok('clamp, deduplicate and remove obsolete windows', public.classified_ask_board_population_refresh() = 4);
SELECT pg_temp.ok('one pass matches live fallback for every configured window, including null clocks',
  (SELECT array_agg(window_hours ORDER BY window_hours) = ARRAY[1,3,25,2160]
    AND bool_and(as_of = now() AND since = now() - make_interval(hours => window_hours)
      AND jsonb_build_object('population', population, 'newest_at', newest_at, 'newest_seen_at', newest_seen_at)
          = public.classified_ask_board_population_of(window_hours))
   FROM public.classified_ask_board_population));
SET LOCAL ROLE anon;
SELECT pg_temp.ok('anon sees the inclusive edge, exact expiry and canonical source totals',
  (SELECT (b->>'matching')::int = 2 AND jsonb_array_length(b->'rows') = 2
     AND b->'population' @> '{"asks":2,"in_band":1,"by_source":{"gateway-classic-cars":2},
                             "by_region":{"unplaced":1,"NV":1},"by_tier":{"unpriced":1,"A":1}}'::jsonb
   FROM (SELECT public.classified_ask_board(p_hours => 3) b) x));
RESET ROLE;
UPDATE public.platform_config SET config_value = config_value - 'population_windows'
 WHERE config_key = 'classified_asks_live_fold';
SELECT pg_temp.ok('missing config falls back to six windows', public.classified_ask_board_population_refresh() = 6);
ROLLBACK;

-- 20261203194100: Craigslist search cards. A sighting clock caps a card episode; rows without it are unchanged.
\ir ../migrations/20261203194100_craigslist_search_card_asks.sql
\ir ../migrations/20261203194100_craigslist_search_card_asks.sql
SELECT pg_temp.ok('cards: one config row, one job',
  (SELECT count(*) FROM public.platform_config WHERE config_key = 'craigslist_cards') = 1
  AND (SELECT count(*) FROM cron.job WHERE jobname = 'craigslist-search-cards' AND schedule = '1-59/5 * * * *') = 1);
SELECT pg_temp.ok('cards: a sighting holds its stated hours from the newest witness',
  public.classified_ask_live_until(now() - interval '100 hours',
    jsonb_build_object('last_checked_at', (now() - interval '10 hours')::text, 'sighting_live_hours', 72), 745)
  = (SELECT least(now() - interval '10 hours', now()) + interval '72 hours'));
SELECT pg_temp.ok('cards: a sighting not re-stamped expires',
  public.classified_ask_live_until(now() - interval '80 hours',
    jsonb_build_object('last_checked_at', (now() - interval '80 hours')::text, 'sighting_live_hours', 72), 745) < now());
SELECT pg_temp.ok('cards: a row without the key keeps the rule hours',
  public.classified_ask_live_until(now() - interval '80 hours', '{}'::jsonb, 745)
  = now() - interval '80 hours' + interval '745 hours');
SELECT pg_temp.ok('cards: a sighting longer than the rule is cut to the rule',
  public.classified_ask_live_until(now() - interval '1 hour', '{"sighting_live_hours": 500}'::jsonb, 168)
  = now() - interval '1 hour' + interval '168 hours');
SELECT pg_temp.ok('cards: junk sighting values are ignored',
  public.classified_ask_live_until(now() - interval '1 hour', '{"sighting_live_hours": "0"}'::jsonb, 168)
    = now() - interval '1 hour' + interval '168 hours'
  AND public.classified_ask_live_until(now() - interval '1 hour', '{"sighting_live_hours": "9999"}'::jsonb, 168)
    = now() - interval '1 hour' + interval '168 hours'
  AND public.classified_ask_live_until(now() - interval '1 hour', '{"sighting_live_hours": "x"}'::jsonb, 168)
    = now() - interval '1 hour' + interval '168 hours');
SELECT pg_temp.ok('cards: a stated end still cuts a sighting',
  public.classified_ask_live_until(now() - interval '1 hour',
    jsonb_build_object('sighting_live_hours', 72, 'listing_ends_at', (now() + interval '5 hours')::text), 745)
  = now() + interval '5 hours');
-- 20261203194300: the fold is vacuumed at 2% so index-only board scans stay index-only.
\ir ../migrations/20261203194300_classified_asks_live_autovacuum.sql
\ir ../migrations/20261203194300_classified_asks_live_autovacuum.sql
SELECT pg_temp.ok('fold: vacuumed at 2% of rows, analyzed at 5%',
  (SELECT reloptions @> ARRAY['autovacuum_vacuum_scale_factor=0.02', 'autovacuum_analyze_scale_factor=0.05']
   FROM pg_class WHERE oid = 'public.classified_asks_live'::regclass));

-- 20261203195100: the card run walks 12 pages, landings stay at 3.
\ir ../migrations/20261203195100_craigslist_cards_canary_pages.sql
SELECT pg_temp.ok('cards: 12 pages, 3 landings a run',
  (SELECT config_value->>'max_pages' = '12' AND config_value->>'max_land' = '3' FROM public.platform_config WHERE config_key = 'craigslist_cards'));

-- 20261203210500: the card run lands up to 30 a run under the same IO ceiling.
\ir ../migrations/20261203210500_craigslist_cards_land_budget.sql
SELECT pg_temp.ok('cards: 30 landings, 200 stamps, IO ceiling 3',
  (SELECT config_value->>'max_land' = '30' AND config_value->>'max_stamps' = '200' AND config_value->>'max_io_waiters' = '3'
   FROM public.platform_config WHERE config_key = 'craigslist_cards'));

-- 20261203221500: the card lander is paused.
\ir ../migrations/20261203221500_craigslist_cards_pause.sql
SELECT pg_temp.ok('cards: paused', (SELECT config_value->>'enabled' = 'false' FROM public.platform_config WHERE config_key = 'craigslist_cards'));

-- 20261203231500: the card lander resumes at 30 landings a run.
\ir ../migrations/20261203231500_craigslist_cards_resume.sql
SELECT pg_temp.ok('cards: resumed at 30 a run', (SELECT config_value->>'enabled' = 'true' AND config_value->>'max_land' = '30'
  FROM public.platform_config WHERE config_key = 'craigslist_cards'));
