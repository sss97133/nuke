-- From the repository root in an empty, disposable PostgreSQL 17 database:
-- psql -X -d dm_refinement_house -f supabase/sql/test_market_house_census_provenance.sql
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.source_census') IS NOT NULL OR to_regclass('public.v_market_house_coverage') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* PostgreSQL 17 database';
  END IF;
END $$;

-- Only the referenced columns, with the live types (including the confidence typmod).
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE);
CREATE TABLE public.source_census (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid REFERENCES public.observation_sources,
  census_at timestamptz, universe_total integer, universe_historical integer,
  census_method text, census_confidence numeric(3,2), by_year jsonb
);
CREATE TABLE public.mv_source_target_landed (source_slug text, landed bigint, landed_lots bigint);
CREATE TABLE public.mv_treemap_outcomes (source_name text, sold_amount numeric);
CREATE TABLE public.mv_family_sales (source text, sale_date date, usd bigint);

-- Load the actual label resolver, previous view and roster reader without unrelated migration effects.
\set labels `sed -n '/^CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text)/,/^[$]function[$];/p' supabase/migrations/20261210043900_market_venue_fb_and_future_sale_guard.sql`
SELECT :'labels' \gexec
\set previous `sed -n '/^CREATE VIEW public.v_market_house_coverage AS$/,/^  ORDER BY o.confirmed_sold DESC, o.house;$/p' supabase/migrations/20261210203300_market_gate_bonhams_and_settling.sql`
SELECT :'previous' \gexec
\set roster `sed -n '/^CREATE OR REPLACE FUNCTION public.market_measured_houses()/,/^[$]function[$];/p' supabase/migrations/20261018140000_market_measurement_scoreboard.sql`
SELECT :'roster' \gexec

GRANT SELECT ON public.v_market_house_coverage TO pg_monitor;
GRANT SELECT (source_slug, census_method) ON public.v_market_house_coverage TO pg_read_all_stats;

-- Synthetic counts. The two slugs per label exercise the existing cross-source elections.
INSERT INTO public.mv_source_target_landed (source_slug, landed_lots) VALUES
  ('mecumauctions', 5), ('mecum', 1112), ('bat', 985), ('bringatrailer', 12),
  ('bonhams', 95), ('broad-arrow', 90), ('goodingco', 1), ('gooding', 80),
  ('collectingcars', 99), ('pcarmarket', 10), ('classiccom', 8999), ('carsandbids', 4),
  ('rmsothebys', 73);
INSERT INTO public.observation_sources (slug) SELECT source_slug FROM public.mv_source_target_landed;
INSERT INTO public.source_census
  (source_id, census_at, universe_total, universe_historical, census_method, census_confidence, by_year)
SELECT s.id, timestamptz '2026-01-01 UTC' + v.d * interval '1 day', v.n, v.hist, v.method, v.conf, v.y::jsonb
FROM (VALUES
  ('mecumauctions', 1, 1000, NULL, 'algolia_index_pull', .90, '{"2025":1000}'),
  ('mecum',         2, 1350, 1300, 'search_index',       .95, '{}'),
  ('bat',           1, 1000,  995, NULL,                 .98, '{"2025":990}'),
  ('bringatrailer', 2, 1050, 1050, 'api_count',          .95, '{}'),
  ('bonhams',       1,  100,  100, 'search_index',      NULL, '{"2025":100}'),
  ('bonhams',       2, 5000, 5000, 'house_department_facet', .90, '{}'),
  ('broad-arrow',   1,  100,  100, 'sitemap',            .60, '{"2025":98}'),
  ('goodingco',     1, NULL, NULL, 'unknown',            .20, '{"2025":3}'),
  ('gooding',       2,  100,  100, 'enumerated',         .87, '{}'),
  ('collectingcars',1,  100,  100, 'api_count',          .96, NULL),
  ('pcarmarket',    1,    0, NULL, 'bounded',            .30, '{"2025":0}'),
  ('pcarmarket',    2,   20,   20, 'api_count',          .80, '{}'),
  ('rmsothebys',    1,  100,  100, 'sitemap',            .85, 'null'),
  ('rmsothebys',    2,  101,  101, 'sitemap',            .88, NULL),
  ('classiccom',    1,10000,10000, 'sitemap',            .76, '{"2025":10000}'),
  ('carsandbids',   1,   10, NULL, 'enumerated',         .70, '{"2025":10}')
) v(slug,d,n,hist,method,conf,y) JOIN public.observation_sources s USING (slug);

INSERT INTO public.mv_treemap_outcomes
SELECT house, 1 FROM (VALUES
  ('Bring a Trailer', 6), ('Mecum', 5), ('Bonhams', 4), ('Broad Arrow', 3),
  ('Gooding & Co', 1), ('Collecting Cars', 1), ('PCarMarket', 1), ('Classic.com', 1),
  ('Cars & Bids', 1), ('RM Sotheby''s', 1), ('No census', 1)
) v(house,n) CROSS JOIN LATERAL generate_series(1,n);
INSERT INTO public.mv_family_sales
SELECT 'Mecum', current_date - d, d + 2 FROM unnest(ARRAY[-1,0,364,365,729,730]) d;

-- Capture both the outward contract and every non-provenance value before changing the view.
CREATE TEMP VIEW view_shape AS
SELECT c.oid, c.relowner, c.relacl, c.reloptions, a.attnum, a.attname, a.atttypid, a.atttypmod, a.attcollation, a.attacl
FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid
WHERE c.oid = 'public.v_market_house_coverage'::regclass AND a.attnum > 0 AND NOT a.attisdropped;
CREATE TEMP TABLE original_shape AS TABLE view_shape;
CREATE TEMP VIEW measures AS
SELECT to_jsonb(h) - ARRAY['source_slug','census_method','census_confidence'] AS row_data
FROM public.v_market_house_coverage h;
CREATE TEMP TABLE original_measures AS TABLE measures;
CREATE TEMP TABLE original_roster AS SELECT public.market_measured_houses() AS houses;

-- Include two independent nulls in the winning row, a null total falling back to pop,
-- a zero total that must win, and a JSON null that supplies a total but no eligible years.
CREATE TEMP TABLE expected AS SELECT * FROM (VALUES
  ('Mecum',           'mecumauctions', 'algolia_index_pull', .90),
  ('Bring a Trailer', 'bat',           NULL,                 .98),
  ('Bonhams',         'bonhams',       'search_index',      NULL),
  ('Broad Arrow',     'broad-arrow',   'sitemap',            .60),
  ('Gooding & Co',    'gooding',       'enumerated',         .87),
  ('Collecting Cars', 'collectingcars','api_count',          .96),
  ('PCarMarket',      'pcarmarket',    'bounded',            .30),
  ('Classic.com',     'classiccom',    'sitemap',            .76),
  ('Cars & Bids',     'carsandbids',   'enumerated',         .70),
  ('RM Sotheby''s',   'rmsothebys',    'sitemap',            .85),
  ('No census',       NULL,            NULL,                NULL)
) v(house,source_slug,census_method,census_confidence);
CREATE TEMP VIEW provenance AS
SELECT house, source_slug, census_method, census_confidence FROM public.v_market_house_coverage;

CREATE FUNCTION pg_temp.check_house_coverage() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS ((TABLE view_shape EXCEPT ALL TABLE original_shape)
             UNION ALL (TABLE original_shape EXCEPT ALL TABLE view_shape)) THEN
    RAISE EXCEPTION 'View identity, owner, grants, options or columns changed';
  END IF;
  IF EXISTS ((TABLE measures EXCEPT ALL TABLE original_measures)
             UNION ALL (TABLE original_measures EXCEPT ALL TABLE measures)) THEN
    RAISE EXCEPTION 'House membership or a non-provenance field changed';
  END IF;
  IF EXISTS ((TABLE provenance EXCEPT ALL TABLE expected)
             UNION ALL (TABLE expected EXCEPT ALL TABLE provenance)) THEN
    RAISE EXCEPTION 'Metadata must come entirely from the row supplying census_total';
  END IF;
  IF public.market_measured_houses() IS DISTINCT FROM (SELECT houses FROM original_roster)
     OR public.market_measured_houses() IS DISTINCT FROM ARRAY['Bring a Trailer','Mecum','Bonhams','Broad Arrow'] THEN
    RAISE EXCEPTION 'Measured roster or ordering changed';
  END IF;
  IF NOT EXISTS (SELECT FROM public.v_market_house_coverage WHERE house = 'Mecum'
                 AND landed_pct = 111.2 AND qualified_measured AND sold_12m = 2 AND sold_prior_12m = 2)
     OR NOT EXISTS (SELECT FROM public.v_market_house_coverage WHERE house = 'Classic.com'
                    AND landed_pct = 90.0 AND NOT qualified_measured)
     OR NOT EXISTS (SELECT FROM public.v_market_house_coverage WHERE house = 'RM Sotheby''s'
                    AND census_total = 100 AND NOT has_by_year) THEN
    RAISE EXCEPTION 'Overrun, date boundaries, unrounded floor or unknown year changed';
  END IF;
END $$;

\ir ../migrations/20261213040730_market_house_census_provenance.sql
SELECT pg_temp.check_house_coverage();
\ir ../migrations/20261213040730_market_house_census_provenance.sql
SELECT pg_temp.check_house_coverage();
\echo PASS market house census provenance and replay
