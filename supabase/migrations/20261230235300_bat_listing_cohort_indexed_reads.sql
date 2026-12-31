-- bat_listing_cohort: read the seller's lots and the comparable sales from the indexes that already exist.
--
-- WHY (prod, 2026-12-30, logged out). The seller page asks this once per sold car. Three 1987 911s, twice each:
--   six of six answered 500 at the function's own 8 s limit. EXPLAIN (ANALYZE, BUFFERS), generic plan, 11.7 s:
--   1. seller_cars: parallel seq scan of auction_events (132,464 blocks, 6.0 s). No index leads with seller_name for
--      lots that carry a seller identity.
--   2. comps: `is_public IS TRUE` does not match the partial index on (make, normalized model, year), so the plan
--      took the index without year and dropped 43,999 rows to keep 427 (5.7 s).
-- AFTER, same car and seller, same generic plan: 427 comparables again, 2,094 blocks instead of 174,586, 42 ms.
-- WHAT. seller_cars reads the two halves bat_seller_profile already reads. comps says `is_public`. No new index.
-- Reversal: re-run the previous definition of the function.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.bat_listing_cohort(p_vehicle_id uuid, p_exclude_handle text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '8s'
AS $function$
  -- house-ok: the comparables beside one Bring a Trailer seller's sold cars; the name, the basis text and the page say so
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
    -- the two indexed halves bat_seller_profile reads: lots tied to the seller's identity, then lots with only the name
    SELECT e.vehicle_id FROM public.external_identities ei
    JOIN public.auction_events e ON e.seller_external_identity_id = ei.id
    WHERE ei.platform IN ('bat', 'bringatrailer') AND lower(ei.handle) = lower(p_exclude_handle)
      AND e.source = 'bat' AND e.seller_name = p_exclude_handle AND e.vehicle_id IS NOT NULL
    UNION
    SELECT e.vehicle_id FROM public.auction_events e
    WHERE e.seller_external_identity_id IS NULL
      AND e.source = 'bat' AND e.seller_name = p_exclude_handle AND e.vehicle_id IS NOT NULL
  ), comps AS MATERIALIZED (
    SELECT coalesce(v.sale_price_usd, v.sale_price) AS price, v.year
    FROM ref r JOIN public.vehicles v
      ON lower(v.make) = r.make AND lower(v.normalized_model) = r.nm AND v.year BETWEEN r.year - 2 AND r.year + 2
    -- `is_public`, as idx_vehicles_priced_sales_make_normalized_model states it: with IS TRUE the planner could not use it
    WHERE v.id <> r.id AND v.is_public AND v.deleted_at IS NULL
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
$function$;
