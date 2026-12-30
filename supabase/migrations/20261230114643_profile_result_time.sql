-- An accepted sale after a reserve miss has its own verified publication
-- time and Pacific day. When replacing the vehicle clock with that time,
-- keep the price and source but drop the generic sale-date comparison.
-- The result retains both original comments and the earlier high bid.
-- Reverse with supabase/rollbacks/20261230114643_profile_result_time_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $result$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  body text := pg_get_functiondef(target);
  previous text := $old$'price',jsonb_set(relist_head->'price','{source,label}',$old$;
  replacement text := $new$'price',jsonb_set(relist_head->'price' #- '{source,eventDate}','{source,label}',$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef
                 AND provolatile='s' AND 'TimeZone=UTC'=ANY(proconfig)) THEN
    RAISE EXCEPTION 'Unexpected % attributes',target;
  END IF;
  IF fingerprint='0d892be1ca4fa8ec062482076eec5508' THEN RETURN; END IF;
  IF fingerprint<>'425890362318c1f1f0bb8a91eee6bb9d' OR cardinality(string_to_array(body,previous))<>2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the result clock',target;
  END IF;
  EXECUTE replace(body,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '0d892be1ca4fa8ec062482076eec5508' THEN
    RAISE EXCEPTION 'Unexpected % after changing the result clock',target;
  END IF;
END
$result$;
COMMIT;
