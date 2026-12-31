-- Undoes 20261231002000: treemap_years and treemap_sales as they stood on 2026-12-30.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.treemap_years(p_source text, p_make text, p_model text, p_exact boolean DEFAULT false)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint, auction_count bigint, avg_bids integer, avg_watchers integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH fold AS MATERIALIZED (
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE NOT coalesce(p_exact, false)
      AND lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
  ), target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    SELECT fold.model_key FROM fold
    UNION
    SELECT fn.model_l
    FROM public.mv_model_family_names fn
    WHERE NOT coalesce(p_exact, false)
      AND (fn.make_l = lower(p_make) OR lower(fn.make) = lower(p_make))
      AND (
        lower(fn.family) = lower(p_model)
        -- Longer names that start with the label belong to it only when the label is not a fold key of its own:
        -- "Defender 90 NAS" is its own sub-model tile, not part of "Defender 90".
        OR (fn.model_l LIKE lower(p_model) || ' %' AND NOT EXISTS (SELECT 1 FROM fold))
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
  )
  SELECT o.year::text AS name,
         count(*) FILTER (WHERE o.sold_amount > 0) AS count,
         (sum(o.sold_amount) FILTER (WHERE o.sold_amount > 0))::bigint AS value,
         CASE WHEN count(*) FILTER (WHERE o.sold_amount > 0) >= 5 THEN
           (percentile_cont(0.5) WITHIN GROUP (ORDER BY o.sold_amount::double precision) FILTER (WHERE o.sold_amount > 0))::bigint
         END AS median_price,
         count(*) FILTER (WHERE o.outcome = 'sold') AS sold_count,
         count(*) AS auction_count,
         round(avg(o.bat_bids) FILTER (WHERE o.sold_amount > 0 AND o.bat_bids > 0))::integer AS avg_bids,
         round(avg(o.bat_watchers) FILTER (WHERE o.sold_amount > 0 AND o.bat_watchers > 0))::integer AS avg_watchers
  FROM public.mv_treemap_outcomes o
  JOIN target_models tm ON lower(btrim(o.model)) = tm.model_l
  WHERE lower(o.brand_name) = lower(p_make)
    AND o.year IS NOT NULL
    AND (p_source IS NULL OR o.source_name = p_source)
  GROUP BY o.year
  HAVING count(*) FILTER (WHERE o.sold_amount > 0) > 0
  ORDER BY value DESC, o.year DESC;
$function$;

COMMENT ON FUNCTION public.treemap_years(text, text, text, boolean) IS 'Model years within a brand + model from mv_treemap_outcomes (sold_amount > 0). p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true matches the model alone, so the years sum to the treemap_family_models row (iOS model drill).';

DROP FUNCTION IF EXISTS public.treemap_sales(text, text, integer, boolean);
CREATE FUNCTION public.treemap_sales(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_exact boolean DEFAULT false)
 RETURNS TABLE(id uuid, year integer, make text, model text, listing_title text, sold_amount bigint, sale_basis text, primary_image_url text, mileage integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE NOT coalesce(p_exact, false)
      AND lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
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

REVOKE ALL ON FUNCTION public.treemap_sales(text, text, integer, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_sales(text, text, integer, boolean) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.treemap_sales(text, text, integer, boolean) IS 'Confirmed sales (deduped, newest-largest first, at most 200) for a brand + model, optionally one year, from mv_treemap_outcomes. p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true matches the model alone, the rows behind treemap_years(p_exact => true).';

NOTIFY pgrst, 'reload schema';
COMMIT;
