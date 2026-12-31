-- vehicle_profile_read: a relisted Bring a Trailer car keeps its close header after its watcher record is merged into it.
--
-- WHY. sync-live-auctions opens a second vehicles row for each lot, without a VIN, and the lot's monitor stays on it. The
-- close header binds the car, the lot and the close receipt through that row (monitor_vehicle_id) and required it to be
-- a separate, active record. merge_into_primary sets status, merged_into_vehicle_id and deleted_at on it and leaves the
-- rest, so the header was lost on merge. A merged public row stays readable to anon (vehicle_publicly_readable).
-- FIX. The watcher may also be a record merged into this same car, if the merge came after the lot closed. Every other
-- test on the watcher, the lot, the receipt and the bid counts stays, so the header is the same before and after.
--   A record merged into another car, merged before the close, or private does not count. The merged record's own id
--   still returns the ordinary header: relist_candidate is unchanged, and clients follow merged_into_vehicle_id.
-- CASE, not a bare OR: 20261225011700 measured 1.3 s of planning for one in this function.
-- Contract: supabase/sql/test_profile_close_header_merged_tracker.sql
-- Undo: supabase/rollbacks/20261231005310_profile_close_header_merged_tracker_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

DO $patch$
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
  IF position('merged_tracker_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before accepting a merged watcher', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
