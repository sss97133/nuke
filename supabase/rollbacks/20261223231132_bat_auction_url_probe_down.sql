-- Restore the earlier lot lookup before removing the supporting index.
-- Keep the existing auction, witness and duplicate checks, invoker and grants.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  prior_direct constant text := $part$        -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.slash_url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
             AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
             AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_direct constant text := $part$        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  prior_accepted constant text := $part$          -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.url)
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.slash_url)
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
               AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
               AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
               AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                  =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_accepted constant text := $part$          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
               AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                  =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  prior_repeated constant text := $part$        -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.slash_url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction
             AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
             AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_repeated constant text := $part$        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  expected constant text := '765aa6d80dfab39471b1beeb6f2daaf84f651a90584b62db7cf5d8a63315a8ed';
  installed constant text := '70ae0444bfe290504146ad71218ec9396d57a43fbcd62f3354d5aa28a33b9bf7';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  signature text;
BEGIN
  IF to_regclass('public.idx_auction_events_bat_url_variants') IS NOT NULL AND NOT EXISTS (SELECT FROM pg_index i
      WHERE i.indexrelid=to_regclass('public.idx_auction_events_bat_url_variants') AND i.indrelid='public.auction_events'::regclass
        AND NOT i.indisunique AND i.indnkeyatts=1 AND i.indnatts=1
        AND pg_get_indexdef(i.indexrelid,1,true)='id'
        AND (SELECT relam FROM pg_class WHERE oid=i.indexrelid)=(SELECT oid FROM pg_am WHERE amname='btree')
        AND pg_get_expr(i.indpred,i.indrelid)=$where$(((source_url COLLATE "C") !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'::text) AND ("substring"(source_url, 'bringatrailer\.com/listing/([^/?#]+)'::text) IS NOT NULL))$where$) THEN
    RAISE EXCEPTION 'Check the definition of idx_auction_events_bat_url_variants before removal';
  END IF;
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  IF pos=0 OR strpos(before_body,'-- bat_after_reserve_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before changing the auction URL checks';
  END IF;
  -- Match the complete BaT branch before editing only the auction URL checks.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=substr(before_body,pos);
  next_body:=replace(next_body,prior_direct,next_direct);
  next_body:=replace(next_body,prior_accepted,next_accepted);
  next_body:=replace(next_body,prior_repeated,next_repeated);
  next_body:=left(before_body,pos-1)||next_body;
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
DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_url_variants;
RESET lock_timeout;
