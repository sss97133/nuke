CREATE OR REPLACE FUNCTION public.firecrawl_io_gate()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object('open', (io <= 3 AND lw = 0 AND slow = 0), 'io_waiters', io, 'lock_waiters', lw, 'slow_rest_queries', slow)
  FROM (SELECT count(*) FILTER (WHERE backend_type = 'client backend' AND state = 'active' AND wait_event_type = 'IO'
                                  AND wait_event = 'DataFileRead' AND pid <> pg_backend_pid()) io,
               count(*) FILTER (WHERE wait_event_type = 'Lock') lw,
               count(*) FILTER (WHERE usename = 'authenticator' AND state = 'active' AND now() - query_start > interval '2 seconds') slow
          FROM pg_stat_activity) s
$function$
