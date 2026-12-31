-- Undo 20261231235957: an asking price says "Asking" again whatever became of its ad.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 constant text := $a$  -- end_craigslist_ask_v2.
  -- ad_ask_v1. A plain "Asking" is the car's price only while an ad that states it is up.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head->>'priceLabel' IN ('Asking','Asking · currency unrecorded')
     AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
    relist_change := public.vehicle_ad_ask_claim(p_vehicle_id, relist_head);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_ad_ask_v1.
$a$;
  n1 constant text := $a$  -- end_craigslist_ask_v2.
$a$;
BEGIN
  IF position('ad_ask_v1' IN body) = 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before removing the state of an ask', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$undo$;
DROP FUNCTION IF EXISTS public.vehicle_ad_ask_claim(uuid, jsonb);
DROP FUNCTION IF EXISTS public.vehicle_ask_ads(uuid[]);
COMMIT;
