-- Fresh PG17, run from root with scripts/ci/run-db-contracts.sh test_classified_ask_finds_scope_estimate.sql
-- classified_ask_finds: the project sorts' "scope" step returns the same rows and is no longer estimated at one row.
\set ON_ERROR_STOP on
\ir test_classified_ask_finds_short_page.sql

-- The step as each body has it, for one sort and page.
CREATE FUNCTION pg_temp.scope_sql(p_sort text, p_page uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT replace(replace(split_part(split_part(prosrc, 'WITH scope AS MATERIALIZED (', 2), '), choices AS (', 1),
    'v_sort', quote_literal(p_sort) || '::text'), 'v_page', quote_literal(p_page::text) || '::uuid[]')
  FROM pg_proc WHERE proname = 'classified_ask_finds' $$;
CREATE FUNCTION pg_temp.scope_rows(p_sql text) RETURNS text[] LANGUAGE plpgsql AS $$
DECLARE r text[];
BEGIN
  EXECUTE format('SELECT coalesce(array_agg(s::text ORDER BY s::text), ''{}'') FROM (%s) s', p_sql) INTO r;
  RETURN r;
END $$;
CREATE FUNCTION pg_temp.scope_estimate(p_sql text) RETURNS numeric LANGUAGE plpgsql AS $$
DECLARE j json;
BEGIN
  EXECUTE 'EXPLAIN (FORMAT json) ' || p_sql INTO j;
  RETURN (j->0->'Plan'->>'Plan Rows')::numeric;
END $$;

-- 6,000 ordinary ads inside the window, and one ad for each price at an edge of the test.
UPDATE public.classified_asks_live a SET source_platform='craigslist', region_code=(ARRAY['CA','TX','NV'])[1+i%3],
  current_price=1000+i, seen_at=now()-interval '1 hour', live_until=now()+interval '1 day'
FROM generate_series(1001,7000) i WHERE a.vehicle_id=md5(i::text)::uuid;
CREATE TEMP TABLE edge AS SELECT i, p::numeric AS price, keep FROM (VALUES
  (1001,'NaN',false), (1002,'Infinity',false), (1003,'-Infinity',false), (1004,NULL,false), (1005,'99.99',false),
  (1006,'123',false), (1007,'1234',false), (1008,'12345',false), (1009,'123456',false), (1010,'0',false),
  (1011,'100',true), (1012,'123.5',true), (1013,'99999999999',true)) x(i, p, keep);
UPDATE public.classified_asks_live a SET current_price=e.price FROM edge e WHERE a.vehicle_id=md5(e.i::text)::uuid;
CREATE INDEX platform_region_price ON public.classified_asks_live (source_platform, region_code, current_price);
ANALYZE public.classified_asks_live;

SELECT ARRAY(SELECT md5(i::text)::uuid FROM generate_series(1001,1160) i) AS page \gset
CREATE TEMP TABLE seen AS SELECT s AS sort, pg_temp.scope_sql(s, :'page') AS was, NULL::text AS becomes
FROM unnest(ARRAY['discovery','projects','project_leads']) s;
\ir ../migrations/20261225004500_classified_ask_finds_scope_estimate.sql
SELECT pg_temp.ok('the file leaves the reviewed body', pg_temp.finds_md5() = 'b50774f7063fe9b1e4cc58a1348afe8b');
\ir ../migrations/20261225004500_classified_ask_finds_scope_estimate.sql
SELECT pg_temp.ok('and runs again without a change', pg_temp.finds_md5() = 'b50774f7063fe9b1e4cc58a1348afe8b');
UPDATE seen SET becomes = pg_temp.scope_sql(sort, :'page');

SELECT pg_temp.ok('the step changed and returns the same rows for every sort',
  count(*) = 3 AND bool_and(was <> becomes AND pg_temp.scope_rows(was) = pg_temp.scope_rows(becomes))) FROM seen;
SELECT pg_temp.ok('the page keeps 150 of 160 ads; the national sorts keep 5,990',
  bool_and(cardinality(pg_temp.scope_rows(becomes)) = CASE sort WHEN 'discovery' THEN 150 ELSE 5990 END)) FROM seen;
SELECT pg_temp.ok('only the edge prices that are asks are kept',
  bool_and(e.keep = EXISTS (SELECT FROM unnest(pg_temp.scope_rows(s.becomes)) r WHERE r LIKE '(' || md5(e.i::text)::uuid || ',%')))
FROM edge e CROSS JOIN seen s;
-- As anon: row security hides the price statistics from the planner, which is where the estimate went wrong.
GRANT SELECT ON seen TO anon;
SET ROLE anon;
SELECT pg_temp.ok('for anon the price condition was estimated at one row and now is not',
  count(*) = 3 AND bool_and(pg_temp.scope_estimate(p.was) <= 1 AND pg_temp.scope_estimate(p.becomes) > 10))
FROM seen s CROSS JOIN LATERAL (SELECT
  'SELECT 1 FROM public.classified_asks_live f WHERE ' || substring(s.was FROM 'f\.current_price >= 100[^\n]*') AS was,
  'SELECT 1 FROM public.classified_asks_live f WHERE ' || substring(s.becomes FROM 'f\.current_price >= 100[^\n]*') AS becomes) p;
RESET ROLE;

\ir revert_20261225004500_classified_ask_finds_scope_estimate.sql
SELECT pg_temp.ok('the undo restores the earlier body', pg_temp.finds_md5() = 'b23b9ccc0dc4862a34a5f86cfd777549');
\ir ../migrations/20261225004500_classified_ask_finds_scope_estimate.sql
SELECT pg_temp.ok('and the file applies again', pg_temp.finds_md5() = 'b50774f7063fe9b1e4cc58a1348afe8b');
