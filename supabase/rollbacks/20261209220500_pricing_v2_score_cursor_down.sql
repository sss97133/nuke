-- Restores pricing_v2_score_next() of 2026-12-09 (full sort of vehicles on each run), drops the cursor table and the index.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.pricing_v2_score_next(p_limit integer DEFAULT 2000)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '300s'
AS $function$
DECLARE v_run text; v_cond text; v_ids uuid[]; v_n int;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT array_agg(id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
    WHERE v.deleted_at IS NULL AND v.year IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = v.id AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days')
      AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k WHERE k.vehicle_id = v.id AND k.run_id = v_run
                      AND k.skipped_at > now() - interval '7 days')
    ORDER BY (v.is_for_sale OR v.sale_status = 'for_sale') DESC, v.updated_at DESC
    LIMIT p_limit) q;
  IF v_ids IS NULL THEN RETURN 0; END IF;
  v_n := public.pricing_v2_score_vehicles(v_run, v_cond, v_ids);
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run)
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $function$;
DROP TABLE IF EXISTS public.pricing_v2_cursor;
COMMIT;
SET statement_timeout = '20min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_pricing_v2_cursor;
RESET statement_timeout;
