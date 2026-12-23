-- Restore the previous BaT relist lookup before removing the supporting index.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  prior_columns constant text := $anchor$      SELECT q.request_id,e.id appearance,e.vehicle_id car,e.source_url url,e.source_url||'/' slash_url,e.ended_at,$anchor$;
  next_columns constant text := $anchor$      SELECT q.request_id,e.id appearance,e.vehicle_id car,e.source_url url,e.ended_at,$anchor$;
  prior_check constant text := $section$        -- The bound URL is already a bare, lowercase BaT listing. An
        -- unqualified slug expression cannot drive the index for this viewer.
        -- Check both ordinary spellings by URL and apply the original slug
        -- comparison to every remaining BaT form, under the same row policy.
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.source_platform='bat' AND s.id<>b.appearance AND s.source_url=b.url)
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.source_platform='bat' AND s.id<>b.appearance AND s.source_url=b.slash_url)
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.source_platform='bat' AND s.id<>b.appearance
             AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$section$;
  next_check constant text := $section$        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.source_platform='bat' AND s.id<>b.appearance
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$section$;
  expected constant text := '0c04f5ac9b9b0147e4850c5c085ec9e10fe86b76f5ec133fa8f9be6eea0ea5f2';
  installed constant text := '2e5f26a6fb67572e7e0a61b149f892a1d115466c89aff6605e449aae49451300';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  signature text;
BEGIN
  IF to_regclass('public.idx_vehicle_events_bat_url_variants') IS NOT NULL AND
     NOT EXISTS (SELECT FROM pg_index i
      WHERE i.indexrelid=to_regclass('public.idx_vehicle_events_bat_url_variants') AND i.indrelid='public.vehicle_events'::regclass
        AND NOT i.indisunique AND i.indnkeyatts=1 AND i.indnatts=1
        AND pg_get_indexdef(i.indexrelid,1,true)='id'
        AND (SELECT relam FROM pg_class WHERE oid=i.indexrelid)=(SELECT oid FROM pg_am WHERE amname='btree')
        AND pg_get_expr(i.indpred,i.indrelid)=$where$((source_platform = 'bat'::text) AND ((source_url COLLATE "C") !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'::text))$where$) THEN
    RAISE EXCEPTION 'Refusing to remove a different BaT index';
  END IF;
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  IF pos=0 OR strpos(before_body,'-- bat_after_reserve_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before changing the relist check';
  END IF;
  -- Match the complete BaT branch before editing only the relist lookup.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=left(before_body,pos-1)||
    replace(replace(substr(before_body,pos),prior_columns,next_columns),prior_check,next_check);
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

-- Keep the deploy session ceiling. Concurrent index removal can wait for old snapshots.
SET lock_timeout='90s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_bat_url_variants;
RESET lock_timeout;
