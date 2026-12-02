-- cohort_sellers: always a custom plan, so a given year reaches idx_vehicles_lower_make_year (lower(make), year).
-- The SQL-language body (20261201052000) ran as a generic plan: "(p_year IS NULL OR v.year = p_year)" could not be an
-- index condition, so every call walked every row of the make (Pontiac/Firebird/1973 passed the 10s statement timeout
-- on 2026-12-01; the same query with values bound took 0.4s cold). Same signature, columns, filters, grants.
-- Rollback: supabase/rollbacks/20261201150100_cohort_sellers_custom_plan_rollback.sql.
CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year int DEFAULT NULL, p_limit int DEFAULT 20)
RETURNS TABLE (organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF p_make IS NULL OR p_model IS NULL THEN RETURN; END IF;
  RETURN QUERY EXECUTE format($q$
    SELECT o.id, coalesce(o.business_name, o.name)::text, o.logo_url::text, ov.relationship_type::text,
           count(DISTINCT v.id),
           count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
           (percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
             FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0))::numeric
    FROM public.vehicles v
    JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
    WHERE v.deleted_at IS NULL AND coalesce(v.is_public, true)
      AND lower(v.make) = lower($1)
      AND (lower(v.model) = lower($2) OR lower(v.model) LIKE lower($2) || ' %%')
      %s
      AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
    GROUP BY 1, 2, 3, 4
    ORDER BY 5 DESC
    LIMIT greatest(1, least($4, 50))$q$,
    CASE WHEN p_year IS NULL THEN '' ELSE 'AND v.year = $3' END)
  USING p_make, p_model, p_year, coalesce(p_limit, 20);
END $fn$;
COMMENT ON FUNCTION public.cohort_sellers(text, text, int, int) IS
  'Public organizations behind a make/model(/year) cohort''s vehicles, by relationship (iOS graph fold). Custom plan per call.';
GRANT EXECUTE ON FUNCTION public.cohort_sellers(text, text, int, int) TO anon, authenticated;
