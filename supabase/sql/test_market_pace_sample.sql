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
DO $test$
DECLARE
  s jsonb := public.market_pace_series('X','f');
  y jsonb := s#>'{ranges,1y}';
BEGIN
  ASSERT (s->>'last_settled')::date = current_date-2;
  ASSERT (y->>'n30_end')::int = 2 AND (y->>'n30_start')::int = 1;
  ASSERT (y->>'pace_n_end')::numeric = 0.07 AND (y->>'pace_usd_end')::numeric = 10;
  ASSERT (y#>>'{sample,all_sources}')::int = 4;
  ASSERT y#>'{sample,by_house}' = '[{"house":"A","recent":2,"base":1},{"house":"B","recent":0,"base":0}]'::jsonb;
  ASSERT (s#>>'{ranges,1w,sample,by_house,1,base}')::int = 1;
  ASSERT (public.market_pace_series('X')#>>'{ranges,1y,sample,all_sources}')::int = 5;
  ASSERT (public.market_pace_series()#>>'{ranges,1y,sample,all_sources}')::int = 6;
  ASSERT public.market_pace_series('absent')->'ranges' = '{}'::jsonb;
  ASSERT public.market_pace_series(null,'f') IS NULL;
END;
$test$;
ROLLBACK;
