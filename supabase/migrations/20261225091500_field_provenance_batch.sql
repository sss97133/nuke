-- get_field_provenance_batch(vehicle, fields): several fields of one car from one read of the car.
--
-- Defect, read 2026-12-25: opening one car page calls get_field_provenance nine times, and each call reads the whole car.
-- Change: a public reader over public.vehicle_field_provenance_read, the one place that says who may see a car, a photo,
--   a reading or a column. It adds no rule of its own. The answer is one object, field name to exactly what
--   get_field_provenance returns for that field (JSON null where it returns null).
-- At most 12 fields, none of them null: a longer list is refused (22023), never cut short.
-- One read means one failure: an error or timeout fails the whole call, so a caller falls back to get_field_provenance,
--   which stays as it is for iPhone builds and open pages.
-- Needs 20261225071500. Undo this one first: supabase/rollbacks/20261225091500_field_provenance_batch_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.vehicle_field_provenance_read(uuid,text[],boolean)'))
     IS DISTINCT FROM 'ac7a39b6777acb5eeda9b2190488ef67' THEN
    RAISE EXCEPTION 'vehicle_field_provenance_read is not the definition this reader was written over';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.get_field_provenance_batch(uuid,text[])')) <> 'b00c50c75e67f34f3ac77e60e681ef01' THEN
    RAISE EXCEPTION 'get_field_provenance_batch exists with another definition';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_field_provenance_batch(p_vehicle_id uuid, p_fields text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  IF p_fields IS NULL OR cardinality(p_fields) > 12 OR array_position(p_fields, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'At most 12 fields, none of them null' USING ERRCODE = '22023';
  END IF;
  -- Every rule (who may see the car, the photo, the reading, the column) is in vehicle_field_provenance_read.
  RETURN (SELECT coalesce(jsonb_object_agg(r.field, r.provenance), '{}')
          FROM public.vehicle_field_provenance_read(p_vehicle_id, p_fields, true) r);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_field_provenance_batch(uuid, text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_field_provenance_batch(uuid, text[]) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.get_field_provenance_batch(uuid, text[]) IS
'Up to 12 fields of one car from one read: an object of field name to what get_field_provenance returns for that field. Fails as a whole; callers fall back to get_field_provenance.';

NOTIFY pgrst, 'reload schema';
COMMIT;
