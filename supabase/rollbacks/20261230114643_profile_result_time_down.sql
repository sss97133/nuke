-- Restore the preceding price projection. No changes to saved observations.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $result$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  body text := pg_get_functiondef(target);
  previous text := $old$'price',jsonb_set(relist_head->'price' #- '{source,eventDate}','{source,label}',$old$;
  replacement text := $new$'price',jsonb_set(relist_head->'price','{source,label}',$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef
                 AND provolatile='s' AND 'TimeZone=UTC'=ANY(proconfig)) THEN
    RAISE EXCEPTION 'Unexpected % attributes',target;
  END IF;
  IF fingerprint='425890362318c1f1f0bb8a91eee6bb9d' THEN RETURN; END IF;
  IF fingerprint<>'0d892be1ca4fa8ec062482076eec5508' OR cardinality(string_to_array(body,previous))<>2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the result clock',target;
  END IF;
  EXECUTE replace(body,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '425890362318c1f1f0bb8a91eee6bb9d' THEN
    RAISE EXCEPTION 'Unexpected % after changing the result clock',target;
  END IF;
END
$result$;
COMMIT;
