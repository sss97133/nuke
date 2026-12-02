-- Rollback for 20261201150100_cohort_sellers_custom_plan.sql: restores the 20261201052000 SQL-language body (generic plan; slow for large makes).
BEGIN;
CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year int DEFAULT NULL, p_limit int DEFAULT 20)
RETURNS TABLE (organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, ov.relationship_type,
         count(DISTINCT v.id),
         count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
         percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
           FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0)::numeric
  FROM public.vehicles v
  JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
  JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
  WHERE v.deleted_at IS NULL AND coalesce(v.is_public, true)
    AND lower(v.make) = lower(p_make)
    AND (lower(v.model) = lower(p_model) OR lower(v.model) LIKE lower(p_model) || ' %')
    AND (p_year IS NULL OR v.year = p_year)
    AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
  GROUP BY 1, 2, 3, 4
  ORDER BY 5 DESC
  LIMIT greatest(1, least(p_limit, 50));
$fn$;
GRANT EXECUTE ON FUNCTION public.cohort_sellers(text, text, int, int) TO anon, authenticated;
COMMIT;
