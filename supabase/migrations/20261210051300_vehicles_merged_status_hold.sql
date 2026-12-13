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

-- Repair and test moved to 20261210061100 (a scheduled batch job): the one-statement repair here hit the 5 min
-- statement timeout on the 19:17Z dispatch after the trigger above was created.
