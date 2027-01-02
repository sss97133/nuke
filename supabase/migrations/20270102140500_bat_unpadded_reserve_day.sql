-- BaT native reserve messages use M/D/YY as well as MM/DD/YY. Preserve every existing evidence gate.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  body_prev text;
  body_next text;
  acl_prev aclitem[];
  config_prev text[];
  a0 constant text := $a0$c.msg->>'content'='Reserve not met on '||to_char(c.sale_date,'MM/DD/YY')||
            ' at USD $'||to_char((p.bid::text)::numeric,'FM999,999,999,990')$a0$;
  b0 constant text := $b0$c.msg->>'content' IN (
            'Reserve not met on '||to_char(c.sale_date,'MM/DD/YY')||' at USD $'||to_char((p.bid::text)::numeric,'FM999,999,999,990'),
            'Reserve not met on '||to_char(c.sale_date,'FMMM/FMDD/YY')||' at USD $'||to_char((p.bid::text)::numeric,'FM999,999,999,990'))$b0$;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT body_prev,acl_prev,config_prev
    FROM pg_proc WHERE oid=target AND prosecdef IS FALSE AND provolatile='s' AND prorettype='jsonb'::regtype;
  IF strpos(body_prev,'-- bat_after_reserve_v1.')=0 THEN RAISE EXCEPTION 'Missing expected reader branch'; END IF;
  body_next:=body_prev;
  IF strpos(body_next, a0)=0 THEN
    IF strpos(body_next,b0)=0 THEN RAISE EXCEPTION 'Missing 0 anchor for vehicle_profile_read(uuid)'; END IF;
  ELSE
    IF length(body_next)-length(replace(body_next,a0,''))<>length(a0) THEN RAISE EXCEPTION 'Ambiguous 0 anchor for vehicle_profile_read(uuid)'; END IF;
    body_next:=replace(body_next,a0,b0);
  END IF;
  IF body_next=body_prev THEN RETURN; END IF;
  IF length(definition)-length(replace(definition,body_prev,''))<>length(body_prev) THEN RAISE EXCEPTION 'Unexpected function definition'; END IF;
  EXECUTE replace(definition,body_prev,body_next);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef IS FALSE AND provolatile='s'
      AND proacl IS NOT DISTINCT FROM acl_prev AND proconfig IS NOT DISTINCT FROM config_prev AND prosrc=body_next) THEN
    RAISE EXCEPTION 'Unexpected reader contract change';
  END IF;
END $patch$;
COMMIT;
