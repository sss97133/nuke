-- Disposable PG17 only. Synthetic rows. A pedal tractor leaves the price curve and a real tractor of the same make, model,
-- year and price stays; the curve equals a plain count for every filter; the marked rows come from their own index; settings
-- and grants stay; it refuses to run without the index; the undo restores the old answers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
END $$;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, sale_price integer, sold_price integer,
  canonical_sold_price numeric, canonical_outcome text, listing_kind text, is_public boolean DEFAULT true, deleted_at timestamptz);
INSERT INTO public.vehicles(year, make, model, sale_price, listing_kind) VALUES
  (1960, 'Oliver', '1600', 21000, 'vehicle'), (1960, 'Oliver', '1600', 21000, 'non_vehicle_item'), (1961, 'Oliver', 'Pedal', 900, 'non_vehicle_item');
INSERT INTO public.vehicles(year, make, model, sale_price, listing_kind, is_public, deleted_at)
SELECT 1950 + g % 10, (ARRAY['John Deere','john deere','Farmall'])[1 + g % 3], (ARRAY['620','A'])[1 + g % 2], 400 + (g % 40) * 700,
       CASE WHEN g % 7 = 0 THEN 'non_vehicle_item' WHEN g % 5 = 0 THEN NULL ELSE 'vehicle' END, g % 11 <> 0,
       CASE WHEN g % 13 = 0 THEN now() END FROM generate_series(1, 20000) g;

-- the body live on 2026-12-31
CREATE OR REPLACE FUNCTION public.price_histogram(p_filters jsonb DEFAULT '{}'::jsonb, p_buckets integer DEFAULT 40)
 RETURNS TABLE(bucket integer, lo bigint, hi bigint, n bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_make  text := p_filters->>'make';
  v_model text := p_filters->>'model';
  v_year  text := p_filters->>'year';
  -- Only fixed text is ever added to the statement; the values travel as parameters.
  v_where text := '';
BEGIN
  IF v_make  IS NOT NULL THEN v_where := v_where || ' AND make = $1'; END IF;
  IF v_model IS NOT NULL THEN v_where := v_where || ' AND model = $2'; END IF;
  IF v_year  IS NOT NULL THEN
    v_where := v_where || ' AND year::text = $3';
    -- A plainly written year can also use an index on the integer column; any other text matches no row above.
    IF v_year ~ '^[1-9][0-9]{0,8}$' THEN v_where := v_where || ' AND year = $3::integer'; END IF;
  END IF;
  RETURN QUERY EXECUTE $q$
    WITH priced AS (
      SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p, count(*) AS c
      FROM public.vehicles
      WHERE is_public AND deleted_at IS NULL
        AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500
        AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000$q$ || v_where || $q$
      GROUP BY 1
    ), b AS (
      SELECT width_bucket(ln(p), ln(500), ln(10000000), $4) AS wb, c FROM priced
    )
    SELECT wb,
           round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / $4))::bigint,
           round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / $4))::bigint,
           sum(c)::bigint
    FROM b GROUP BY wb ORDER BY wb$q$
  USING v_make, v_model, v_year, p_buckets;
END $function$;
GRANT EXECUTE ON FUNCTION public.price_histogram(jsonb, integer) TO anon;
CREATE FUNCTION public.t_plain(f jsonb, k integer, vehicles_only boolean) RETURNS TABLE(bucket integer, n bigint) LANGUAGE sql AS $$
  SELECT width_bucket(ln(sale_price::numeric), ln(500), ln(10000000), k), count(*) FROM public.vehicles
  WHERE is_public AND deleted_at IS NULL AND (NOT vehicles_only OR listing_kind IS DISTINCT FROM 'non_vehicle_item') AND sale_price > 500
    AND (f->>'make' IS NULL OR make = f->>'make') AND (f->>'model' IS NULL OR model = f->>'model')
    AND (f->>'year' IS NULL OR year::text = f->>'year') GROUP BY 1 $$;
CREATE FUNCTION public.t_same(vehicles_only boolean) RETURNS boolean LANGUAGE sql AS $$
  WITH q AS (SELECT j, k FROM unnest(ARRAY['{}','{"make":"John Deere"}','{"make":"john deere"}','{"make":"Farmall","model":"A"}','{"make":"John Deere","model":"620","year":"1958"}','{"model":"620"}','{"year":"1952"}','{"make":"None"}']::jsonb[]) j, unnest(ARRAY[1,24,40]) k)
  SELECT count(*) > 100 AND count(*) FILTER (WHERE a.n IS DISTINCT FROM b.n) = 0
  FROM (SELECT j, k, h.bucket, h.n FROM q, LATERAL public.price_histogram(j, k) h) a
  FULL JOIN (SELECT j, k, h.bucket, h.n FROM q, LATERAL public.t_plain(j, k, vehicles_only) h) b USING (j, k, bucket) $$;
CREATE TABLE public.t_props AS SELECT oid, proacl, prosecdef, provolatile, proconfig, pg_get_function_result(oid) res, pg_get_function_arguments(oid) args
  FROM pg_proc WHERE oid = 'public.price_histogram(jsonb,integer)'::regprocedure;
SELECT public.t_assert((SELECT sum(n) = 3 FROM public.price_histogram('{"make":"Oliver"}')) AND public.t_same(false), 'before: the pedal tractors are counted');

\ir ../migrations/20261231005845_vehicles_marked_price_index.sql
\ir ../migrations/20261231005846_price_histogram_only_vehicles.sql
\ir ../migrations/20261231005846_price_histogram_only_vehicles.sql
VACUUM ANALYZE public.vehicles;
SELECT public.t_assert((SELECT sum(n) = 1 AND count(*) = 1 FROM public.price_histogram('{"make":"Oliver"}')), 'the real tractor stays, both pedal tractors are out, no empty bucket is left');
SELECT public.t_assert(public.t_same(true), 'the curve equals a plain count of vehicles for every filter');
DO $$
DECLARE i0 bigint := pg_stat_get_xact_numscans('public.idx_vehicles_public_price_not_a_vehicle'::regclass);
BEGIN
  PERFORM * FROM public.price_histogram('{"make":"John Deere"}', 24);
  PERFORM public.t_assert(pg_stat_get_xact_numscans('public.idx_vehicles_public_price_not_a_vehicle'::regclass) = i0 + 1, 'the marked rows are read from their own index');
END $$;
SELECT public.t_assert((p.proacl, p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    IS NOT DISTINCT FROM (t.proacl, t.prosecdef, t.provolatile, t.proconfig, t.res, t.args), 'signature, grants and settings unchanged')
  FROM public.t_props t JOIN pg_proc p USING (oid);

\ir ../rollbacks/20261231005846_price_histogram_only_vehicles_down.sql
SELECT public.t_assert(public.t_same(false), 'the undo restores the old answers');
\ir ../rollbacks/20261231005845_vehicles_marked_price_index_down.sql
\set ON_ERROR_STOP off
\ir ../migrations/20261231005846_price_histogram_only_vehicles.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(public.t_same(false), 'without the index it refuses and changes nothing');
