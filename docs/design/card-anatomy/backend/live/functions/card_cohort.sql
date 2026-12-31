-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_cohort(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, as_of timestamp with time zone, cohort_key text, cohort_label text, price numeric, price_basis text, cabinet smallint, cabinet_label text, dress_tier text, frame_key text, parallel_key text, points_total smallint, points jsonb, rarity_tier text, produced integer, production_url text, set_since timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH ids AS (SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id),
  cur AS (
    SELECT DISTINCT ON (c.vehicle_id) c.*
      FROM ids JOIN public.card_cohorts_with_current_production(p_vehicle_ids) c ON c.vehicle_id = ids.id
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  SELECT c.vehicle_id, c.as_of, c.cohort_key, c.cohort_label, c.price, c.price_basis, c.cabinet, t.cabinet_label,
         c.dress_tier, c.frame_key, fp.key, c.points_total, c.points, c.rarity_tier, c.produced, c.production_url,
         (SELECT min(h.as_of) FROM public.vehicle_card_cohort h
           WHERE h.vehicle_id = c.vehicle_id AND h.cohort_key = c.cohort_key
             AND h.as_of > coalesce((SELECT max(o.as_of) FROM public.vehicle_card_cohort o
                                      WHERE o.vehicle_id = c.vehicle_id AND o.cohort_key <> c.cohort_key), '-infinity'))
    FROM cur c
    JOIN public.vehicles v ON v.id = c.vehicle_id AND v.deleted_at IS NULL
    JOIN public.card_dress_tiers t ON t.tier_key = c.dress_tier
    JOIN public.card_foil_parallels fp ON fp.tier = c.parallel_tier;
$function$
