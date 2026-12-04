-- Contract for 20261204011500_fold_population_skips_house_facet (empty disposable PG17; the two tables the population
-- CTEs read are stubbed; the body is production's, from the revert file, and its md5 is checked against the guard).
-- Asserts: the patched body's own cen/pop_direct text, run over fixture rows, takes a house's car census and never its
-- whole-house department facet, even when the facet is newer; a house with only a facet gets no population (unknown);
-- other census methods are unchanged; applied twice (patched once); only the service role executes; the revert
-- restores the body byte for byte.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.source_census') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text, display_name text, created_at timestamptz DEFAULT now());
CREATE TABLE public.source_census (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid REFERENCES public.observation_sources(id),
  universe_total integer, universe_active integer, universe_historical integer, census_method text, census_confidence numeric,
  census_at timestamptz);
\ir revert_20261204011500_fold_population_skips_house_facet.sql
-- as in production
REVOKE ALL ON FUNCTION public.record_market_source_day() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_market_source_day() TO service_role;
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.record_market_source_day()'::regprocedure) = 'b541d8bca3657253a498b46cee3a9a33',
    'the fixture is production''s fold body';
END $$;
CREATE TABLE public.before_def AS SELECT md5(pg_get_functiondef('public.record_market_source_day()'::regprocedure)) AS d;

INSERT INTO public.observation_sources (id, slug, display_name) VALUES
  ('00000000-0000-4000-8000-0000000000b1', 'fixturehouse', 'Fixture House'),
  ('00000000-0000-4000-8000-0000000000b2', 'facetonly', 'Facet Only'),
  ('00000000-0000-4000-8000-0000000000b3', 'counted', 'Counted');
INSERT INTO public.source_census (source_id, universe_total, universe_historical, census_method, census_confidence, census_at) VALUES
  ('00000000-0000-4000-8000-0000000000b1', 34101, NULL, 'search_index', 0.9, now() - interval '40 days'),
  ('00000000-0000-4000-8000-0000000000b1', 3482946, 2524687, 'house_department_facet', 0.9, now() - interval '20 days'),
  ('00000000-0000-4000-8000-0000000000b2', 312381, 200000, 'house_department_facet', 0.9, now() - interval '5 days'),
  ('00000000-0000-4000-8000-0000000000b3', 270391, 269111, 'enumerated', 0.98, now() - interval '30 days');

-- The population the fold would take, from the body's own cen and pop_direct text (the first cen CTE through pop_direct).
CREATE FUNCTION pg_temp.population() RETURNS TABLE (nslug text, universe_total integer, census_method text) LANGUAGE plpgsql AS $$
DECLARE d text := pg_get_functiondef('public.record_market_source_day()'::regprocedure); s int; e int;
BEGIN
  s := position('cen AS (' IN d);
  e := position('), lan AS (' IN d);
  IF s = 0 OR e < s THEN RAISE EXCEPTION 'population CTEs not found in the body'; END IF;
  RETURN QUERY EXECUTE 'WITH ' || substr(d, s, e - s + 1) || ' SELECT nslug, universe_total, census_method FROM pop_direct';
END $$;

-- 0 before: the newer whole-house facet is the house's population
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM pg_temp.population() p WHERE p.nslug = 'fixturehouse';
  ASSERT r.census_method = 'house_department_facet' AND r.universe_total = 3482946, format('0 the facet won before: %s', r);
END $$;

\ir ../migrations/20261204011500_fold_population_skips_house_facet.sql
CREATE TABLE public.after_def AS SELECT md5(prosrc) AS p FROM pg_proc WHERE oid = 'public.record_market_source_day()'::regprocedure;
\ir ../migrations/20261204011500_fold_population_skips_house_facet.sql

DO $$ DECLARE r record; n int; BEGIN
  SELECT * INTO r FROM pg_temp.population() p WHERE p.nslug = 'fixturehouse';
  ASSERT r.census_method = 'search_index' AND r.universe_total = 34101, format('1 the car census, not the newer facet: %s', r);
  SELECT count(*) INTO n FROM pg_temp.population() p WHERE p.nslug = 'facetonly';
  ASSERT n = 0, '2 a house with only a whole-house facet has no population (unknown)';
  SELECT * INTO r FROM pg_temp.population() p WHERE p.nslug = 'counted';
  ASSERT r.census_method = 'enumerated' AND r.universe_total = 270391, format('3 other methods unchanged: %s', r);
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.record_market_source_day()'::regprocedure) = (SELECT p FROM public.after_def),
    '4 applied twice, patched once';
  ASSERT NOT has_function_privilege('anon', 'public.record_market_source_day()', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.record_market_source_day()', 'EXECUTE')
     AND has_function_privilege('service_role', 'public.record_market_source_day()', 'EXECUTE'), '5 grants kept';
  RAISE NOTICE 'patched md5 %', (SELECT p FROM public.after_def);
END $$;

\ir revert_20261204011500_fold_population_skips_house_facet.sql
DO $$ BEGIN
  ASSERT md5(pg_get_functiondef('public.record_market_source_day()'::regprocedure)) = (SELECT d FROM public.before_def), '6 the revert restores the body';
END $$;
