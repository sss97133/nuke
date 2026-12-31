-- Remove only the reviewed branch, preserving other changes to the underlying read.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $restore$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  old_start constant text := E'\nBEGIN\n  RETURN (\n';
  new_start constant text := E'\nDECLARE\n  relist_doc jsonb;\n  relist_head jsonb;\n  relist_change jsonb;\n  relist_candidate record;\nBEGIN\n  relist_doc := (\n';
  old_end constant text := E'\n  );\nEND;\n';
  before_body text;
  next_body text;
  previous_acl aclitem[];
  previous_config text[];
  pos int;
  addition text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  IF starts_with(before_body,old_start) AND strpos(before_body,'bat_relisted_close_v1')=0 THEN RETURN; END IF;
  pos := strpos(before_body,'  -- bat_relisted_close_v1.');
  IF NOT starts_with(before_body,new_start) OR pos<=length(new_start)
     OR right(before_body,5)<>E'END;\n' OR right(left(before_body,pos-1),6)<>E'\n  );\n'
  THEN RAISE EXCEPTION 'Vehicle profile restore points changed'; END IF;
  addition:=substr(before_body,pos,length(before_body)-pos-4);
  IF encode(sha256(convert_to(addition,'UTF8')),'hex')<>'d19a93333364d59014efe6f47d83a7dfeb1c7a67b8a468d468b8bd531790084b'
  THEN RAISE EXCEPTION 'Review changes inside the relisted auction projection'; END IF;
  next_body := old_start || substr(before_body,length(new_start)+1,pos-1-length(new_start)-6) || old_end;
  IF length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Profile reader has no unique body';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$restore$;
COMMIT;
