-- Reverse 20261230235300_bat_listing_cohort_indexed_reads: the definition that was live on 2026-12-30.
SET statement_timeout = '30s';
SET lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.bat_listing_cohort(p_vehicle_id uuid, p_exclude_handle text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '8s'
AS $function$
  -- Comparable sales: same make and normalized model, model year within 2, BaT sold within 24 months of this car's own
  -- sale (or of today when it has none), this car and the excluded seller's cars left out. Trim-blind by design:
  -- normalized_model is the model family. Medians are withheld below 5 comparables.
  WITH ref AS MATERIALIZED (
    SELECT v.id, v.year, lower(v.make) AS make, lower(v.normalized_model) AS nm,
           coalesce(v.sale_date, current_date) AS d
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.normalized_model IS NOT NULL
  ), seller_cars AS MATERIALIZED (
    SELECT DISTINCT vehicle_id FROM public.auction_events
    WHERE p_exclude_handle IS NOT NULL AND source = 'bat' AND seller_name = p_exclude_handle
  ), comps AS MATERIALIZED (
    SELECT coalesce(v.sale_price_usd, v.sale_price) AS price, v.year
    FROM ref r JOIN public.vehicles v
      ON lower(v.make) = r.make AND lower(v.normalized_model) = r.nm AND v.year BETWEEN r.year - 2 AND r.year + 2
    WHERE v.id <> r.id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.sale_price > 0 AND v.sale_date IS NOT NULL AND v.canonical_platform = 'bat'
      AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.sale_date BETWEEN r.d - interval '24 months' AND r.d + interval '24 months'
      AND v.id NOT IN (SELECT vehicle_id FROM seller_cars)
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM ref) THEN NULL ELSE jsonb_build_object(
    'basis', 'make + normalized model, model year +/-2, BaT sold +/-24 months',
    'n', (SELECT count(*) FROM comps),
    'median', (SELECT CASE WHEN count(*) >= 5 THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY price) END FROM comps),
    'avg', (SELECT CASE WHEN count(*) >= 5 THEN round(avg(price)) END FROM comps),
    'n_same_year', (SELECT count(*) FROM comps, ref WHERE comps.year = ref.year),
    'median_same_year', (SELECT CASE WHEN count(*) >= 5 THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY price) END
                         FROM comps, ref WHERE comps.year = ref.year)) END;
$function$

;
