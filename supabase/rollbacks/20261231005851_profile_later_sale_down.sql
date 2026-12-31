-- Undo 20261231005851: the profile header no longer looks for a later sold lot of a car whose own row says "not sold".
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  -- end_live_lot_v1.
  -- later_sale_v1. A lot sold after the one that found no buyer beats its bid, or a blank.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
       OR relist_head->>'priceLabel' LIKE 'High bid%' AND relist_head#>'{price,reported_agreement}' IS NULL
         AND relist_head#>'{price,qualification}' IS NULL) THEN
    relist_change := public.vehicle_recorded_sale_claim(p_vehicle_id);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_later_sale_v1.
  -- active_relist_v1.$a$;
  n1 text := $a$  -- end_live_lot_v1.
  -- active_relist_v1.$a$;
BEGIN
  IF position('later_sale_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before removing the later sale', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$undo$;
-- Their readings stay.
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key IN ('later-sale-rule-holds', 'later-sale-examples-current') AND closed_at IS NULL;
DROP FUNCTION IF EXISTS public.vehicle_recorded_sale_claim(uuid);
-- Search cards call this one too; without it they keep the unsold lot's word.
DROP FUNCTION IF EXISTS public.vehicle_later_sales(uuid[]);
COMMIT;
