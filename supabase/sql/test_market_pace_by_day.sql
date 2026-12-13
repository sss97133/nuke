-- Compare full JSON across scopes, including first-sale edges outside today's
-- rollup. Run from repository root in an empty disposable PG17 database.
\set ON_ERROR_STOP on
BEGIN;
CREATE TABLE public.treemap_refreshes(refreshed_at timestamptz, populations jsonb);
CREATE TABLE public.v_family_sales_by_venue(brand text, family_key text, source text, sale_date date, usd numeric);
CREATE MATERIALIZED VIEW public.mv_market_settling_days AS
  SELECT now() fold_built_at, current_date - 1 d, true settling;
CREATE FUNCTION public.market_measured_houses() RETURNS text[] LANGUAGE sql AS $$ SELECT ARRAY['A','B'] $$;
INSERT INTO public.treemap_refreshes VALUES (now(), '{"measured_houses":["A","B"]}');
INSERT INTO public.v_family_sales_by_venue
  SELECT CASE WHEN i%11=0 THEN 'Other' ELSE 'Trucks' END, CASE WHEN i%7=0 THEN 'small' ELSE 'big' END,
         (ARRAY['A','B','B','A','C',NULL])[i%6+1], current_date - (i*313%2101) + 10, i*3.25
  FROM generate_series(1,4300) i;
INSERT INTO public.v_family_sales_by_venue VALUES
  ('Unknown date','small','A',NULL,100), ('Unmeasured','big','C',current_date-2,100),
  ('Unmeasured','small',NULL,current_date-2,500), ('Upcoming','f','A',current_date+4,700),
  ('Earlier outside','f','C',current_date-10,800), ('Earlier outside','f','B',current_date-2,800),
  ('Closed','f','B',current_date-1,100), ('Today','f','B',current_date,100);
\ir ../migrations/20261213025935_market_pace_sample.sql
\ir ../migrations/20261213050022_market_pace_unrounded.sql
\ir ../migrations/20261213072532_market_pace_house_change.sql
ALTER FUNCTION public.market_pace_series(text,text) RENAME TO before_pace;
SELECT replace(pg_get_functiondef('public.before_pace(text,text)'::regprocedure),
               'public.before_pace(', 'public.market_pace_series(') \gexec
REVOKE ALL ON FUNCTION public.market_pace_series(text,text) FROM PUBLIC;
\ir ../migrations/20261213083400_market_pace_by_day.sql
\ir ../migrations/20261213083400_market_pace_by_day.sql
DO $test$
DECLARE r record; a jsonb; b jsonb;
BEGIN
  ASSERT (SELECT proacl IS NOT NULL AND prosecdef AND md5(prosrc)='3144ff701b5f741bd60439ce5ad0381a'
          FROM pg_proc WHERE oid='public.market_pace_series(text,text)'::regprocedure);
  FOR r IN
    SELECT DISTINCT brand AS m, family_key AS f FROM public.v_family_sales_by_venue
    UNION SELECT DISTINCT brand, NULL FROM public.v_family_sales_by_venue
    UNION VALUES (NULL,NULL),(NULL,'small'),('Missing','f'),('Trucks','missing')
  LOOP
    a := public.before_pace(r.m,r.f);
    b := public.market_pace_series(r.m,r.f);
    ASSERT a IS NOT DISTINCT FROM b, format('Series differs for %s / %s',r.m,r.f);
  END LOOP;
END $test$;
ROLLBACK;
