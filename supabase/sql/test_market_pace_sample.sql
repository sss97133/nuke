-- Disposable empty Postgres database only, run with psql -X -v ON_ERROR_STOP=1.
-- Use a fixed transaction clock. Duplicated models across makes, missing venue,
-- overlapping 1w windows, an empty house and an unfinished day.
BEGIN;
CREATE TABLE public.treemap_refreshes(refreshed_at timestamptz, populations jsonb);
CREATE TABLE public.v_family_sales_by_venue(brand text, family_key text, source text, sale_date date, usd numeric);
CREATE MATERIALIZED VIEW public.mv_market_settling_days AS
  SELECT now() fold_built_at, current_date - 1 d, true settling;
CREATE FUNCTION public.market_measured_houses() RETURNS text[] LANGUAGE sql AS $$ SELECT ARRAY['A','B'] $$;
INSERT INTO public.treemap_refreshes VALUES (now(), '{"measured_houses":["A","B"]}');
INSERT INTO public.v_family_sales_by_venue VALUES
  ('X','f','A',current_date-410,500), ('X','f','A',current_date-367,400),
  ('X','f','B',current_date-32,250), ('X','f','A',current_date-31,100),
  ('X','f','A',current_date-2,200), ('X','f','A',current_date-1,300),
  ('X','f','C',current_date-2,100), ('X','f',null,current_date-2,100),
  ('Y','f','A',current_date-2,600), ('X','g','A',current_date-2,800);
\ir ../migrations/20261213025935_market_pace_sample.sql
\ir ../migrations/20261213050022_market_pace_unrounded.sql
\ir ../migrations/20261213050022_market_pace_unrounded.sql
\ir ../migrations/20261213072532_market_pace_house_change.sql
\ir ../migrations/20261213072532_market_pace_house_change.sql
DO $test$
DECLARE
  s jsonb := public.market_pace_series('X','f');
  y jsonb := s#>'{ranges,1y}';
BEGIN
  ASSERT (s->>'last_settled')::date = current_date-2;
  ASSERT (y->>'n30_end')::int = 2 AND (y->>'n30_start')::int = 1;
  ASSERT (y->>'pace_n_end')::numeric = 0.07 AND (y->>'pace_usd_end')::numeric = 10;
  ASSERT (y->>'change_n')::numeric = 1 AND (y->>'change_usd')::numeric = -0.25;
  ASSERT s#>>'{ranges,all,change_n}' IS NULL AND s#>>'{ranges,all,change_usd}' IS NULL;
  ASSERT (y#>>'{sample,all_sources}')::int = 4;
  ASSERT y#>'{sample,by_house}' = '[{"house":"A","recent":2,"base":1},{"house":"B","recent":0,"base":0}]'::jsonb;
  ASSERT (s#>>'{ranges,1w,sample,by_house,1,base}')::int = 1;
  ASSERT (public.market_pace_series('X')#>>'{ranges,1y,sample,all_sources}')::int = 5;
  ASSERT (public.market_pace_series()#>>'{ranges,1y,sample,all_sources}')::int = 6;
  ASSERT public.market_pace_series('absent')->'ranges' = '{}'::jsonb;
  ASSERT public.market_pace_series(null,'f') IS NULL;
END;
$test$;
-- Sufficient observations, including a zero baseline and a first sale before both windows.
INSERT INTO public.v_family_sales_by_venue
  SELECT 'Trucks','t','A',current_date-367,1001 FROM generate_series(1,15) UNION ALL
  SELECT 'Trucks','t','A',current_date-2,1004 FROM generate_series(1,13);
DO $test$
DECLARE
  s jsonb := public.market_pace_series('Trucks','t');
  y jsonb := s#>'{ranges,1y}';
BEGIN
  ASSERT (y->>'enough')::boolean;
  ASSERT (y->>'pace_n_start')::numeric = 0.50 AND (y->>'pace_n_end')::numeric = 0.43;
  ASSERT (y->>'change_n')::numeric = -0.1333;
  ASSERT (y->>'change_usd')::numeric = round((13*1004)::numeric / (15*1001) - 1,4);
  ASSERT (s#>>'{ranges,1m,n30_start}')::int = 0;
  ASSERT s#>>'{ranges,1m,change_n}' IS NULL AND s#>>'{ranges,1m,change_usd}' IS NULL;
END;
$test$;
-- Count gains against the selected baseline. Ties and a flat net have no leader.
INSERT INTO public.v_family_sales_by_venue
 SELECT 'Sales','f',house,current_date - age,500
 FROM (VALUES ('A',367,20),('B',367,30),('A',2,45),('B',2,20)) v(house,age,n)
 CROSS JOIN LATERAL generate_series(1,n);
DO $$ BEGIN
 ASSERT public.market_pace_series('Sales','f')#>'{ranges,1y,sample,movement}' =
   '{"house":"A","change":25,"others":-10}'::jsonb;
 ASSERT public.market_pace_series('Trucks','t')#>'{ranges,1y,sample,movement}' =
   '{"house":"A","change":-2,"others":0}'::jsonb;
 ASSERT public.market_pace_series('X','f')#>>'{ranges,1y,sample,movement}' IS NULL;
 ASSERT public.market_pace_series('Sales','f')#>>'{ranges,all,sample,movement}' IS NULL;
END $$;
INSERT INTO public.v_family_sales_by_venue
 SELECT 'Tie','f',h,current_date - age,500
 FROM (VALUES ('A'),('B')) houses(h) CROSS JOIN (VALUES (367,12),(2,20)) v(age,n)
 CROSS JOIN LATERAL generate_series(1,n);
DO $$ BEGIN
 ASSERT public.market_pace_series('Tie','f')#>>'{ranges,1y,sample,movement}' IS NULL;
END $$;
INSERT INTO public.v_family_sales_by_venue
 SELECT 'Tie','f','A',current_date-367,500 FROM generate_series(1,16);
DO $$ BEGIN
 ASSERT public.market_pace_series('Tie','f')#>>'{ranges,1y,sample,movement}' IS NULL;
END $$;
ROLLBACK;
