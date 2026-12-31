-- price_histogram(jsonb, integer): leave rows that are not vehicles out of the price curve.
--
-- Why: rows marked listing_kind = 'non_vehicle_item' (pedal tractors, signs, bicycles) were counted in the iPhone's price
-- curve: 36 of 72 such rows, signed out, 2026-12-30.
--
-- What: the counts are read as before, and the marked rows of the same filters are taken off, read from
-- idx_vehicles_public_price_not_a_vehicle (20261231005845), which holds nothing else. Same signature, settings and grants.
-- Local copy with 157,000 rows of one make, warm, mean of 20 runs: 81.0 -> 86.2 ms; with 4,300 rows 10.0 -> 11.1 ms.
-- Contract: supabase/sql/test_price_histogram_only_vehicles.sql
-- Undo: supabase/rollbacks/20261231005846_price_histogram_only_vehicles_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.price_histogram(jsonb,integer)'::regprocedure)
      NOT IN ('e9149b0ca85e446af02507f480049f91', 'dd9a762a0f7fd288b9042892eb702404') THEN
    RAISE EXCEPTION 'price_histogram(jsonb,integer) is not the body this change was written against';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_price_not_a_vehicle') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicles_public_price_not_a_vehicle is missing or invalid: without it this reads every row of the make';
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
    ), marked AS (
      -- Rows that are not vehicles, taken off the counts above. The index that answers those does not carry listing_kind;
      -- these come from idx_vehicles_public_price_not_a_vehicle, which holds nothing else.
      SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p, count(*) AS c
      FROM public.vehicles
      WHERE is_public AND deleted_at IS NULL AND listing_kind = 'non_vehicle_item'
        AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500
        AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000$q$ || v_where || $q$
      GROUP BY 1
    ), cars AS (
      SELECT p, sum(c) AS c FROM (SELECT p, c FROM priced UNION ALL SELECT p, -c FROM marked) x GROUP BY p HAVING sum(c) > 0
    ), b AS (
      SELECT width_bucket(ln(p), ln(500), ln(10000000), $4) AS wb, c FROM cars
    )
    SELECT wb,
           round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / $4))::bigint,
           round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / $4))::bigint,
           sum(c)::bigint
    FROM b GROUP BY wb ORDER BY wb$q$
  USING v_make, v_model, v_year, p_buckets;
END $function$;
COMMIT;
