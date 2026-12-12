-- firecrawl_io_gate was closed by any single PostgREST call running over 2 s, any lock waiter anywhere, or more
-- than 3 backends in DataFileRead. On this database there is almost always one long REST call in flight
-- (record_asset_lots, a schema-cache reload, an MCP query), so the gate sampled closed 8 of 8 times on
-- 2026-12-09 and every extractor that checks it (Broad Arrow 586/599, eBay bulk, poll-listing-feeds cards)
-- stalled. Thresholds are now params (firecrawl_params) with defaults that still close under real pressure:
--   io_gate_max_io_waiters 8, io_gate_max_lock_waiters 4, io_gate_slow_secs 15, io_gate_max_slow 3,
--   plus a hard close when active client backends exceed io_gate_max_active (60).
-- Revert: restore the previous body (kept verbatim in docs/cron-untangle-2026-12-09/firecrawl_io_gate.before.sql).
CREATE OR REPLACE FUNCTION public.firecrawl_io_gate()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object(
           'open', (io <= public.firecrawl_param('io_gate_max_io_waiters', 8)
                    AND lw <= public.firecrawl_param('io_gate_max_lock_waiters', 4)
                    AND slow <= public.firecrawl_param('io_gate_max_slow', 3)
                    AND act <= public.firecrawl_param('io_gate_max_active', 60)),
           'io_waiters', io, 'lock_waiters', lw, 'slow_rest_queries', slow, 'active_backends', act)
  FROM (SELECT count(*) FILTER (WHERE backend_type = 'client backend' AND state = 'active' AND wait_event_type = 'IO'
                                  AND wait_event = 'DataFileRead' AND pid <> pg_backend_pid()) io,
               count(*) FILTER (WHERE wait_event_type = 'Lock') lw,
               count(*) FILTER (WHERE usename = 'authenticator' AND state = 'active'
                                  AND now() - query_start > make_interval(secs => public.firecrawl_param('io_gate_slow_secs', 15)::double precision)) slow,
               count(*) FILTER (WHERE backend_type = 'client backend' AND state = 'active' AND pid <> pg_backend_pid()) act
          FROM pg_stat_activity) s
$function$;
REVOKE ALL ON FUNCTION public.firecrawl_io_gate() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.firecrawl_io_gate() TO service_role;
