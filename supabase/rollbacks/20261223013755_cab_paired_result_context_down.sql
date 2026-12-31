-- Remove only the reviewed paired result block. Preserve later changes elsewhere.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  before_body text;
  next_body text;
  previous_acl aclitem[];
  previous_config text[];
  marker constant text := $mark$  relist_head := relist_doc#>'{sections,0}';
$mark$;
  last_line constant text := E'  -- end_cab_paired_result_v1.\n';
  addition text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
  FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prokind='f';
  IF length(definition)-length(replace(definition,before_body,''))<>length(before_body) OR
     length(before_body)-length(replace(before_body,marker,''))<>length(marker)
    THEN RAISE EXCEPTION 'Profile reader has no unique insertion point'; END IF;
  IF strpos(before_body,'-- cab_paired_result_v1.')=0 AND strpos(before_body,last_line)=0 THEN RETURN; END IF;
  addition := substr(before_body,strpos(before_body,marker)+length(marker),
                    strpos(before_body,last_line)+length(last_line)-strpos(before_body,marker)-length(marker));
  IF md5(addition)<>'7cfd897564481a25d48fa83184b6c9a6' OR
     length(before_body)-length(replace(before_body,addition,''))<>length(addition)
  THEN RAISE EXCEPTION 'Paired result reader changed, recheck rollback'; END IF;
  next_body := replace(before_body,addition,'');
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected profile signature change'; END IF;
END
$patch$;
COMMIT;
