-- From the repository root in an empty disposable PG17 database:
-- psql -X -f supabase/sql/test_market_pace_by_venue.sql
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL plpgsql.check_asserts = on;
CREATE TABLE public.treemap_refreshes(refreshed_at timestamptz, populations jsonb);
CREATE TABLE public.v_family_sales_by_venue(brand text, family_key text, source text, sale_date date, usd bigint);
CREATE MATERIALIZED VIEW public.mv_market_settling_days AS
  SELECT now() fold_built_at, current_date - 1 d, true settling;
CREATE FUNCTION public.market_measured_houses() RETURNS text[] LANGUAGE sql AS $$ SELECT ARRAY['A','B'] $$;
INSERT INTO public.treemap_refreshes VALUES (now(), '{"measured_houses":["B","A","D","C"]}');
INSERT INTO public.v_family_sales_by_venue
  SELECT CASE WHEN i%11=0 THEN 'Other' ELSE 'Trucks' END, CASE WHEN i%7=0 THEN 'small' ELSE 'big' END,
         (ARRAY['A','B','B','A','C',NULL])[i%6+1], current_date - (i*313%2101) + 10, i*125
  FROM generate_series(1,4300) i;
INSERT INTO public.v_family_sales_by_venue VALUES
  ('Unknown date','small','A',NULL,100), ('Unmeasured','big','Private',current_date-2,100),
  ('Unmeasured','small',NULL,current_date-2,500), ('Upcoming','f','A',current_date+4,700),
  ('Edge','f','A',current_date-2000,110), ('Edge','f','A',current_date-32,101),
  ('Edge','f','A',current_date-31,201), ('Edge','f','B',current_date-8,311),
  ('Edge','f','A',current_date-2,405), ('Edge','f','B',current_date-1,520),
  ('Edge','f','A',current_date,610), ('Edge','f','Private',current_date-2,1000);
INSERT INTO public.v_family_sales_by_venue
  SELECT 'Exact', 'prices', h, current_date - 2 - age, i
  FROM (VALUES ('A',0,10),('B',0,9),('Private',0,20),('A',394,10),('A',395,20)) AS f(h,age,n)
  CROSS JOIN LATERAL generate_series(1,n) i;
INSERT INTO public.v_family_sales_by_venue
  SELECT 'Exact','prices','A',current_date-1,999 FROM generate_series(1,12);
INSERT INTO public.v_family_sales_by_venue
  SELECT 'Short history', 'first', 'A', current_date - 2 - age, i
  FROM (VALUES (0), (200)) AS offsets(age) CROSS JOIN generate_series(1,10) i;
\ir ../migrations/20261213025935_market_pace_sample.sql
\ir ../migrations/20261213050022_market_pace_unrounded.sql
\ir ../migrations/20261213072532_market_pace_house_change.sql
\ir ../migrations/20261213083400_market_pace_by_day.sql
-- Import the original snapshot table, function patch and refresh without
-- running any job registration, first-fill, grant changes or transaction control.
\set setup `sed -n '/^CREATE TABLE IF NOT EXISTS public.market_pace_series_snapshot (/,/^);/p; /^DO .*patch.*$/,/^.*patch.*;$/p; /^CREATE OR REPLACE FUNCTION public.market_pace_series_snapshot_refresh/,/^[$]fn[$];/p' supabase/migrations/20261213103700_market_pace_series_snapshot.sql`
:setup
SELECT replace(pg_get_functiondef('public.market_pace_series(text,text)'::regprocedure),
               'public.market_pace_series(', 'public.before_pace(') \gexec
REVOKE ALL ON FUNCTION public.market_pace_series(text,text) FROM PUBLIC;
CREATE TEMP TABLE attrs AS SELECT oid,proacl,prosecdef,provolatile,proconfig FROM pg_proc
  WHERE oid='public.market_pace_series(text,text)'::regprocedure;

\ir ../migrations/20261213171500_market_pace_by_venue.sql
\ir ../migrations/20261213171500_market_pace_by_venue.sql
DO $test$
DECLARE r record; a jsonb; b jsonb; line jsonb; k text; legacy jsonb;
BEGIN
  ASSERT EXISTS (SELECT FROM attrs a JOIN pg_proc p USING (oid)
      WHERE (a.proacl,a.prosecdef,a.provolatile,a.proconfig) IS NOT DISTINCT FROM
            (p.proacl,p.prosecdef,p.provolatile,p.proconfig));
  FOR r IN
    SELECT DISTINCT brand AS m, family_key AS f FROM public.v_family_sales_by_venue
    UNION SELECT DISTINCT brand, NULL FROM public.v_family_sales_by_venue
    UNION VALUES (NULL,NULL),(NULL,'small'),('Missing','f'),('Trucks','missing')
  LOOP
    a := public.before_pace(r.m,r.f);
    b := public.market_pace_series(r.m,r.f);
    SELECT jsonb_set(b - 'by_venue' - 'price_windows', '{ranges}',
             coalesce(jsonb_object_agg(key, value - 'usd30_start' - 'usd30_end'), '{}'::jsonb))
      INTO legacy FROM jsonb_each(b->'ranges');
    ASSERT a IS NOT DISTINCT FROM legacy, format('Legacy series changed for %s / %s',r.m,r.f);
    CONTINUE WHEN a IS NULL;
    ASSERT a->'houses' = jsonb_path_query_array(b, '$.by_venue[*].house');
    FOR line IN SELECT value FROM jsonb_array_elements(b->'by_venue') LOOP
      ASSERT (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(line->'ranges') key)
        IS NOT DISTINCT FROM (SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(b->'ranges') key);
    END LOOP;
    ASSERT NOT EXISTS (
      SELECT FROM jsonb_each(b->'ranges') t(k1,v), jsonb_array_elements(b->'by_venue') h,
        LATERAL (SELECT h->'ranges'->k1 AS e) l
      GROUP BY k1, v
      HAVING sum((e->>'n30_start')::numeric) IS DISTINCT FROM (v->>'n30_start')::numeric
          OR sum((e->>'n30_end')::numeric) IS DISTINCT FROM (v->>'n30_end')::numeric
          OR sum((e->>'usd30_start')::numeric) IS DISTINCT FROM (v->>'usd30_start')::numeric
          OR sum((e->>'usd30_end')::numeric) IS DISTINCT FROM (v->>'usd30_end')::numeric
    ), 'Venue endpoints differ from aggregate counts or dollars';
    FOREACH k IN ARRAY ARRAY['days','weeks'] LOOP
      -- Every venue has exactly the aggregate dates, including weekly endpoints,
      -- even with no venue activity and when the whole scope has no points.
      FOR line IN SELECT value FROM jsonb_array_elements(b->'by_venue') LOOP
        ASSERT jsonb_typeof(line->k) = 'array';
        ASSERT jsonb_path_query_array(line->k, '$[*][0]') = jsonb_path_query_array(a->k, '$[*][0]');
      END LOOP;
      ASSERT NOT EXISTS (
        SELECT FROM jsonb_array_elements(b->'by_venue') h,
                    jsonb_array_elements(h->k) WITH ORDINALITY t(pt,i)
        GROUP BY i
        HAVING sum((pt->>1)::bigint) <> (a->k->(i::int-1)->>1)::bigint
            OR sum((pt->>2)::bigint) <> (a->k->(i::int-1)->>2)::bigint
      ), 'Venue volumes do not sum to the aggregate';
    END LOOP;
  END LOOP;
  -- At the current endpoint A has 10, B has only 9. The 12 still
  -- settling sales and 20 recent unmeasured sales must not affect prices.
  b := public.market_pace_series('Exact','prices');
  ASSERT b->'price_windows' @> jsonb_build_array(
    jsonb_build_object('through',current_date-2,'house','A','n',10,'usd',55,'median',5.5,'without_two',36),
    jsonb_build_object('through',current_date-2,'house',NULL,'n',19,'usd',100,'median',5,'without_two',81),
    jsonb_build_object('through',current_date-367,'house','A','n',10,'usd',55,'median',5.5,'without_two',36)
  );
  -- The 5Y window is clipped to the first sale, outside the 1Y comparison.
  ASSERT b->'price_windows' @> jsonb_build_array(
    jsonb_build_object('through',current_date-397,'house','A','n',20,'usd',210,'median',10.5,'without_two',171)
  );
  ASSERT jsonb_array_length(b->'price_windows') = 6;
  ASSERT b->'price_windows' = public.market_pace_series('Exact',NULL)->'price_windows';
  ASSERT public.market_pace_series('Missing')->'price_windows' = '[]'::jsonb;
  -- Both the year and five-year range start on this family's first sale.
  -- Count each actual window once and supply the matching per-venue median.
  b := public.market_pace_series('Short history','first');
  ASSERT b#>>'{ranges,1y,start}' = (current_date-202)::text;
  ASSERT b#>>'{ranges,1y,enough}' = 'true';
  ASSERT jsonb_array_length(b->'price_windows') = 4;
  ASSERT b->'price_windows' @> jsonb_build_array(
    jsonb_build_object('through',current_date-202,'house','A','n',10,'usd',55,'median',5.5,'without_two',36),
    jsonb_build_object('through',current_date-202,'house',NULL,'n',10,'usd',55,'median',5.5,'without_two',36)
  );
  b := public.market_pace_series('Edge','f');
  ASSERT b->'price_windows' = '[]'::jsonb;
  ASSERT b#>>'{ranges,1y,sample,all_sources}' = '4';
  ASSERT b#>>'{ranges,1y,usd30_end}' = '917';
  ASSERT b#>'{by_venue,1,ranges,1m}' = '{"n30_start":1,"n30_end":2,"usd30_start":101,
    "usd30_end":606,"change_n":1,"change_usd":5,"enough":false}'::jsonb;
  ASSERT b#>'{by_venue,0,ranges,1m,change_n}' = 'null'::jsonb;
  ASSERT b#>'{by_venue,1,ranges,all,change_usd}' = 'null'::jsonb;
  ASSERT public.market_pace_series()#>'{by_venue,0,ranges,1y,enough}' = 'true'::jsonb;
  ASSERT b->>'last_settled' = (current_date-2)::text;
  -- Independent day, week and trailing-window sums on a small exact family,
  -- including an unmeasured sale, multiple zero houses and two settling days.
  FOREACH k IN ARRAY ARRAY['days','weeks'] LOOP
    ASSERT NOT EXISTS (
      SELECT FROM jsonb_array_elements(b->'by_venue') h,
        jsonb_array_elements(h->k) pt,
        LATERAL (SELECT (pt->>0)::date AS d) dt,
        LATERAL (
          SELECT count(*) FILTER (WHERE sale_date >= d - CASE WHEN k='weeks' THEN 6 ELSE 0 END) AS n,
            coalesce(sum(usd) FILTER (WHERE sale_date >= d - CASE WHEN k='weeks' THEN 6 ELSE 0 END),0) AS u,
            CASE WHEN d <= current_date-2 THEN round(count(*)/30.0,2) END AS pn,
            CASE WHEN d <= current_date-2 THEN round(coalesce(sum(usd),0)/30.0) END AS pu
          FROM public.v_family_sales_by_venue
          WHERE brand='Edge' AND family_key='f' AND source=h->>'house' AND sale_date BETWEEN d-29 AND d
        ) expected
      WHERE pt IS DISTINCT FROM jsonb_build_array(d,n,u,pn,pu)
    ), 'Per-venue calendar windows differ';
  END LOOP;
  INSERT INTO public.market_pace_series_snapshot(scope_key,payload) VALUES (chr(31),public.before_pace());
  ASSERT public.market_pace_series() = public.before_pace(), 'Existing stored answers must be served unchanged';
  ASSERT public.market_pace_series_snapshot_refresh(100000,5)->>'assembled' = '1';
  PERFORM set_config('app.pace_recompute','',true);
  ASSERT public.market_pace_series() ? 'by_venue';
  ASSERT (SELECT payload FROM public.market_pace_series_snapshot WHERE scope_key=chr(31)) = public.market_pace_series();
END $test$;
\ir ../rollbacks/20261213171500_market_pace_by_venue_down.sql
\ir ../rollbacks/20261213171500_market_pace_by_venue_down.sql
DO $test$
BEGIN
  ASSERT (SELECT md5(prosrc)='901d9c44b0f4d020aefe58cb948ef4de'
          FROM pg_proc WHERE oid='public.market_pace_series(text,text)'::regprocedure);
END $test$;
ROLLBACK;
