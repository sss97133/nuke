-- treemap_sales: an exact-model option so a model-year's sale list is that model's sales.
--
-- Same widening as treemap_years before 20261203151500: p_model also takes in its family and every model
-- that starts with it (model LIKE p_model || ' %'). The web passes a family name and wants that. The iOS
-- map opens one model from treemap_family_models, then a year from treemap_years(p_exact => true), then
-- this list, so the list held other models. Measured 2026-12-03: Chevrolet "Corvette Convertible" 1967 is
-- 93 sales in treemap_years(p_exact => true); this reader returned 200 rows (its LIMIT), 84 of them that
-- model and the rest "Corvette Convertible 4-Speed", "... 327/300 4-Speed" and 9 more.
--
-- p_exact defaults to false, so the three-argument call (HomePage.tsx) keeps its behaviour. The
-- three-argument function is dropped in the same transaction so a three-argument call is not ambiguous.
-- The join trims o.model, as treemap_years does, so the list and the year cell count the same rows.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.treemap_sales(text, text, integer);

CREATE FUNCTION public.treemap_sales(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_exact boolean DEFAULT false)
 RETURNS TABLE(id uuid, year integer, make text, model text, listing_title text, sold_amount bigint, sale_basis text, primary_image_url text, mileage integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    SELECT fn.model_l
    FROM public.mv_model_family_names fn
    WHERE NOT coalesce(p_exact, false)
      AND (fn.make_l = lower(p_make) OR lower(fn.make) = lower(p_make))
      AND (
        lower(fn.family) = lower(p_model)
        OR fn.model_l LIKE lower(p_model) || ' %'
        OR (lower(p_make) = 'chevrolet' AND lower(p_model) = 'silverado' AND fn.model_l LIKE '%silverado%')
        OR (lower(p_make) = 'gmc' AND lower(p_model) = 'sierra' AND fn.model_l LIKE '%sierra%')
        OR (lower(p_make) = 'chevrolet' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', '3100', '3600', '3800', 'Apache', 'Cameo',
          'C10', 'K10', 'C20', 'K20', 'C30', 'K30',
          'C1500', 'K1500', '454 SS', 'C2500', 'K2500', 'C3500', 'K3500', '3500',
          'S10', 'S-10 Pickup', 'Silverado'
        ))
        OR (lower(p_make) = 'gmc' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', 'C1500', 'K1500', 'Sierra', 'Syclone',
          'Sonoma', 'S15 Pickup', 'Caballero', 'C2500', 'K2500', 'C3500', 'K3500'
        ))
        OR (lower(p_make) = 'ford' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', 'F-1', 'F-100', 'F-150', 'F-250', 'F-350', 'F-450', 'Ranger'
        ))
      )
  ),
  deduped AS (
    SELECT DISTINCT ON (
      o.year,
      o.sold_amount::bigint,
      COALESCE(
        CASE WHEN v.sale_date IS NOT NULL AND to_char(v.sale_date, 'MM-DD') <> '01-01' THEN v.sale_date::text END,
        CASE WHEN v.mileage IS NOT NULL AND v.mileage > 0 THEN 'mi:' || v.mileage::text END,
        NULLIF(regexp_replace(lower(COALESCE(NULLIF(btrim(v.listing_url), ''), NULLIF(btrim(v.discovery_url), ''))), '^https?://(www\.)?|/+$|\?.*$', '', 'g'), ''),
        v.id::text
      )
    )
      v.id, v.year, v.make, v.model,
      COALESCE(v.listing_title, v.bat_listing_title) AS listing_title,
      o.sold_amount::bigint AS sold_amount,
      o.sale_basis, v.primary_image_url, v.mileage
    FROM public.mv_treemap_outcomes o
    JOIN target_models tm ON lower(btrim(o.model)) = tm.model_l
    JOIN public.vehicles v ON v.id = o.id
    WHERE lower(o.brand_name) = lower(p_make)
      AND (p_year IS NULL OR o.year = p_year)
      AND o.sold_amount > 0
      AND v.is_public IS TRUE AND v.deleted_at IS NULL
    ORDER BY
      o.year,
      o.sold_amount::bigint DESC,
      COALESCE(
        CASE WHEN v.sale_date IS NOT NULL AND to_char(v.sale_date, 'MM-DD') <> '01-01' THEN v.sale_date::text END,
        CASE WHEN v.mileage IS NOT NULL AND v.mileage > 0 THEN 'mi:' || v.mileage::text END,
        NULLIF(regexp_replace(lower(COALESCE(NULLIF(btrim(v.listing_url), ''), NULLIF(btrim(v.discovery_url), ''))), '^https?://(www\.)?|/+$|\?.*$', '', 'g'), ''),
        v.id::text
      ),
      (COALESCE(v.listing_title, v.bat_listing_title) IS NOT NULL) DESC,
      (v.primary_image_url IS NOT NULL) DESC,
      (NULLIF(btrim(v.vin), '') IS NOT NULL) DESC,
      (NULLIF(btrim(v.listing_url), '') IS NOT NULL) DESC,
      length(COALESCE(v.model, '')) DESC,
      v.id
  )
  SELECT id, year, make, model, listing_title, sold_amount, sale_basis, primary_image_url, mileage
  FROM deduped
  ORDER BY sold_amount DESC, id
  LIMIT 200;
$function$;

COMMENT ON FUNCTION public.treemap_sales(text, text, integer, boolean) IS
  'Confirmed sales (deduped, newest-largest first, at most 200) for a brand + model, optionally one year, from mv_treemap_outcomes. p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true matches the model alone, the rows behind treemap_years(p_exact => true).';

REVOKE ALL ON FUNCTION public.treemap_sales(text, text, integer, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_sales(text, text, integer, boolean) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
