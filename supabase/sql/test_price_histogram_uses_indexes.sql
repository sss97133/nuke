-- Disposable PG17 only. Synthetic rows. Proves price_histogram returns the same rows as the body it replaces for every
-- filter combination, uses an index, keeps its settings, and that both undo files work.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
END $$;
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
END $$;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE TABLE public.vehicles(id bigserial PRIMARY KEY, make text, model text, year integer, sale_price integer,
  sold_price integer, canonical_sold_price numeric, canonical_outcome text, is_public boolean, deleted_at timestamptz, pad text);
SELECT setseed(0.42);
INSERT INTO public.vehicles(make, model, year, sale_price, sold_price, canonical_sold_price, canonical_outcome, is_public, deleted_at, pad)
SELECT (ARRAY['Alpha','alpha','Beta','Gamma','', NULL])[1 + floor(random()*6)::int],
       (ARRAY['One','one','Two','O''Neil "x" $1','', NULL])[1 + floor(random()*6)::int],
       (ARRAY[1965,1966,1987,2005,0,-5,NULL])[1 + floor(random()*7)::int],
       CASE WHEN random() < .4 THEN (ARRAY[0,500,501,9999999,10000000,25000])[1 + floor(random()*6)::int]
            WHEN random() < .6 THEN floor(exp(random()*17))::int END,
       CASE WHEN random() < .2 THEN floor(exp(random()*17))::int END,
       CASE WHEN random() < .6 THEN round(exp(random()*17)::numeric, 2) END,
       (ARRAY['sold','for_sale','reserve_not_met','ended',NULL])[1 + floor(random()*5)::int],
       random() < .9, CASE WHEN random() < .2 THEN now() END, repeat('x', 400)
FROM generate_series(1, 4000);
CREATE OR REPLACE FUNCTION public.price_histogram(p_filters jsonb DEFAULT '{}'::jsonb, p_buckets integer DEFAULT 40)
 RETURNS TABLE(bucket integer, lo bigint, hi bigint, n bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$   WITH priced AS (     SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p     FROM vehicles     WHERE is_public AND deleted_at IS NULL       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000       AND (p_filters->>'make'  IS NULL OR make = p_filters->>'make')       AND (p_filters->>'model' IS NULL OR model = p_filters->>'model')       AND (p_filters->>'year'  IS NULL OR year::text = p_filters->>'year')   ), b AS (     SELECT width_bucket(ln(p), ln(500), ln(10000000), p_buckets) AS wb FROM priced   )   SELECT wb,          round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / p_buckets))::bigint,          round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / p_buckets))::bigint,          count(*)   FROM b GROUP BY wb ORDER BY wb; $function$;
REVOKE ALL ON FUNCTION public.price_histogram(jsonb, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.price_histogram(jsonb, integer) TO anon, authenticated;
-- the body being replaced, kept here to compare against
CREATE OR REPLACE FUNCTION public.t_histogram_before(p_filters jsonb DEFAULT '{}'::jsonb, p_buckets integer DEFAULT 40)
 RETURNS TABLE(bucket integer, lo bigint, hi bigint, n bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$   WITH priced AS (     SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p     FROM vehicles     WHERE is_public AND deleted_at IS NULL       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000       AND (p_filters->>'make'  IS NULL OR make = p_filters->>'make')       AND (p_filters->>'model' IS NULL OR model = p_filters->>'model')       AND (p_filters->>'year'  IS NULL OR year::text = p_filters->>'year')   ), b AS (     SELECT width_bucket(ln(p), ln(500), ln(10000000), p_buckets) AS wb FROM priced   )   SELECT wb,          round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / p_buckets))::bigint,          round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / p_buckets))::bigint,          count(*)   FROM b GROUP BY wb ORDER BY wb; $function$;
CREATE TABLE public.t_before AS SELECT p.prosrc, p.proacl, p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid) AS res, pg_get_function_arguments(p.oid) AS args
  FROM pg_proc p WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure;

\ir ../migrations/20261225092000_price_histogram_uses_indexes.sql
\ir ../migrations/20261225092000_price_histogram_uses_indexes.sql

CREATE FUNCTION public.t_differences() RETURNS TABLE(cases bigint, with_rows bigint, different bigint) LANGUAGE sql AS $$
  WITH f(j) AS (
    SELECT jsonb_strip_nulls(jsonb_build_object('make', mk, 'model', md, 'year', y))
    FROM unnest(ARRAY[NULL,'Alpha','alpha','Beta','','Nope','Make7',''' OR true --']) mk,
         unnest(ARRAY[NULL,'One','one','O''Neil "x" $1','','Model0']) md,
         unnest(ARRAY[NULL,'1987','2005','0','-5','01987',' 1987','1987.0','','abc','99999999999','+1987']) y
    UNION ALL SELECT unnest(ARRAY[NULL, 'null', '[]', '"Alpha"', '{"make":null}', '{"make":"Alpha","model":null}',
      '{"year":1987}', '{"year":1987.0}', '{"make":["Alpha"]}', '{"make":"Alpha","color":"red"}']::jsonb[])
  ), r AS (
    SELECT (SELECT jsonb_agg(to_jsonb(a)) FROM public.t_histogram_before(j, k) a) AS o,
           (SELECT jsonb_agg(to_jsonb(b)) FROM public.price_histogram(j, k) b) AS w
    FROM f, unnest(ARRAY[24, 40, 1, NULL]) k)
  SELECT count(*), count(o), count(*) FILTER (WHERE o IS DISTINCT FROM w) FROM r $$;
SELECT public.t_assert((SELECT cases = 2344 AND with_rows > 500 AND different = 0 FROM public.t_differences()),
  'same rows as the old body for 2,344 filter and bucket combinations');
SELECT public.t_assert((SELECT jsonb_agg(to_jsonb(a)) FROM public.price_histogram() a) = (SELECT jsonb_agg(to_jsonb(b)) FROM public.t_histogram_before() b),
  'same rows with no arguments');
DO $$ DECLARE a text; b text; BEGIN
  BEGIN PERFORM public.t_histogram_before('{}', 0); EXCEPTION WHEN OTHERS THEN a := SQLSTATE; END;
  BEGIN PERFORM public.price_histogram('{}', 0); EXCEPTION WHEN OTHERS THEN b := SQLSTATE; END;
  PERFORM public.t_assert(a IS NOT NULL AND a = b, 'zero buckets still raises the same error');
END $$;
SELECT public.t_assert((SELECT (p.proacl, p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    IS NOT DISTINCT FROM (b.proacl, b.prosecdef, b.provolatile, b.proconfig, b.res, b.args)
  FROM pg_proc p, public.t_before b WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure),
  'signature, grants, definer, volatility and search_path unchanged');
GRANT EXECUTE ON FUNCTION public.t_assert(boolean, text) TO anon;
SET ROLE anon;
SELECT public.t_assert((SELECT sum(n) > 0 FROM public.price_histogram('{"make":"Alpha"}', 24)), 'a signed-out caller can read it');
RESET ROLE;

\ir ../migrations/20261225091000_vehicles_public_price_cohort_index.sql
\ir ../migrations/20261225091000_vehicles_public_price_cohort_index.sql
SELECT public.t_assert((SELECT different = 0 FROM public.t_differences()), 'same rows with the index in place');

-- many cohorts, for the plan checks
INSERT INTO public.vehicles(make, model, year, sale_price, is_public, pad)
SELECT 'Make' || g % 300, 'Model' || g % 7, 1950 + g % 70, 1000 + g % 5000, true, repeat('x', 400) FROM generate_series(1, 60000) g;
VACUUM ANALYZE public.vehicles;

-- the function itself, not a copy of its query, must answer from the index alone
CREATE FUNCTION public.t_scans(f jsonb, OUT idx bigint, OUT heap bigint, OUT seq bigint) LANGUAGE plpgsql AS $$
DECLARE i0 bigint; h0 bigint; s0 bigint;
BEGIN
  PERFORM pg_stat_force_next_flush();
  SELECT pg_stat_get_xact_numscans('public.idx_vehicles_public_price_cohort'::regclass), pg_stat_get_xact_tuples_fetched('public.idx_vehicles_public_price_cohort'::regclass), pg_stat_get_xact_numscans('public.vehicles'::regclass) INTO i0, h0, s0;
  PERFORM * FROM public.price_histogram(f, 24);
  SELECT pg_stat_get_xact_numscans('public.idx_vehicles_public_price_cohort'::regclass) - i0, pg_stat_get_xact_tuples_fetched('public.vehicles'::regclass) , pg_stat_get_xact_numscans('public.vehicles'::regclass) - s0 INTO idx, heap, seq;
END $$;
SELECT public.t_assert((SELECT s.idx = 1 AND s.seq = 0 AND s.heap = 0 FROM public.t_scans(f::jsonb) s), 'index only, no table scan: ' || f)
FROM unnest(ARRAY['{"make":"Make7"}', '{"make":"Make7","model":"Model0"}', '{"make":"Make7","model":"Model0","year":"1957"}']) f;

\ir ../rollbacks/20261225091000_vehicles_public_price_cohort_index_down.sql
SELECT public.t_assert(to_regclass('public.idx_vehicles_public_price_cohort') IS NULL, 'undo removes the index');
\ir ../rollbacks/20261225092000_price_histogram_uses_indexes_down.sql
SELECT public.t_assert((SELECT p.prosrc = b.prosrc AND p.proacl IS NOT DISTINCT FROM b.proacl AND md5(p.prosrc) = 'd8bb98d06f96eb27e2ce4a44649119e1'
  FROM pg_proc p, public.t_before b WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure), 'undo restores the old body byte for byte');
