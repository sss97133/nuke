-- Remove only the two-stage BaT result from the viewer-scoped profile read.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  after_arm constant text := $anchor$  END IF;

  -- Locate a public tracker or the matching dated auction before preparing$anchor$;
  start_pair constant text := E'\n    -- bat_after_reserve_v1.';
  expected constant text := '2e5f26a6fb67572e7e0a61b149f892a1d115466c89aff6605e449aae49451300';
  installed constant text := '5c1bdde355f6cd4027a180d6aef48c1a8ca6e5044a495cce1c067cdf7bc45f46';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  arm_end int;
  signature text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  arm_end := strpos(before_body,after_arm);
  IF pos=0 OR arm_end<=pos OR strpos(before_body,'-- bat_direct_terminal_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before editing later acceptances';
  END IF;
  -- Match the complete branch, including all the unchanged relisting checks.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  IF strpos(before_body,start_pair)<=pos OR strpos(before_body,start_pair)>=arm_end THEN
    RAISE EXCEPTION 'Missing BaT after-reserve block';
  END IF;
  next_body:=left(before_body,strpos(before_body,start_pair)-1)||substr(before_body,arm_end);
  IF encode(sha256(convert_to(substr(next_body,pos),'UTF8')),'hex')<>installed THEN
    RAISE EXCEPTION 'Unexpected change to the BaT header';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
