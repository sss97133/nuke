-- Most BaT lots use a bare URL or one trailing slash. Check those by
-- idx_auction_events_source_url. A partial index holds just the IDs of
-- exceptions, so the original slug check can still cover every other form.
-- A long variant URL never has to fit in a new btree entry.
-- Run via psql outside a transaction. The concurrent build reads the table
-- twice. Avoid closing windows and use a single maintenance worker.
-- Keep the deploy session ceiling. The build can wait for old snapshots.
SET lock_timeout='90s';
SET max_parallel_maintenance_workers=0;
SET maintenance_work_mem='16MB';

DO $preflight$
DECLARE
  target regclass:=to_regclass('public.idx_auction_events_bat_url_variants');
  ready boolean;
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  body text;
BEGIN
  -- Avoid building anything if another change has superseded this read.
  SELECT prosrc INTO STRICT body FROM pg_proc
    WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure AND NOT prosecdef AND provolatile='s';
  IF strpos(body,first_line)=0 OR encode(sha256(convert_to(substr(body,strpos(body,first_line)),'UTF8')),'hex')
    NOT IN ('70ae0444bfe290504146ad71218ec9396d57a43fbcd62f3354d5aa28a33b9bf7',
            '765aa6d80dfab39471b1beeb6f2daaf84f651a90584b62db7cf5d8a63315a8ed') THEN
    RAISE EXCEPTION 'Recheck the installed BaT profile before building the index';
  END IF;
  IF target IS NOT NULL THEN
    SELECT i.indisvalid INTO STRICT ready FROM pg_index i
      WHERE i.indexrelid=to_regclass('public.idx_auction_events_bat_url_variants') AND i.indrelid='public.auction_events'::regclass
        AND NOT i.indisunique AND i.indnkeyatts=1 AND i.indnatts=1
        AND pg_get_indexdef(i.indexrelid,1,true)='id'
        AND (SELECT relam FROM pg_class WHERE oid=i.indexrelid)=(SELECT oid FROM pg_am WHERE amname='btree')
        AND pg_get_expr(i.indpred,i.indrelid)=$where$(((source_url COLLATE "C") !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'::text) AND ("substring"(source_url, 'bringatrailer\.com/listing/([^/?#]+)'::text) IS NOT NULL))$where$;
    IF ready THEN RETURN; END IF;
  END IF;
  IF EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid='public.auction_events'::regclass) THEN
    RAISE EXCEPTION 'A auction_events index is being built';
  END IF;
  IF EXISTS (SELECT FROM public.monitored_auctions m WHERE m.is_live
        AND ((m.auction_end_time>now()-interval '15 minutes' AND m.auction_end_time<=now()+interval '30 minutes')
          OR (m.is_in_soft_close AND m.auction_end_time>now()-interval '60 minutes'))) THEN
    RAISE EXCEPTION 'Build the BaT URL index outside the closing window';
  END IF;
  IF (SELECT count(*) FROM pg_stat_activity WHERE pid<>pg_backend_pid() AND state='active'
        AND query ILIKE '%auction_events%')>2
     OR EXISTS (SELECT FROM pg_stat_activity WHERE pid<>pg_backend_pid() AND state='active'
        AND query ~* '^\s*UPDATE\s' AND xact_start < now()-interval '10 seconds') THEN
    RAISE EXCEPTION 'Wait for concurrent work before building the BaT URL index';
  END IF;
END
$preflight$;

-- Retry only our own invalid build. A valid index is left in place.
SELECT format('DROP INDEX CONCURRENTLY %s',i.indexrelid::regclass)
  FROM pg_index i
  WHERE i.indexrelid=to_regclass('public.idx_auction_events_bat_url_variants')
    AND i.indrelid='public.auction_events'::regclass AND NOT i.indisvalid
    AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid=i.indrelid)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_bat_url_variants
  ON public.auction_events (id)
  WHERE source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
    AND substring(source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL;

RESET max_parallel_maintenance_workers;
RESET maintenance_work_mem;
RESET lock_timeout;

-- Bound the BaT lot checks for direct, sale-after-reserve and relisted results.
-- Keep the existing auction, witness and duplicate checks, invoker and grants.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  prior_direct constant text := $part$        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_direct constant text := $part$        -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.slash_url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
             AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
             AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  prior_accepted constant text := $part$          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
               AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                  =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_accepted constant text := $part$          -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.url)
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction AND s.source_url=d.slash_url)
          AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
               AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
               AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
               AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                  =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  prior_repeated constant text := $part$        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  next_repeated constant text := $part$        -- Use the two ordinary URL spellings and the small set of remaining lot URLs.
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.slash_url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction
             AND s.source_url COLLATE "C" !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
             AND substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)') IS NOT NULL
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))$part$;
  expected constant text := '70ae0444bfe290504146ad71218ec9396d57a43fbcd62f3354d5aa28a33b9bf7';
  installed constant text := '765aa6d80dfab39471b1beeb6f2daaf84f651a90584b62db7cf5d8a63315a8ed';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  signature text;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index i
      WHERE i.indexrelid=to_regclass('public.idx_auction_events_bat_url_variants') AND i.indrelid='public.auction_events'::regclass
        AND NOT i.indisunique AND i.indnkeyatts=1 AND i.indnatts=1
        AND pg_get_indexdef(i.indexrelid,1,true)='id'
        AND (SELECT relam FROM pg_class WHERE oid=i.indexrelid)=(SELECT oid FROM pg_am WHERE amname='btree')
        AND pg_get_expr(i.indpred,i.indrelid)=$where$(((source_url COLLATE "C") !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'::text) AND ("substring"(source_url, 'bringatrailer\.com/listing/([^/?#]+)'::text) IS NOT NULL))$where$ AND i.indisvalid AND i.indisready) THEN
    RAISE EXCEPTION 'The BaT URL index is missing or invalid';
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
