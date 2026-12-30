-- Undo 20261230231500: a mileage with no mileage_source is not shown again.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  call text := 'ELSE public.vehicle_listing_mileage_claim(p_vehicle_id, v.mileage) END AS claim';
BEGIN
  IF position('vehicle_listing_mileage_claim' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, call)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before undoing the odometer', target;
  END IF;
  EXECUTE replace(body, call, 'ELSE NULL END AS claim');
END
$undo$;
DROP FUNCTION IF EXISTS public.vehicle_listing_mileage_claim(uuid, integer);
COMMIT;
