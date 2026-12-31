-- Undo of 20261225092000_price_histogram_uses_indexes.sql: the previous body, byte for byte. No data is touched.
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
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$   WITH priced AS (     SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p     FROM vehicles     WHERE is_public AND deleted_at IS NULL       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000       AND (p_filters->>'make'  IS NULL OR make = p_filters->>'make')       AND (p_filters->>'model' IS NULL OR model = p_filters->>'model')       AND (p_filters->>'year'  IS NULL OR year::text = p_filters->>'year')   ), b AS (     SELECT width_bucket(ln(p), ln(500), ln(10000000), p_buckets) AS wb FROM priced   )   SELECT wb,          round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / p_buckets))::bigint,          round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / p_buckets))::bigint,          count(*)   FROM b GROUP BY wb ORDER BY wb; $function$;
COMMIT;
