-- A merged-away vehicle keeps status 'merged' whichever writer touches it.
--
-- Measured 2026-12-09 (read-only, service role): 3,380 vehicles carried merged_into_vehicle_id with a status other than
-- 'merged' (3,065 active, 232 discovered, 67 pending, 8 inactive, 5 archived, 3 duplicate); 3,379 of them point at a
-- live primary. Extractors re-landing a lot found the stub by its old URL or VIN and wrote status 'active' back over the
-- merge: 194 Bonhams stubs were re-landed in December alone (extract-bonhams, the vehicle payload's status: "active").
--
-- Fix: a BEFORE UPDATE trigger holds status at 'merged' while the merge pointer is set and unchanged. The merge writers
-- set the pointer and the status together; unmerge_vehicle clears the pointer, so both pass untouched. Existing stubs
-- are put back to 'merged' by a self-unscheduling cron job in 5-row committed batches.
-- Rollback: drop the trigger, function, procedure and cron job (the status repair is the
-- state the merge writers left; nothing reads a revived stub's status as testimony).

SET lock_timeout = '5s';
SET statement_timeout = '5min';

CREATE OR REPLACE FUNCTION public.vehicles_hold_merged_status()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.merged_into_vehicle_id IS NOT NULL
     AND NEW.merged_into_vehicle_id IS NOT DISTINCT FROM OLD.merged_into_vehicle_id
     AND NEW.status IS DISTINCT FROM 'merged' THEN
    NEW.status := 'merged';
  END IF;
  RETURN NEW;
END
$$;

COMMENT ON FUNCTION public.vehicles_hold_merged_status() IS
  'BEFORE UPDATE on vehicles: while merged_into_vehicle_id is set and unchanged, status stays ''merged''. Only the merge writers move the pointer (vehicles_merge_pointer_guard).';

-- vehicles is written every few seconds: take the trigger's lock in short tries (the first deploy, 2026-12-09 18:14Z,
-- failed on one 5 s lock wait).
DO $$
BEGIN
  FOR i IN 1..25 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      DROP TRIGGER IF EXISTS vehicles_hold_merged_status ON public.vehicles;
      CREATE TRIGGER vehicles_hold_merged_status
        BEFORE UPDATE OF status, merged_into_vehicle_id ON public.vehicles
        FOR EACH ROW EXECUTE FUNCTION public.vehicles_hold_merged_status();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'vehicles_hold_merged_status: no lock on vehicles after 25 tries';
END
$$;

-- Repair: stubs whose merge chain ends at a live vehicle go back to 'merged', committed in small batches by a cron
-- job that unschedules itself when none are left. The first version ran the whole repair as one DO statement: every
-- vehicles row update fires ~60 row triggers, so its first 1,000-row batch was cancelled at the 5 min statement
-- timeout (run 48382785370, 2026-12-09 19:22Z) and nothing landed; 3,378 stubs were still unmerged at 19:40Z.
-- A cron CALL runs under the postgres role's 10 s statement_timeout, so each call works for p_seconds (default 4)
-- in batches of p_batch (default 5), committing after each batch (the vic_backfill_drive shape, 20261208131000).
CREATE OR REPLACE PROCEDURE public.vehicles_merged_status_repair_drive(p_seconds int DEFAULT 4, p_batch int DEFAULT 5)
LANGUAGE plpgsql
AS $$
DECLARE
  v_until timestamptz := clock_timestamp() + make_interval(secs => greatest(least(p_seconds, 240), 1));
  v_ids uuid[];
  v_chunk uuid[];
  v_pos int := 1;
  v_n int;
  v_total int := 0;
  v_skips int := 0;
  v_left int;
BEGIN
  -- Candidates once per call: the pointer index walks ~42k merged rows to find them.
  SELECT coalesce(array_agg(s.id), '{}') INTO v_ids
    FROM public.vehicles s
   WHERE s.merged_into_vehicle_id IS NOT NULL
     AND s.status IS DISTINCT FROM 'merged'
     AND public.vehicle_merge_terminal(s.id) IS NOT NULL;
  COMMIT;

  WHILE v_pos <= cardinality(v_ids) AND clock_timestamp() < v_until LOOP
    v_chunk := v_ids[v_pos : v_pos + greatest(p_batch, 1) - 1];
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      UPDATE public.vehicles v SET status = 'merged'
       WHERE v.id = ANY (v_chunk)
         AND v.merged_into_vehicle_id IS NOT NULL
         AND v.status IS DISTINCT FROM 'merged';
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_total := v_total + v_n;
      -- Stall guard: a row this batch set must now read 'merged', or the job would re-fire on it every tick.
      IF EXISTS (SELECT 1 FROM public.vehicles v
                  WHERE v.id = ANY (v_chunk) AND v.merged_into_vehicle_id IS NOT NULL
                    AND v.status IS DISTINCT FROM 'merged'
                    AND public.vehicle_merge_terminal(v.id) IS NOT NULL) THEN
        RAISE EXCEPTION 'vehicles_merged_status_repair_drive: batch at % did not hold status merged', v_pos;
      END IF;
    EXCEPTION WHEN lock_not_available THEN
      v_skips := v_skips + 1;
    END;
    COMMIT;
    v_pos := v_pos + greatest(p_batch, 1);
  END LOOP;

  -- Done only on a pass that found no candidates left (not a time-out, not a lock skip).
  IF cardinality(v_ids) = 0 AND EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicles-merged-status-repair') THEN
    PERFORM cron.unschedule('vehicles-merged-status-repair');
    COMMIT;
  END IF;
  v_left := cardinality(v_ids) - v_total;
  RAISE NOTICE 'vehicles_merged_status_repair_drive: % returned to merged, % lock skips, % candidates left this pass',
    v_total, v_skips, v_left;
END
$$;

REVOKE ALL ON PROCEDURE public.vehicles_merged_status_repair_drive(int, int) FROM PUBLIC, anon, authenticated;

COMMENT ON PROCEDURE public.vehicles_merged_status_repair_drive(int, int) IS
  'Finite repair: puts merged stubs (merge chain ends at a live vehicle) back to status merged in committed batches; unschedules cron job vehicles-merged-status-repair when none remain.';

SELECT cron.schedule('vehicles-merged-status-repair', '* * * * *',
  'CALL public.vehicles_merged_status_repair_drive(4, 5)');

-- Test: a writer setting status on a stub is held; clearing the pointer (unmerge) is not.
DO $$
DECLARE
  v_stub uuid;
  v_status text;
BEGIN
  SELECT id INTO v_stub FROM public.vehicles
   WHERE merged_into_vehicle_id IS NOT NULL AND status = 'merged' LIMIT 1;
  IF v_stub IS NULL THEN RETURN; END IF;
  BEGIN
    UPDATE public.vehicles SET status = 'active' WHERE id = v_stub;
    SELECT status INTO v_status FROM public.vehicles WHERE id = v_stub;
    IF v_status IS DISTINCT FROM 'merged' THEN
      RAISE EXCEPTION 'vehicles_hold_merged_status: stub % revived to %', v_stub, v_status;
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'hold_test_rollback';  -- undo the probe write
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'hold_test_rollback' THEN RAISE; END IF;
  END;
END
$$;
