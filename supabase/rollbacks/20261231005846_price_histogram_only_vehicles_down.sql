-- Undo 20261231005846: the price curve as it was on 2026-12-31.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure)
      NOT IN ('e9149b0ca85e446af02507f480049f91', 'dd9a762a0f7fd288b9042892eb702404') THEN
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
