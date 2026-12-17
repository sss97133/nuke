-- grade_closed_hammer_predictions: smaller block ranges per call, and a wider margin before the statement timeout.
--
-- WHY. Cron 727 (grade-closed-hammer-predictions), first run on the 20261217013000 body, failed at 2026-12-17 06:05Z
-- (02:05 AST) with a statement timeout after 56.6 s, inside grade_hammer_predictions_by_lot's
-- "WITH cand AS MATERIALIZED" statement. grade_checked_at stayed null on every row, because the timeout rolled back
-- every write of the run.
-- A by_lot call scans up to c_span = 200 blocks. On prod, rolled back, 200-block calls on the dense ranges
-- (blocks 60447, 66333, 66133) did not finish within 9 s, while 52-block calls on the same ranges took 3.5-5.3 s and
-- 104-block calls 3.7-6.5 s. The first range (188 blocks) took 3.4-7 s.
-- The margin before statement_timeout only reserved 1.5x the slowest call so far, at least 1 s. After a fast first
-- call, it could start a later call on a dense range that ran past the 55 s statement timeout.
-- WHAT. c_span 200 -> 50, so one call scans at most 50 blocks. The margin reserves 3x the slowest call so far, and at
-- least 15 s, plus the 3 s margin. The budget still starts after the range list, and at least one call is still made.
-- Revert: supabase/rollbacks/20261217083000_grade_closed_smaller_ranges_down.sql
SET lock_timeout = '20s';

CREATE OR REPLACE FUNCTION public.grade_closed_hammer_predictions(p_budget_ms integer DEFAULT 40000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_gap constant bigint := 16;  -- blocks between two targets that one call scans rather than making a second call
  c_span constant bigint := 50;  -- most blocks one call scans (200-block calls on dense ranges took over 9 s on 2026-12-17)
  v_start timestamptz := clock_timestamp();
  -- statement_timeout of the calling statement (cron 727 sets 55 s); 0 means none.
  v_stmt_ms numeric := (SELECT setting::numeric FROM pg_catalog.pg_settings WHERE name = 'statement_timeout');
  v_ranges_ms numeric;
  v_budget_start timestamptz;
  v_call_start timestamptz;
  v_call_ms numeric := 0;
  v_max_call_ms numeric := 0;
  v_stop text := NULL;
  v_all jsonb;
  v_i integer;
  v_rpp numeric;
  v_res jsonb;
  v_from bigint;
  v_to bigint;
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

  -- Build every range first. The budget used to start at function entry, so when this range query was slow (it timed
  -- out at 55 s at 18:05Z on 2026-12-16, and the 00:05Z 2026-12-17 run took 30.1 s), the budget was already spent
  -- before the first range, every range was skipped, and the run succeeded having graded nothing.
  SELECT jsonb_agg(jsonb_build_object('from_blk', q.from_blk, 'to_blk', q.to_blk, 'n', q.n, 'last_close', q.last_close)
                   ORDER BY q.last_close DESC, q.from_blk)
    INTO v_all
  FROM (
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
  ) q;
  v_ranges := coalesce(jsonb_array_length(v_all), 0);
  SELECT coalesce(sum((e->>'n')::bigint), 0) INTO v_targets FROM jsonb_array_elements(coalesce(v_all, '[]'::jsonb)) e;
  v_ranges_ms := extract(epoch FROM clock_timestamp() - v_start) * 1000;
  v_budget_start := clock_timestamp();

  FOR v_i IN 0 .. v_ranges - 1 LOOP
    v_from := (v_all->v_i->>'from_blk')::bigint;
    v_to := (v_all->v_i->>'to_blk')::bigint;
    IF v_stop IS NOT NULL THEN
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    -- The budget counts grading time only, after the ranges are built.
    IF v_calls > 0 AND clock_timestamp() - v_budget_start > p_budget_ms * interval '1 millisecond' THEN
      v_stop := 'budget';
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    -- Never start a call that the slowest call so far suggests could reach the statement timeout: a timeout rolls
    -- back every write of this run. Keep 3 s of margin.
    IF v_calls > 0 AND v_stmt_ms > 0
       AND extract(epoch FROM clock_timestamp() - v_start) * 1000 + greatest(v_max_call_ms * 3, 15000) > v_stmt_ms - 3000 THEN
      v_stop := 'statement_timeout_margin';
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    v_call_start := clock_timestamp();
    v_res := public.grade_hammer_predictions_by_lot(
      least(100000, greatest(1, floor((v_to - v_from + 1) * v_rpp)))::integer, v_from);
    v_call_ms := extract(epoch FROM clock_timestamp() - v_call_start) * 1000;
    v_max_call_ms := greatest(v_max_call_ms, v_call_ms);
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
     WHERE h.ctid >= format('(%s,0)', v_from)::tid AND h.ctid < format('(%s,0)', v_to + 1)::tid
       AND h.auction_event_id IS NULL
       AND h.model_version IN (31, 32, 33)
       AND h.hours_remaining IS NOT NULL
       AND h.predicted_at + h.hours_remaining * interval '1 hour' < now() - interval '48 hours';
  END LOOP;

  RETURN jsonb_build_object(
    'target_rows', v_targets, 'ranges', v_ranges, 'calls', v_calls, 'blocks_scanned', v_blocks,
    'written', v_written, 'lots', v_lots, 'graded_sold', v_graded, 'graded_sold_inside_band', v_held,
    'ranges_left', v_left, 'ranges_ms', round(v_ranges_ms), 'max_call_ms', round(v_max_call_ms), 'stop', v_stop,
    'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END
$function$
;
