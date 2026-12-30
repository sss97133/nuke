-- Undo 20261230235741: the profile header no longer looks for an open lot of a car sold or passed earlier.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  relist_head := relist_doc#>'{sections,0}';
  -- active_relist_v1.$a$;
  n1 text := $a$  relist_head := relist_doc#>'{sections,0}';
  -- live_lot_v1. An open lot of this car leads, whatever its earlier lot came to.
  -- Never replace a typed header, a stated listing or a qualified price.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
    relist_change := public.vehicle_live_lot_claim(p_vehicle_id);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_live_lot_v1.
  -- active_relist_v1.$a$;
BEGIN
  IF position('live_lot_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, n1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before removing the live lot', target;
  END IF;
  EXECUTE replace(body, n1, o1);
END
$undo$;
DROP FUNCTION IF EXISTS public.vehicle_live_lot_claim(uuid);
COMMIT;
