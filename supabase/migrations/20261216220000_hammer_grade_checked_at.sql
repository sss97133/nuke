-- hammer_predictions.grade_checked_at: grade-closed-hammer-predictions (cron 727) stops re-reading rows it already judged.
--
-- WHY. Cron 727 timed out 3 of its last 4 runs (55 s) and the job governor paused it (ledger 364, 2026-12-16 20:55Z).
-- Of its 14,034 closed, ungraded v31-33 targets, 5,896 closed more than 48 h ago: grade_hammer_predictions_by_lot judged
-- them and could not resolve a lot, left them untouched, and every 6 h run read them again (~58% of the targets).
-- WHAT. A typed timestamp, grade_checked_at: set for rows by_lot left unresolved more than 48 h after close, in the
-- block range it just graded. Checked rows leave the target filter and the open-target partial index (20261216220100).
-- reopen_checked_hammer_predictions clears the mark when an auction_events row for the vehicle is created or updated
-- after the check (by_lot resolves a row only through an auction_events lot row), so new lot evidence still grades it.
-- The cron command runs the reopen first. The job stays paused here; the governor resume follows a new budget.
-- Revert: supabase/rollbacks/20261216220000_hammer_grade_checked_at_down.sql
SET lock_timeout = '20s';
SET statement_timeout = '60s';
BEGIN;

ALTER TABLE public.hammer_predictions ADD COLUMN IF NOT EXISTS grade_checked_at timestamptz;
COMMENT ON COLUMN public.hammer_predictions.grade_checked_at IS
  'When grade_closed_hammer_predictions judged this ungraded row (auction_event_id NULL) more than 48 h after its close and could not resolve its lot. Checked rows leave the open-target index until reopen_checked_hammer_predictions sets it NULL (new auction_events evidence for the vehicle).';

CREATE OR REPLACE FUNCTION public.grade_closed_hammer_predictions(p_budget_ms integer DEFAULT 40000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_gap constant bigint := 16;  -- blocks between two targets that one call scans rather than making a second call
  c_span constant bigint := 200;  -- most blocks one call scans (~0.5 s measured; 2,000 blocks took 27 s)
  v_start timestamptz := clock_timestamp();
  v_rpp numeric;
  v_res jsonb;
  r record;
  v_ranges integer := 0;
  v_calls integer := 0;
  v_blocks bigint := 0;
  v_targets bigint := 0;
  v_graded bigint := 0;
  v_held bigint := 0;
  v_written bigint := 0;
  v_lots bigint := 0;
  v_left integer := 0;
BEGIN
  IF p_budget_ms IS NULL OR p_budget_ms < 1000 OR p_budget_ms > 50000 THEN
    RAISE EXCEPTION 'grade_closed_hammer_predictions: p_budget_ms must be 1000..50000, got %', p_budget_ms;
  END IF;

  -- The grader turns p_batch into blocks with this same estimate; floor(blocks * rows per page) gives back the blocks.
  SELECT CASE WHEN relpages > 0 AND reltuples > 0 THEN reltuples::numeric / relpages ELSE 20 END
    INTO v_rpp FROM pg_catalog.pg_class WHERE oid = 'public.hammer_predictions'::regclass;

  FOR r IN
    WITH t AS (
      SELECT (h.ctid::text::point)[0]::bigint AS blk,
             h.predicted_at + h.hours_remaining * interval '1 hour' AS own_close
      FROM public.hammer_predictions h
      WHERE h.auction_event_id IS NULL
        AND h.model_version IN (31, 32, 33)
        AND h.predicted_at > now() - interval '30 days'
        AND h.hours_remaining IS NOT NULL
        AND h.predicted_at + h.hours_remaining * interval '1 hour' < now()
        AND NOT coalesce(CASE WHEN h.notes IS JSON OBJECT THEN h.notes::jsonb ? 'house' END, false)
        AND h.grade_checked_at IS NULL
    ), b AS (
      SELECT blk, count(*) AS n, max(own_close) AS last_close FROM t GROUP BY blk
    ), s AS (
      SELECT b.*, CASE WHEN blk - lag(blk) OVER (ORDER BY blk) <= c_gap THEN 0 ELSE 1 END AS starts FROM b
    ), g AS (
      SELECT s.*, sum(starts) OVER (ORDER BY blk) AS grp FROM s
    ), c AS (
      SELECT g.*, (blk - min(blk) OVER (PARTITION BY grp)) / c_span AS part FROM g
    )
    SELECT min(blk) AS from_blk, max(blk) AS to_blk, sum(n) AS n, max(last_close) AS last_close
    FROM c GROUP BY grp, part
    ORDER BY max(last_close) DESC, min(blk)
  LOOP
    v_ranges := v_ranges + 1;
    v_targets := v_targets + r.n;
    IF clock_timestamp() - v_start > p_budget_ms * interval '1 millisecond' THEN
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    v_res := public.grade_hammer_predictions_by_lot(
      least(100000, greatest(1, floor((r.to_blk - r.from_blk + 1) * v_rpp)))::integer, r.from_blk);
    v_calls := v_calls + 1;
    v_blocks := v_blocks + coalesce((v_res->>'blocks_scanned')::bigint, 0);
    v_graded := v_graded + coalesce((v_res->>'graded')::bigint, 0);
    v_held := v_held + coalesce((v_res->>'held')::bigint, 0);
    v_written := v_written + coalesce((v_res->>'written')::bigint, 0);
    v_lots := v_lots + coalesce((v_res->>'lots')::bigint, 0);
    -- Rows in this range that by_lot judged and could not resolve, closed over 48 h ago: record the check so the next
    -- runs skip them instead of re-reading them every 6 h (they re-open when their vehicle gains new lot evidence).
    UPDATE public.hammer_predictions h
       SET grade_checked_at = clock_timestamp()
     WHERE h.ctid >= format('(%s,0)', r.from_blk)::tid AND h.ctid < format('(%s,0)', r.to_blk + 1)::tid
       AND h.auction_event_id IS NULL
       AND h.model_version IN (31, 32, 33)
       AND h.hours_remaining IS NOT NULL
       AND h.predicted_at + h.hours_remaining * interval '1 hour' < now() - interval '48 hours';
  END LOOP;

  RETURN jsonb_build_object(
    'target_rows', v_targets, 'ranges', v_ranges, 'calls', v_calls, 'blocks_scanned', v_blocks,
    'written', v_written, 'lots', v_lots, 'graded_sold', v_graded, 'graded_sold_inside_band', v_held,
    'ranges_left', v_left, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END
$function$;

CREATE OR REPLACE FUNCTION public.reopen_checked_hammer_predictions(p_limit integer DEFAULT 5000)
 RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
  WITH r AS (
    SELECT h.id FROM public.hammer_predictions h
    WHERE h.grade_checked_at IS NOT NULL AND h.auction_event_id IS NULL
      AND h.predicted_at > now() - interval '30 days'
      AND EXISTS (SELECT 1 FROM public.auction_events e
                  WHERE e.vehicle_id = h.vehicle_id AND greatest(e.created_at, e.updated_at) > h.grade_checked_at)
    LIMIT greatest(1, least(coalesce(p_limit, 5000), 50000))
  ), u AS (
    UPDATE public.hammer_predictions h SET grade_checked_at = NULL FROM r WHERE h.id = r.id RETURNING 1
  ) SELECT count(*)::integer FROM u
$fn$;
COMMENT ON FUNCTION public.reopen_checked_hammer_predictions(integer) IS
  'Clears hammer_predictions.grade_checked_at where an auction_events row for the vehicle changed after the check, so grade_closed_hammer_predictions grades it again. Run before it by cron 727.';
REVOKE ALL ON FUNCTION public.reopen_checked_hammer_predictions(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reopen_checked_hammer_predictions(integer) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reopen_checked_hammer_predictions(integer) TO service_role;

-- Cron 727's command (schedule and active flag unchanged: the governor owns the pause and the resume).
DO $cron$
DECLARE v_id bigint;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid INTO v_id FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions';
  IF v_id IS NOT NULL THEN
    PERFORM cron.alter_job(job_id := v_id, command := $cmd$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.reopen_checked_hammer_predictions(5000); SELECT public.grade_closed_hammer_predictions(20000);$cmd$);
  END IF;
END
$cron$;

COMMIT;
