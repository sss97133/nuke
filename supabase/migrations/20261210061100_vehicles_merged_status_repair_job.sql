-- Return revived merge stubs to status 'merged' in small scheduled batches.
--
-- 20261210051300 created the vehicles_hold_merged_status trigger (live 2026-12-09 19:17Z), but its one-statement repair
-- of the 3,380 existing stubs hit the 5 min statement timeout: each vehicles update fires the row triggers and index
-- maintenance of a 55-index table. 3,356 stubs remain. This job repairs 100 per run every 10 minutes and unschedules
-- itself when none remain.

SET lock_timeout = '5s';
SET statement_timeout = '2min';

CREATE OR REPLACE FUNCTION public.repair_merged_stub_status(p_limit int DEFAULT 150)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n int;
  v_left int;
BEGIN
  IF p_limit < 1 OR p_limit > 1000 THEN RAISE EXCEPTION 'repair_merged_stub_status: p_limit 1..1000'; END IF;
  UPDATE vehicles v SET status = 'merged'
   WHERE v.id IN (
     SELECT s.id FROM vehicles s
      WHERE s.merged_into_vehicle_id IS NOT NULL
        AND s.status IS DISTINCT FROM 'merged'
        AND vehicle_merge_terminal(s.id) IS NOT NULL
      LIMIT p_limit);
  GET DIAGNOSTICS n = ROW_COUNT;
  SELECT count(*) INTO v_left FROM vehicles s
   WHERE s.merged_into_vehicle_id IS NOT NULL AND s.status IS DISTINCT FROM 'merged'
     AND vehicle_merge_terminal(s.id) IS NOT NULL;
  IF v_left = 0 THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'repair-merged-stub-status';
  END IF;
  RETURN jsonb_build_object('repaired', n, 'remaining', v_left);
END
$$;

REVOKE ALL ON FUNCTION public.repair_merged_stub_status(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.repair_merged_stub_status(int) TO service_role;

-- Test: the hold trigger keeps a merged stub merged (probe write rolled back).
DO $$
DECLARE
  v_stub uuid;
  v_status text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'vehicles_hold_merged_status') THEN
    RAISE EXCEPTION 'vehicles_hold_merged_status trigger missing';
  END IF;
  SELECT id INTO v_stub FROM public.vehicles WHERE merged_into_vehicle_id IS NOT NULL AND status = 'merged' LIMIT 1;
  IF v_stub IS NULL THEN RETURN; END IF;
  BEGIN
    UPDATE public.vehicles SET status = 'active' WHERE id = v_stub;
    SELECT status INTO v_status FROM public.vehicles WHERE id = v_stub;
    IF v_status IS DISTINCT FROM 'merged' THEN
      RAISE EXCEPTION 'vehicles_hold_merged_status: stub % revived to %', v_stub, v_status;
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'hold_test_rollback';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'hold_test_rollback' THEN RAISE; END IF;
  END;
END
$$;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'repair-merged-stub-status';
SELECT cron.schedule('repair-merged-stub-status', '3-59/10 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '4min'; SET lock_timeout = '5s'; SELECT public.repair_merged_stub_status(100)$cmd$);
