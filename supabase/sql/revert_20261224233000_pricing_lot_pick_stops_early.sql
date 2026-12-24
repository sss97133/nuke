-- Undo for 20261224233000_pricing_lot_pick_stops_early: the pick of 20261224140000 and its budget come back.
-- The job is not paused here. The old pick timed out on a cold cache, so pause it first if that matters:
-- SELECT public.job_governor_pause('pricing-v2-score-auction-lots', <actor>, <reason>);
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

CREATE OR REPLACE FUNCTION public.pricing_v2_score_auction_lots(p_limit integer DEFAULT 150)
RETURNS integer LANGUAGE plpgsql SET search_path = public SET statement_timeout = '50s' AS $fn$
DECLARE
  v_run text; v_cond text; v_ids uuid[]; v_n int;
  v_back int; v_ahead int;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT CASE WHEN value ~ '^\d{1,3}$' THEN value::int END INTO v_back FROM public.pricing_config WHERE key = 'auction_lane_days_back';
  SELECT CASE WHEN value ~ '^\d{1,3}$' THEN value::int END INTO v_ahead FROM public.pricing_config WHERE key = 'auction_lane_days_ahead';
  IF v_back IS NULL OR v_ahead IS NULL THEN
    RAISE EXCEPTION 'pricing_v2_score_auction_lots: pricing_config needs auction_lane_days_back and auction_lane_days_ahead as whole days';
  END IF;

  SELECT array_agg(q.vehicle_id ORDER BY q.dist, q.vehicle_id) INTO v_ids
  FROM (
    SELECT d.vehicle_id, d.dist
    FROM (
      SELECT DISTINCT ON (ae.vehicle_id) ae.vehicle_id,
             abs(extract(epoch FROM ae.auction_end_date - now())) AS dist
      FROM public.auction_events ae
      JOIN public.vehicles v ON v.id = ae.vehicle_id
      WHERE ae.auction_end_date >= now() - make_interval(days => v_back)
        AND ae.auction_end_date <  now() + make_interval(days => v_ahead)
        AND ae.duplicate_of IS NULL
        AND v.deleted_at IS NULL AND v.year IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e
                        WHERE e.vehicle_id = ae.vehicle_id AND e.run_id = v_run
                          AND e.computed_at > now() - interval '7 days')
        AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k
                        WHERE k.vehicle_id = ae.vehicle_id AND k.run_id = v_run
                          AND k.skipped_at > now() - interval '7 days')
      ORDER BY ae.vehicle_id, abs(extract(epoch FROM ae.auction_end_date - now()))
    ) d
    ORDER BY d.dist, d.vehicle_id
    LIMIT least(greatest(coalesce(p_limit, 150), 1), 500)
  ) q;
  IF v_ids IS NULL THEN RETURN 0; END IF;

  v_n := public.pricing_v2_score_vehicles(v_run, v_cond, v_ids);
  -- Same retry clock as pricing_v2_score_next: no fresh estimate after the call means try again in 7 days.
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                    AND e.computed_at > now() - interval '7 days')
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $fn$;

SELECT public.job_registry_set_budget('pricing-v2-score-auction-lots', 45000, 6, 0.10, interval '1 hour', 0.05,
  'pricing-v2-score-auction-lots: budget of 20261224140000 restored by the undo of 20261224233000_pricing_lot_pick_stops_early.',
  'undo 20261224233000_pricing_lot_pick_stops_early', false, 3)
WHERE to_regproc('public.job_registry_set_budget') IS NOT NULL
  AND EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'pricing-v2-score-auction-lots');

COMMIT;
