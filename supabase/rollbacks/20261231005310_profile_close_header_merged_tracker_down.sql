-- Undo 20261231005310: the close header again needs the lot's watcher record to be separate and active.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$        AND v.is_public AND t.is_public AND v.deleted_at IS NULL AND t.deleted_at IS NULL
        AND v.status IN ('active','discovered') AND t.status='active'
        AND v.merged_into_vehicle_id IS NULL AND t.merged_into_vehicle_id IS NULL
$a$;
  n1 constant text := $a$        AND v.is_public AND t.is_public AND v.deleted_at IS NULL
        AND v.status IN ('active','discovered') AND v.merged_into_vehicle_id IS NULL
        -- merged_tracker_v1. The watcher is still its own record, or was merged into this car after the lot closed.
        AND CASE WHEN (t.status='active' AND t.deleted_at IS NULL AND t.merged_into_vehicle_id IS NULL)
              OR (t.status='merged' AND t.merged_into_vehicle_id=v.id AND t.deleted_at>=e.ended_at)
            THEN true ELSE false END
$a$;
BEGIN
  IF position('merged_tracker_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, n1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before removing the merged watcher', target;
  END IF;
  EXECUTE replace(body, n1, o1);
END
$undo$;
COMMIT;
