-- Revert 20261217013000_grade_closed_budget_after_ranges: restore the grade_closed_hammer_predictions body from
-- 20261216220000 (budget counted from function entry). No data is changed.
SET lock_timeout = '20s';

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
$function$
;
