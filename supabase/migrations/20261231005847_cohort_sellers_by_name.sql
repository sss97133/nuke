-- cohort_sellers: find a model's cars by name instead of reading every car of the make.
--
-- Why: "the model, or the model and more words" was tested as lower(model) = x OR lower(model) LIKE x || ' %'. No index
-- serves that, so a call read every row of the make: about 325,000 for Chevrolet, to find the Corvettes. Production,
-- 2026-12-31: over 50 s cold, 10 s next, 2 s warm.
--
-- What: the names that start with the model come from mv_vehicle_name_dictionary, as in search_vehicles_fuzzy, and their
-- cars from idx_vehicles_lower_make_model_id. Planned cost for Chevrolet Corvette 260,397 -> 4,898. The asked name is
-- always looked up itself; a longer name first seen today joins after the dictionary's nightly refresh (03:50 UTC).
-- Same signature, columns, conditions, order, settings and grants.
-- Contract: supabase/sql/test_cohort_sellers_by_name.sql
-- Undo: supabase/rollbacks/20261231005847_cohort_sellers_by_name_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.cohort_sellers(text,text,integer,integer)'::regprocedure)
      NOT IN ('c93eb8a3ac31261e34df6b0574a3466c', 'd18247bf44d924d2329ad59f86174933') THEN
    RAISE EXCEPTION 'cohort_sellers is not the body this change was written against';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_limit integer DEFAULT 20)
 RETURNS TABLE(organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY EXECUTE $q$
    SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, ov.relationship_type,
           count(DISTINCT v.id),
           count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
           percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
             FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0)::numeric
    FROM (SELECT d.model_l FROM public.mv_vehicle_name_dictionary d
          WHERE d.make_l = lower($1) AND d.model_l LIKE lower($2) || ' %'
          UNION SELECT lower($2)) names
    JOIN public.vehicles v ON lower(v.make) = lower($1) AND lower(v.model) = names.model_l
    JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND ov.hidden_from_public IS NOT TRUE
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
    WHERE v.deleted_at IS NULL AND v.is_public IS NOT FALSE AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND ($3::int IS NULL OR v.year = $3)
      AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
    GROUP BY 1, 2, 3, 4
    ORDER BY 5 DESC
    LIMIT greatest(1, least($4, 50))
  $q$ USING p_make, p_model, p_year, p_limit;
END;
$function$;
COMMIT;
