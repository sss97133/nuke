-- pricing-v2-score-auction-lots: estimate the cars that are at auction before the rest of the table.
--
-- WHY. pricing_v2_score_next() walks every vehicle by updated_at, about 20,000 a day (nuke_estimates_v2, run
-- v2-fit-20261201, 2026-12-17..23: 17,943 to 23,378 rows a day). A car whose lot closes today waits for the sweep to
-- come round. Measured 2026-12-24 over lots that closed in the 14 days before: 798 of 2,299 Bring a Trailer lots and
-- 3 of 303 Cars & Bids lots had an estimate; 1,342 and 300 had neither an estimate nor a skip row, so the scorer had
-- never tried them. 6,792 vehicles with a lot ending 30 days back to 14 days ahead were waiting.
--
-- WHAT. pricing_v2_score_auction_lots(p_limit) picks vehicles from auction_events whose end date is inside the window
-- held in pricing_config (auction_lane_days_back, auction_lane_days_ahead), nearest end date to now first, with no
-- estimate and no skip row for the scoring run in the last 7 days, and hands them to pricing_v2_score_vehicles(), the
-- writer the sweep uses. A vehicle that returns no estimate gets the same 7-day skip row. Every auction_events source.
--
-- COST. The pick is one statement: 151 ms on 2026-12-24 with 6,792 vehicles due (EXPLAIN ANALYZE, end date index). The
-- writer is the sweep's: pricing-v2-score scores up to 700 vehicles in 13.0 s on average, 35.4 s at most (93 succeeded
-- cron runs, 2026-12-22..24). 150 vehicles a call, 6 calls an hour = 21,600 a day at most; the backlog clears in hours,
-- then the lane scores about the number of lots that open and close each day.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

INSERT INTO public.pricing_config (key, value, set_by, reason) VALUES
  ('auction_lane_days_back', '30', 'migration 20261224140000', 'pricing_v2_score_auction_lots: how many days after a lot ends its vehicle stays in the auction lane'),
  ('auction_lane_days_ahead', '14', 'migration 20261224140000', 'pricing_v2_score_auction_lots: how many days before a lot ends its vehicle enters the auction lane')
ON CONFLICT (key) DO NOTHING;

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

COMMENT ON FUNCTION public.pricing_v2_score_auction_lots(integer) IS
  'Auction lane of the v2 estimate scorer: vehicles with a lot ending inside pricing_config auction_lane_days_back / auction_lane_days_ahead, nearest end date first, without an estimate or skip row for scoring_v2_run in 7 days, scored through pricing_v2_score_vehicles(). Every auction_events source. Returns estimates written.';

REVOKE ALL ON FUNCTION public.pricing_v2_score_auction_lots(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v2_score_auction_lots(integer) TO service_role;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('pricing-v2-score-auction-lots', '6-56/10 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.pricing_v2_score_auction_lots(150);$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('pricing-v2-score-auction-lots', 'skylar',
  'Scores vehicles with a lot ending 30 days back to 14 days ahead (pricing_config auction_lane_days_*) into nuke_estimates_v2 ahead of the whole-table sweep, so every lot of every house carries an estimate while it runs and when it closes.',
  45000, 6, 0.10, interval '1 hour', 0.05,
  'pricing-v2-score-auction-lots: pick statement 151 ms with 6,792 vehicles due (EXPLAIN ANALYZE 2026-12-24); writer is pricing_v2_score_vehicles, which pricing-v2-score runs for up to 700 vehicles in 13.0 s avg / 35.4 s max over 93 succeeded cron runs 2026-12-22..24; this job passes 150.',
  'migration 20261224140000_pricing_score_auction_lots_first', false, 3,
  'supabase/migrations/20261224140000_pricing_score_auction_lots_first.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'pricing-v2-score-auction-lots');

COMMIT;
