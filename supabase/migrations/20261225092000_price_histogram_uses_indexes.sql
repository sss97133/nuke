-- price_histogram(jsonb, integer): let the filters use an index.
--
-- Why: every filter was written "the filter is null or the column equals it". The body is planned without the argument
-- values, so no index applied and each call read the whole vehicles table (345,342 pages on 2026-12-25). The iPhone's
-- price curve sends make, make + model, or make + model + year with 24 buckets; signed out, every call failed.
--
-- What: only the filters that were sent are added to the statement, and their values travel as parameters. Equal prices
-- are counted before the logarithm, so it runs once per distinct price.
--
-- Same rows: price rule, range, case-sensitive make and model, year compared as text, bucket edges and order are the old
-- body's. Unchanged: signature, STABLE, SECURITY DEFINER, search_path, grants.
-- Ships after its index, 20261225091000_vehicles_public_price_cohort_index.sql: without it a make-only filter on the
-- largest make took 49 s, worse than the old scan (EXPLAIN ANALYZE, 2026-12-25).
-- Contract: supabase/sql/test_price_histogram_uses_indexes.sql
-- Undo: supabase/rollbacks/20261225092000_price_histogram_uses_indexes_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure)
      NOT IN ('d8bb98d06f96eb27e2ce4a44649119e1', 'e9149b0ca85e446af02507f480049f91') THEN
    RAISE EXCEPTION 'price_histogram(jsonb,integer) is not the body this change was written against';
  END IF;
END $guard$;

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
COMMIT;
