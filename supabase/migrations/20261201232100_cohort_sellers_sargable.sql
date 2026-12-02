-- public.cohort_sellers: same signature, output columns, filters and ordering as 20261201052000; only the plan changes.
-- 1. LANGUAGE sql -> plpgsql with RETURN QUERY EXECUTE ... USING. A SQL-language function is planned once with the arguments
--    unknown, so `LIKE lower(p_model) || ' %'` has no constant prefix and can never use an index. EXECUTE ... USING plans
--    each call with the real values (custom plan), so the model-family prefix and the year become index conditions.
-- 2. Predicates written in forms the new partial index idx_vehicles_cohort_make_model_year (20261201232000) can match:
--      coalesce(v.is_public, true)                      ->  v.is_public IS NOT FALSE   (identical for NULL/true/false)
--      coalesce(ov.hidden_from_public, false) = false   ->  ov.hidden_from_public IS NOT TRUE   (identical)
-- Works without the index (it falls back to the old plan), so the two files can be applied in either order; apply the index first.
-- p_model still goes into LIKE as before (a '%' or '_' in it still acts as a wildcard); only the plan changes.
CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year int DEFAULT NULL, p_limit int DEFAULT 20)
RETURNS TABLE (organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  RETURN QUERY EXECUTE $q$
    SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, ov.relationship_type,
           count(DISTINCT v.id),
           count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
           percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
             FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0)::numeric
    FROM public.vehicles v
    JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND ov.hidden_from_public IS NOT TRUE
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
    WHERE v.deleted_at IS NULL AND v.is_public IS NOT FALSE
      AND lower(v.make) = lower($1)
      AND (lower(v.model) = lower($2) OR lower(v.model) LIKE lower($2) || ' %')
      AND ($3::int IS NULL OR v.year = $3)
      AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
    GROUP BY 1, 2, 3, 4
    ORDER BY 5 DESC
    LIMIT greatest(1, least($4, 50))
  $q$ USING p_make, p_model, p_year, p_limit;
END;
$fn$;

COMMENT ON FUNCTION public.cohort_sellers(text, text, int, int) IS
  'Public organizations behind a make/model(/year) cohort''s vehicles, by relationship (iOS graph fold). plpgsql + EXECUTE so the model-prefix and year use idx_vehicles_cohort_make_model_year.';

GRANT EXECUTE ON FUNCTION public.cohort_sellers(text, text, int, int) TO anon, authenticated;
