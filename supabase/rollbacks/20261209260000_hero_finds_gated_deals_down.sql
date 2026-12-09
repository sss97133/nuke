-- restore hero_finds as of 2026-12-09 before 20261209260000
begin;
set local lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.hero_finds()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
AS $function$
  WITH multi_signal AS (
    SELECT
      v.id, v.year,
      COALESCE(v.make, 'Unknown') AS make, v.model,
      v.deal_score, v.heat_score,
      v.primary_image_url AS thumbnail,
      COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) AS price,
      (SELECT count(*) FROM auction_comments ac WHERE ac.vehicle_id = v.id AND ac.posted_at > now() - interval '7 days') AS recent_comments
    FROM vehicles v
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.deal_score > 70 AND v.heat_score > 0
    ORDER BY (v.deal_score + COALESCE(v.heat_score, 0) * 2) DESC
    LIMIT 30
  ),
  multi_platform AS (
    SELECT
      ve.vehicle_id AS id,
      count(DISTINCT ve.source_platform) AS platform_count,
      array_agg(DISTINCT ve.source_platform) AS platforms,
      v.year, COALESCE(v.make, 'Unknown') AS make, v.model,
      v.primary_image_url AS thumbnail,
      COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) AS price
    FROM vehicle_events ve
    JOIN vehicles v ON v.id = ve.vehicle_id
    WHERE ve.created_at > now() - interval '30 days'
      AND v.is_public IS TRUE AND v.deleted_at IS NULL
    GROUP BY ve.vehicle_id, v.year, v.make, v.model, v.primary_image_url, v.sale_price, v.asking_price, v.current_value
    HAVING count(DISTINCT ve.source_platform) > 1
    ORDER BY count(DISTINCT ve.source_platform) DESC
    LIMIT 20
  ),
  rare_finds AS (
    SELECT
      v.id, v.year, COALESCE(v.make, 'Unknown') AS make, v.model,
      v.primary_image_url AS thumbnail,
      COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) AS price,
      v.deal_score, mc.model_count
    FROM vehicles v
    JOIN LATERAL (SELECT count(*) AS model_count FROM vehicles v2 WHERE v2.make = v.make AND v2.model = v.model) mc ON true
    WHERE v.created_at > now() - interval '30 days'
      AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND mc.model_count <= 3 AND v.year IS NOT NULL
      AND COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) > 10000
    ORDER BY COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) DESC
    LIMIT 15
  )
  SELECT jsonb_build_object(
    'multi_signal', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'deal_score', deal_score, 'heat_score', heat_score,
      'price', price, 'thumbnail', thumbnail, 'recent_comments', recent_comments
    )), '[]'::jsonb) FROM multi_signal),
    'multi_platform', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'platform_count', platform_count, 'platforms', platforms,
      'price', price, 'thumbnail', thumbnail
    )), '[]'::jsonb) FROM multi_platform),
    'rare_finds', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'price', price, 'thumbnail', thumbnail, 'deal_score', deal_score,
      'model_count', model_count
    )), '[]'::jsonb) FROM rare_finds)
  );
$function$;
commit;
