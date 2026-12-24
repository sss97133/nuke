-- pricing-v2-score-auction-lots: pick the nearest lots without reading the whole window, then resume the job.
--
-- WHY. job_governor paused cron job pricing-v2-score-auction-lots at 2026-12-24 14:30Z (failure_rate, runtime). It had run 11
-- times: 9 succeeded in 8.0 to 21.5 s, 2 (14:06Z, 14:26Z) hit the 55 s statement timeout inside the pick, before any
-- scoring (cron.job_run_details). The pick probed vehicles, nuke_estimates_v2 and pricing_v2_skips for every lot in
-- the 44-day window (7,300 lots, 5,462 cars due) and only then kept 150.
--
-- WHAT. Same rules, same order, same ids. Two walks of idx_auction_events_end_date, back and ahead from now(), each
-- stop at the limit, and the nearest of both are kept. A lot whose car has a nearer lot in the window is passed over,
-- so a car counts once, at its nearest lot. No new index.
--
-- MEASURED, production, read-only, 2026-12-24 18:16Z to 18:22Z (EXPLAIN ANALYZE, BUFFERS; 8 kB blocks):
--   limit 150                 first run (partly cold)              repeat (warm)
--   before                    5,866 ms, 71,656 blocks, 16,653 read   1,000 ms, 71,647 blocks
--   after                     3,495 ms, 12,152 blocks,  4,549 read     129 ms, 11,913 blocks
--   The new pick ran first and warmed pages the old one then hit, so the blocks read are the fair cold comparison,
--   not the milliseconds. The old pick read 19,295 blocks when it was run on its own at 18:15Z.
--   One statement, one snapshot: ordered ids identical to the old pick at limits 1, 150 and 500.
-- WHEN THE BACKLOG IS GONE a side with fewer than the limit due is walked to its end. One estimate probe for each of
-- the 7,300 lots cost 30,564 blocks (2.7 s, 3,442 read): more than the figure above, under half of the old pick.
--
-- BUDGET. Runtime 45 s -> 30 s: the slowest success was 21.5 s with the old pick. Failure rate stays 0.10. The window
-- goes from 1 hour to 3 and the minimum from 3 runs to 10, because at 6 runs an hour a 1-hour window holds at most 6
-- finished runs and as few as 3, where one failure is 33%. job_governor_tick counts whole clock hours, so 3 hours
-- hold 12 to 17 runs: one failure passes, two breach. The pause would still have happened: 2 of 11 runs is 18%.
-- The cost: after a resume the first verdict waits for 10 runs in whole hours, 100 minutes or more, instead of 3.
--
-- NO auction_close_yield. The job prices lots before they close, and the rule (30 minutes before an end to 15 after)
-- covered 286 of its 1,008 slots in the 7 days to 2026-12-24 18:00Z (28%), mostly 17Z to 21Z, when most lots end. None
-- of the 7 days had a covered slot in the 14Z hour, when both timeouts happened. The sister pricing-v2-score calls
-- the function, but the rule row's job list does not name it, so its call always returns false.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $guard$
DECLARE v_md5 text;
BEGIN
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc
   WHERE oid = to_regprocedure('public.pricing_v2_score_auction_lots(integer)');
  IF v_md5 IS NULL OR v_md5 NOT IN ('f73a076c916a1f18961a06663787c2c8', '4b04f6c346bbb35ac63ca471026466a3') THEN
    RAISE EXCEPTION 'pricing_v2_score_auction_lots(integer) is not the body this migration was written against (md5 %)', v_md5;
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.pricing_v2_score_auction_lots(p_limit integer DEFAULT 150)
RETURNS integer LANGUAGE plpgsql SET search_path = public SET statement_timeout = '50s' AS $fn$
DECLARE
  v_run text; v_cond text; v_ids uuid[]; v_n int;
  v_back int; v_ahead int;
  v_limit int := least(greatest(coalesce(p_limit, 150), 1), 500);
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT CASE WHEN value ~ '^\d{1,3}$' THEN value::int END INTO v_back FROM public.pricing_config WHERE key = 'auction_lane_days_back';
  SELECT CASE WHEN value ~ '^\d{1,3}$' THEN value::int END INTO v_ahead FROM public.pricing_config WHERE key = 'auction_lane_days_ahead';
  IF v_back IS NULL OR v_ahead IS NULL THEN
    RAISE EXCEPTION 'pricing_v2_score_auction_lots: pricing_config needs auction_lane_days_back and auction_lane_days_ahead as whole days';
  END IF;

  -- Two walks of idx_auction_events_end_date, back and ahead from now, each stopping at the limit; the nearest of
  -- both are taken. A lot is passed over when the same car has a nearer lot in the window, so a car counts once.
  SELECT array_agg(q.vehicle_id ORDER BY q.dist, q.vehicle_id) INTO v_ids
  FROM (
    SELECT s.vehicle_id, s.dist
    FROM (
    (SELECT ae.vehicle_id, abs(extract(epoch FROM ae.auction_end_date - now())) AS dist
     FROM public.auction_events ae
     WHERE ae.auction_end_date >= now() - make_interval(days => v_back)
       AND ae.auction_end_date <  now()
       AND ae.duplicate_of IS NULL
       AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e
                       WHERE e.vehicle_id = ae.vehicle_id AND e.run_id = v_run
                         AND e.computed_at > now() - interval '7 days')
       AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k
                       WHERE k.vehicle_id = ae.vehicle_id AND k.run_id = v_run
                         AND k.skipped_at > now() - interval '7 days')
       AND EXISTS (SELECT 1 FROM public.vehicles v
                   WHERE v.id = ae.vehicle_id AND v.deleted_at IS NULL AND v.year IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.auction_events o
                       WHERE o.vehicle_id = ae.vehicle_id AND o.duplicate_of IS NULL
                         AND o.auction_end_date >= now() - make_interval(days => v_back)
                         AND o.auction_end_date <  now() + make_interval(days => v_ahead)
                         AND (abs(extract(epoch FROM o.auction_end_date - now())), o.id)
                           < (abs(extract(epoch FROM ae.auction_end_date - now())), ae.id))
     ORDER BY ae.auction_end_date DESC, ae.vehicle_id
     LIMIT v_limit)
    UNION ALL
    (SELECT ae.vehicle_id, abs(extract(epoch FROM ae.auction_end_date - now())) AS dist
     FROM public.auction_events ae
     WHERE ae.auction_end_date >= now()
       AND ae.auction_end_date <  now() + make_interval(days => v_ahead)
       AND ae.duplicate_of IS NULL
       AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e
                       WHERE e.vehicle_id = ae.vehicle_id AND e.run_id = v_run
                         AND e.computed_at > now() - interval '7 days')
       AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k
                       WHERE k.vehicle_id = ae.vehicle_id AND k.run_id = v_run
                         AND k.skipped_at > now() - interval '7 days')
       AND EXISTS (SELECT 1 FROM public.vehicles v
                   WHERE v.id = ae.vehicle_id AND v.deleted_at IS NULL AND v.year IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.auction_events o
                       WHERE o.vehicle_id = ae.vehicle_id AND o.duplicate_of IS NULL
                         AND o.auction_end_date >= now() - make_interval(days => v_back)
                         AND o.auction_end_date <  now() + make_interval(days => v_ahead)
                         AND (abs(extract(epoch FROM o.auction_end_date - now())), o.id)
                           < (abs(extract(epoch FROM ae.auction_end_date - now())), ae.id))
     ORDER BY ae.auction_end_date ASC, ae.vehicle_id
     LIMIT v_limit)
    ) s
    ORDER BY s.dist, s.vehicle_id
    LIMIT v_limit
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

DO $budget$
DECLARE
  target constant text := 'pricing-v2-score-auction-lots';
  actor constant text := 'migration 20261224233000_pricing_lot_pick_stops_early';
  g public.job_registry%ROWTYPE;
BEGIN
  IF to_regproc('public.job_registry_set_budget') IS NULL OR to_regproc('public.job_governor_resume') IS NULL THEN RETURN; END IF;
  SELECT * INTO g FROM public.job_registry WHERE jobname = target FOR UPDATE;
  -- Only the budget this was measured against is replaced, so a replay or a later budget is left alone.
  IF NOT FOUND OR g.max_runtime_ms <> 45000 OR g.failure_window <> interval '1 hour' THEN RETURN; END IF;
  PERFORM public.job_registry_set_budget(target, 30000, 6, 0.10, interval '3 hours', 0.05,
    'pricing-v2-score-auction-lots: 9 succeeded runs on 2026-12-24 took 8.0 to 21.5 s with the old pick, 2 timed out at 55 s in it (cron.job_run_details). Pick now 11,913 blocks, 129 ms warm; 12,152 blocks, 4,549 read, 3.5 s partly cold; was 71,647 (EXPLAIN ANALYZE, 2026-12-24). 3 h window (12 to 17 runs) and 10 runs minimum: one failure passes, two breach.',
    actor, false, 10);
  -- Resume this pause only: never a human hold or a later pause.
  IF g.status = 'paused_by_governor' AND g.paused_at = timestamptz '2026-12-24 14:30:00.779737+00' THEN
    PERFORM public.job_governor_resume(target, actor,
      'The pick that timed out now stops at the limit: 12,152 blocks instead of 71,656, same ids.');
  END IF;
END
$budget$;

COMMIT;
