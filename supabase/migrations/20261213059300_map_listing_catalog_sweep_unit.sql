-- map-listing-catalog: the weekly sweep reads 40 heap blocks a call, not 120, under its own timeouts.
--
-- WHY. map-listing-catalog (every 10 seconds) failed 328 of 8,577 runs in 24 h to 2026-12-13 04:00Z, all cancelled
-- in apply_map_listing_batch at the 10 s default statement_timeout (the command set none), all between 03:00Z and
-- 15:00Z on 2026-12-12: the weekly reconciliation sweep of public.vehicles (map_listing_walk.last_sweep_at
-- 2026-12-12 12:01Z). Outside the sweep the call takes 0.22 s (p50); in it, 120 contiguous heap blocks a call took
-- up to the whole 10 s (p95 of successes 7.1 s), a cancelled call rolled its cursor back and read the same blocks
-- again, and 0.9 h of the fleet's failed time went there.
-- WHAT. 40 blocks a call once the catalog is ready (the first build keeps 500), so a call is about a third of the
-- work and the sweep takes about three times as many 10-second ticks; statement_timeout 9 s (under the 10 s
-- cadence, so a slow call ends before the next starts), lock_timeout 2 s, and the notice prefix.
-- The functions and the schedule are not changed. Reversal: cron.alter_job back to the command in 20261205*.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'map-listing-catalog';
  IF j IS NULL THEN RAISE EXCEPTION 'map-listing-catalog is not scheduled'; END IF;
  PERFORM cron.alter_job(j, command := $cmd$SET client_min_messages = error; SET statement_timeout = '9s'; SET lock_timeout = '2s'; SELECT public.walk_map_listing_catalog(1000, CASE WHEN EXISTS(SELECT FROM public.map_listing_walk WHERE ready_at IS NULL) THEN 500 ELSE 40 END) WHERE EXISTS (SELECT 1 FROM public.map_listing_dirty) OR EXISTS (SELECT 1 FROM public.map_listing_walk w WHERE w.ready_at IS NULL OR w.next_block > 0 OR w.last_sweep_at < now() - interval '7 days' OR w.heap_filenode IS DISTINCT FROM pg_relation_filenode('public.vehicles'));$cmd$);
END
$job$;

COMMIT;
