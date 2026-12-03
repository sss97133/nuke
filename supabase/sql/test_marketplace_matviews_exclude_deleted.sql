-- Empty disposable PG17 only. Proves 20261204003000_marketplace_matviews_exclude_deleted.sql: marketplace_velocity and
-- marketplace_metro_pulse stop counting a deleted public car (and still exclude a private one), keep their unique indexes
-- so REFRESH ... CONCURRENTLY runs, and anon can SELECT them. Starts from production's definitions (pg_get_viewdef,
-- 2026-12-03). Which assertion fails without the fix: "velocity: deleted car not counted" and "metro: deleted car not
-- counted". Rows are a disposable database's rows, never testimony.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TABLE public.vehicles (id serial PRIMARY KEY, is_public boolean, deleted_at timestamptz, city text, state text, make text,
  year integer, auction_status text, sale_status text, sale_price numeric, bat_seller text);
INSERT INTO public.vehicles (is_public, deleted_at, city, state, make, year, auction_status, sale_status, sale_price, bat_seller) VALUES
  (true,  NULL,  'Las Vegas', 'NV', 'Chevrolet', 1973, 'sold',   'sold', 30000, 's1'),
  (true,  NULL,  'Las Vegas', 'NV', 'Chevrolet', 1979, 'active', NULL,   20000, 's2'),
  (true,  NULL,  'Las Vegas', 'NV', 'Ford',      1966, 'sold',   'sold', 40000, 's3'),
  (true,  now(), 'Las Vegas', 'NV', 'Chevrolet', 1970, 'sold',   'sold', 900000, 's4'),  -- deleted, still public
  (false, NULL,  'Las Vegas', 'NV', 'Chevrolet', 1971, 'sold',   'sold', 800000, 's5'),  -- private
  (true,  now(), 'Reno', 'NV', 'Ford', 1960, 'sold', 'sold', 1, 'r1'), (true, now(), 'Reno', 'NV', 'Ford', 1961, 'sold', 'sold', 1, 'r2'),
  (true,  now(), 'Reno', 'NV', 'Ford', 1962, 'sold', 'sold', 1, 'r3');                     -- a metro made only of deleted cars

-- production's definitions before the fix
CREATE MATERIALIZED VIEW public.marketplace_velocity AS
 SELECT city, state, make, (count(*))::integer AS total_listings,
    (count(*) FILTER (WHERE (auction_status = 'active'::text)))::integer AS active_count,
    (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::integer AS sold_count,
    round(avg(sale_price) FILTER (WHERE ((auction_status = 'active'::text) AND (sale_price > 0))), 0) AS avg_active_price,
    round(avg(sale_price) FILTER (WHERE (((sale_status = 'sold'::text) OR (auction_status = 'sold'::text)) AND (sale_price > 0))), 0) AS avg_sold_price,
    NULL::numeric AS avg_hours_on_market,
    round(((100.0 * (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::numeric) / (NULLIF(count(*), 0))::numeric), 1) AS turnover_pct
   FROM vehicles v
  WHERE (is_public AND (city IS NOT NULL) AND (state IS NOT NULL) AND (city <> ''::text) AND (state <> ''::text) AND (make IS NOT NULL) AND (year IS NOT NULL))
  GROUP BY city, state, make;
CREATE UNIQUE INDEX marketplace_velocity_state_city_make_idx ON public.marketplace_velocity (state, city, make);
CREATE MATERIALIZED VIEW public.marketplace_metro_pulse AS
 SELECT ((city || ', '::text) || state) AS metro, (count(*))::integer AS total_listings,
    (count(*) FILTER (WHERE (auction_status = 'active'::text)))::integer AS active,
    (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::integer AS sold,
    (round(avg(sale_price) FILTER (WHERE (sale_price > 0)), 0))::integer AS avg_price,
    round(((100.0 * (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::numeric) / (NULLIF(count(*), 0))::numeric), 1) AS turnover_pct,
    (round(avg(year) FILTER (WHERE (year IS NOT NULL)), 0))::integer AS avg_year,
    (count(DISTINCT bat_seller))::integer AS unique_sellers
   FROM vehicles v
  WHERE (is_public AND (city IS NOT NULL) AND (state IS NOT NULL) AND (city <> ''::text) AND (state <> ''::text) AND (year IS NOT NULL))
  GROUP BY city, state
 HAVING (count(*) >= 3);
CREATE UNIQUE INDEX marketplace_metro_pulse_metro_idx ON public.marketplace_metro_pulse (metro);
CREATE INDEX marketplace_metro_pulse_total_listings_idx ON public.marketplace_metro_pulse (total_listings DESC);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.marketplace_velocity, public.marketplace_metro_pulse TO anon, authenticated;

DO $$ BEGIN
  IF (SELECT total_listings FROM public.marketplace_velocity WHERE city = 'Las Vegas' AND make = 'Chevrolet') <> 3 THEN
    RAISE EXCEPTION 'fixture: before the fix the deleted car is counted'; END IF;
END $$;

\ir ../migrations/20261204003000_marketplace_matviews_exclude_deleted.sql

CREATE FUNCTION pg_temp.t(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;

SET ROLE anon;
SELECT pg_temp.t((SELECT total_listings = 2 AND sold_count = 1 AND avg_sold_price = 30000
                    FROM public.marketplace_velocity WHERE city = 'Las Vegas' AND make = 'Chevrolet'), 'velocity: deleted car not counted');
SELECT pg_temp.t(NOT EXISTS (SELECT 1 FROM public.marketplace_velocity WHERE city = 'Reno'), 'velocity: all-deleted metro gone');
SELECT pg_temp.t((SELECT total_listings = 3 AND sold = 2 AND avg_price = 30000 AND unique_sellers = 3
                    FROM public.marketplace_metro_pulse WHERE metro = 'Las Vegas, NV'), 'metro: deleted car not counted');
SELECT pg_temp.t(NOT EXISTS (SELECT 1 FROM public.marketplace_metro_pulse WHERE metro = 'Reno, NV'), 'metro: all-deleted metro gone');
SELECT pg_temp.t(NOT has_table_privilege('anon', 'public.marketplace_velocity', 'INSERT'), 'anon: select only');
RESET ROLE;

REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_velocity;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_metro_pulse;
SELECT pg_temp.t(to_regclass('public.marketplace_velocity_next') IS NULL AND to_regclass('public.marketplace_metro_pulse_next') IS NULL,
                 'no _next leftovers; concurrent refresh runs');
