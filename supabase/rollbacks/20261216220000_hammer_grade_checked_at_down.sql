-- Revert 20261216220000_hammer_grade_checked_at: the cron command, the pre-migration grade_closed_hammer_predictions
-- body (md5 42e569b8da637ecbfdd5566f5b2bb688 of pg_get_functiondef on 2026-12-16), the reopen function and the column (its two partial indexes
-- from 20261216220100 drop with it).
SET lock_timeout = '20s';
SET statement_timeout = '60s';
BEGIN;
DO $cron$
DECLARE v_id bigint;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid INTO v_id FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions';
  IF v_id IS NOT NULL THEN
    PERFORM cron.alter_job(job_id := v_id, command := $cmd$SET statement_timeout = '55s'; SELECT public.grade_closed_hammer_predictions(20000);$cmd$);
  END IF;
END
$cron$;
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
  END LOOP;

  RETURN jsonb_build_object(
    'target_rows', v_targets, 'ranges', v_ranges, 'calls', v_calls, 'blocks_scanned', v_blocks,
    'written', v_written, 'lots', v_lots, 'graded_sold', v_graded, 'graded_sold_inside_band', v_held,
    'ranges_left', v_left, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END
$function$;
DROP FUNCTION IF EXISTS public.reopen_checked_hammer_predictions(integer);
ALTER TABLE public.hammer_predictions DROP COLUMN IF EXISTS grade_checked_at;
COMMIT;
