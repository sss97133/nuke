-- A merged-away vehicle keeps status 'merged' whichever writer touches it.
--
-- Measured 2026-12-09 (read-only, service role): 3,380 vehicles carried merged_into_vehicle_id with a status other than
-- 'merged' (3,065 active, 232 discovered, 67 pending, 8 inactive, 5 archived, 3 duplicate); 3,379 of them point at a
-- live primary. Extractors re-landing a lot found the stub by its old URL or VIN and wrote status 'active' back over the
-- merge: 194 Bonhams stubs were re-landed in December alone (extract-bonhams, the vehicle payload's status: "active").
--
-- Fix: a BEFORE UPDATE trigger holds status at 'merged' while the merge pointer is set and unchanged. The merge writers
-- set the pointer and the status together; unmerge_vehicle clears the pointer, so both pass untouched. Existing stubs
-- are put back to 'merged' in 1,000-row batches. Rollback: drop the trigger and function (the status repair is the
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

-- The trigger DDL needs SHARE ROW EXCLUSIVE on vehicles, which pg_cron drains holding ROW EXCLUSIVE for up to 90 s
-- block: one 5 s wait lost twice (deploy run 48370974532, 18:14Z and 18:32Z). Retry in short waits until a gap opens;
-- each try is its own subtransaction, so a lost try leaves nothing behind.
DO $$
DECLARE
  i int;
BEGIN
  FOR i IN 1..30 LOOP
    BEGIN
      DROP TRIGGER IF EXISTS vehicles_hold_merged_status ON public.vehicles;
      CREATE TRIGGER vehicles_hold_merged_status
        BEFORE UPDATE OF status, merged_into_vehicle_id ON public.vehicles
        FOR EACH ROW EXECUTE FUNCTION public.vehicles_hold_merged_status();
      RAISE NOTICE 'vehicles_hold_merged_status: trigger installed on try %', i;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(3);
    END;
  END LOOP;
  RAISE EXCEPTION 'vehicles_hold_merged_status: no lock on vehicles after 30 tries';
END
$$;

-- Repair: stubs whose merge chain ends at a live vehicle go back to 'merged'.
DO $$
DECLARE
  n int;
  total int := 0;
BEGIN
  LOOP
    UPDATE public.vehicles v SET status = 'merged'
     WHERE v.id IN (
       SELECT s.id FROM public.vehicles s
        WHERE s.merged_into_vehicle_id IS NOT NULL
          AND s.status IS DISTINCT FROM 'merged'
          AND public.vehicle_merge_terminal(s.id) IS NOT NULL
        LIMIT 1000
        FOR UPDATE OF s SKIP LOCKED);
    GET DIAGNOSTICS n = ROW_COUNT;
    total := total + n;
    EXIT WHEN n = 0;
    PERFORM pg_sleep(0.1);
  END LOOP;
  RAISE NOTICE 'vehicles_hold_merged_status: % stubs returned to merged', total;
END
$$;

-- Test: a writer setting status on a stub is held; clearing the pointer (unmerge) is not.
DO $$
DECLARE
  v_stub uuid;
  v_status text;
BEGIN
  SELECT id INTO v_stub FROM public.vehicles
   WHERE merged_into_vehicle_id IS NOT NULL AND status = 'merged' LIMIT 1 FOR UPDATE SKIP LOCKED;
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
