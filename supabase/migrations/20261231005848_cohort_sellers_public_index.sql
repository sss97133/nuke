-- cohort_sellers: find the cars in the index that already holds them.
--
-- Why: the app asks for one make, model and year. The live body tests "is_public IS NOT FALSE", which the partial index
-- idx_vehicles_public_cohort_probe (public, not deleted; make, year, with id, model and listing kind inside) cannot
-- serve, so a call reads every car of that make and year from the table. Production, 2026-12-31, Chevrolet Corvette
-- 1967: 9.6 s, then over 25 s. The index finds the 2,532 cars in 0.26 s, 395 pages from disk.
-- Ten makes and models with a year, same sellers, counts and medians: 18 to 148 ms once read; the first read took 24 ms
-- to 1.9 s on eight, 7.7 s on the 1966 Mustang and 9.9 s on the 1969 Camaro. The app's calls stop at 15 s.
--
-- What: the cars come from that index alone, then their seller rows, and the car's own row is read only where the seller
-- row has no price. Same signature, columns, order, settings and grants. No new index and no stored table.
-- A car whose is_public is null is no longer counted; the rest of the site leaves those out as well.
-- Without a year the call still reads every car of the model, and stays slow for the largest ones; the app sends a year.
-- A call over 5 seconds leaves one line in the database log (make, model, year, time): a week of them decides whether the
-- list is ever worth a stored table. A call the 15 s limit stops is logged by the server itself.
-- Contract: supabase/sql/test_cohort_sellers_public_index.sql
-- Undo: supabase/rollbacks/20261231005848_cohort_sellers_public_index_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.cohort_sellers(text,text,integer,integer)'::regprocedure)
      NOT IN ('c93eb8a3ac31261e34df6b0574a3466c', '3a693188bea405466e00afe63ae0f646') THEN
    RAISE EXCEPTION 'cohort_sellers is not the body this change was written against';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_limit integer DEFAULT 20)
 RETURNS TABLE(organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_from timestamptz := clock_timestamp();
BEGIN
  RETURN QUERY EXECUTE $q$
    WITH cars AS MATERIALIZED (
      SELECT v.id FROM public.vehicles v
      WHERE v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND lower(v.make) = lower($1) AND ($3::int IS NULL OR v.year = $3)
        AND (lower(v.model) = lower($2) OR lower(v.model) LIKE lower($2) || ' %')
    ), roles AS MATERIALIZED (
      SELECT ov.vehicle_id, ov.organization_id, ov.relationship_type, ov.sale_price
      FROM cars JOIN public.organization_vehicles ov ON ov.vehicle_id = cars.id
      WHERE ov.hidden_from_public IS NOT TRUE
        AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
    )
    SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, r.relationship_type,
           count(DISTINCT r.vehicle_id),
           count(DISTINCT r.vehicle_id) FILTER (WHERE coalesce(r.sale_price, c.sale_price) > 0),
           percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(r.sale_price, c.sale_price))
             FILTER (WHERE coalesce(r.sale_price, c.sale_price) > 0)::numeric
    FROM roles r
    JOIN public.organizations o ON o.id = r.organization_id AND o.is_public
    LEFT JOIN public.vehicles c ON c.id = r.vehicle_id AND r.sale_price IS NULL
    GROUP BY 1, 2, 3, 4
    ORDER BY 5 DESC
    LIMIT greatest(1, least($4, 50))
  $q$ USING p_make, p_model, p_year, p_limit;
  IF clock_timestamp() - v_from > interval '5 seconds' THEN
    RAISE LOG 'cohort_sellers slow: % ms, year %, make %, model %',
      round(extract(epoch FROM clock_timestamp() - v_from) * 1000), p_year, left(p_make, 60), left(p_model, 60);
  END IF;
END;
$function$;
COMMIT;
