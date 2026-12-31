-- One switch for the model estimate in the feed readers: public.estimate_shown() reads pricing_config.estimate_shown.
-- While it is 'no', the deal labels, deal_score and the estimate answer empty in hero_deals(), hero_finds() (its first
--   list and the deal_score of the others) and vehicle_feed_estimates, the view the three car popups read. feed-query
--   asks the same function. No feature, column or row is removed: a better value brings all of it back with one row.
-- Why: on 816 public cars with a trusted recorded sale (0.4% block sample, read-only, 2026-12-31) the shown estimate
--   misses the sale by 34% at the median and by more than half for 33% of them.
-- Bodies below are the live ones of 2026-12-31 06:51 UTC with the switch added beside each deal gate.
-- Unchanged: vehicle_valuation_feed and its order (none of its first 1,000 rows by feed_rank_score has a deal_score),
--   heat, recorded prices, asks and bids, and nuke_estimate_current, which keeps answering for measurement.
-- Undo: set the row to 'yes' in a later migration.

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.pricing_config (key, value, set_by, reason) VALUES
  ('estimate_shown', 'no', 'migration 20261231153800',
   'the active estimate misses trusted sales by 34% at the median (816 public cars, 2026-12-31); yes brings it back in the feed, its panels and the popups')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.estimate_shown()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE((SELECT c.value = 'yes' FROM public.pricing_config c WHERE c.key = 'estimate_shown'), false);
$function$;
REVOKE ALL ON FUNCTION public.estimate_shown() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.estimate_shown() TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.estimate_shown() IS
  'Whether readers may show the model estimate and the deal labels computed from it (pricing_config.estimate_shown = yes). False when the row is missing.';

CREATE OR REPLACE FUNCTION public.hero_deals()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '10s'
AS $function$
  WITH deal_vehicles AS (
    SELECT f.vehicle_id AS id, f.year, COALESCE(f.make, 'Unknown') AS make, f.model,
           f.deal_score, f.deal_score_label, f.asking_price AS price,
           f.channel_value AS nuke_estimate, f.primary_image_url AS thumbnail
    FROM public.vehicle_valuation_feed f
    JOIN public.vehicles v ON v.id = f.vehicle_id
    WHERE f.deal_score_label IN ('plus_1', 'plus_2', 'plus_3') AND f.deal_gate_reason IS NULL AND (SELECT public.estimate_shown())
      AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ),
  top_deals AS (SELECT * FROM deal_vehicles ORDER BY deal_score DESC LIMIT 30),
  deal_by_make AS (
    SELECT make, count(*) AS cnt, max(deal_score) AS best_score
    FROM deal_vehicles GROUP BY make ORDER BY cnt DESC LIMIT 20
  ),
  price_vs_estimate AS (
    SELECT id, price, nuke_estimate,
           ROUND(((nuke_estimate - price) / NULLIF(nuke_estimate, 0)) * 100) AS discount_pct
    FROM deal_vehicles ORDER BY deal_score DESC LIMIT 50
  )
  SELECT jsonb_build_object(
    'total_deals', (SELECT count(*) FROM deal_vehicles),
    'top_deals', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model, 'deal_score', deal_score,
      'deal_label', deal_score_label, 'price', price, 'nuke_estimate', nuke_estimate, 'thumbnail', thumbnail
    )), '[]'::jsonb) FROM top_deals),
    'deal_by_make', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'make', make, 'count', cnt, 'best_score', best_score
    )), '[]'::jsonb) FROM deal_by_make),
    'price_vs_estimate', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'price', price, 'estimate', nuke_estimate, 'discount_pct', discount_pct
    )), '[]'::jsonb) FROM price_vs_estimate)
  );
$function$;

CREATE OR REPLACE FUNCTION public.hero_finds()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '10s'
AS $function$
  WITH multi_signal AS (
    SELECT
      v.id, v.year,
      COALESCE(v.make, 'Unknown') AS make, v.model,
      f.deal_score, f.deal_score_label, v.heat_score,
      v.primary_image_url AS thumbnail,
      COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.asking_price, 0::numeric), NULLIF(v.current_value, 0::numeric)) AS price,
      (SELECT count(*) FROM auction_comments ac WHERE ac.vehicle_id = v.id AND ac.posted_at > now() - interval '7 days') AS recent_comments
    FROM public.vehicle_valuation_feed f
    JOIN public.vehicles v ON v.id = f.vehicle_id
    WHERE f.deal_score_label IN ('plus_1', 'plus_2', 'plus_3') AND f.deal_gate_reason IS NULL AND (SELECT public.estimate_shown())
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.heat_score > 0
    ORDER BY (f.deal_score + COALESCE(v.heat_score, 0) * 2) DESC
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
      (SELECT f.deal_score FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = v.id AND f.deal_gate_reason IS NULL AND (SELECT public.estimate_shown())) AS deal_score,
      mc.model_count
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
      'deal_score', deal_score, 'deal_label', deal_score_label, 'heat_score', heat_score,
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

CREATE OR REPLACE VIEW public.vehicle_feed_estimates AS
SELECT f.vehicle_id, f.nuke_estimate, f.nuke_estimate_low, f.nuke_estimate_high, f.nuke_estimate_confidence,
       f.estimate_model, f.deal_score, f.deal_score_label, f.deal_gate_reason
  FROM public.vehicle_valuation_feed f
 WHERE (SELECT public.estimate_shown())
   AND (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = f.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL)
        OR public.vehicle_viewer_tied(f.vehicle_id));
COMMENT ON VIEW public.vehicle_feed_estimates IS
  'Estimate and deal columns of vehicle_valuation_feed, one row per car the caller may see: public and not deleted, or the caller is tied to it. No row while estimate_shown() is false. The feed itself is service-only.';

COMMIT;
