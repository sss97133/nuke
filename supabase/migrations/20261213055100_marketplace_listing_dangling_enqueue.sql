-- Dangling marketplace_listings.vehicle_id: the listings the landers log as skipped_missing_vehicle are queued
-- for the resolver, a few hundred at a time.
--
-- WHY. A listing whose vehicle_id names no vehicle row (deleted or merged away) is retained by the landers with the
-- edge unresolved and one marketplace_listing_event_log row, action 'skipped_missing_vehicle' (5,295 rows from
-- 2026-12-01; listing_obs_backfill_fb logs the rest as its cursor walks, 20261213030445). Nothing queues them:
-- the enqueue trigger on marketplace_listings fires only for a listing with no vehicle_id. Counted on prod
-- 2026-12-13: 4,741 of the 5,295 logged listings still carry a vehicle_id with no vehicle row.
-- resolve_marketplace_listing_vehicle (20261213043300) already knows what to do with one: follow
-- vehicle_merge_terminal, else log cleared_missing_vehicle, clear the id and resolve it.
-- WHAT. marketplace_listing_dangling_enqueue(p_limit): logged listings that are still dangling and not queued go
-- into marketplace_listing_vehicle_queue, at most p_limit a call and only while the queue is short (under 100), so
-- new listings are not held behind the backlog. A job every 15 minutes. The count that remains is the log rows
-- whose listing still dangles; the count resolved is marketplace_listing_vehicle_log actions followed_merge and
-- cleared_missing_vehicle. When it reaches zero, marketplace_listings_vehicle_id_fkey can be validated.
-- Touches: one index on marketplace_listing_event_log (129k rows, 41 MB), one function, one cron job. No listing,
-- vehicle or log row is changed here. Reversal: cron.unschedule the job; DROP FUNCTION; DROP INDEX.

BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE INDEX IF NOT EXISTS marketplace_listing_event_log_missing_vehicle
  ON public.marketplace_listing_event_log (listing_id) WHERE action = 'skipped_missing_vehicle';

CREATE OR REPLACE FUNCTION public.marketplace_listing_dangling_enqueue(p_limit integer DEFAULT 300)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public, pg_temp AS $fn$
DECLARE v_queued int; v_n int := 0;
BEGIN
  SELECT count(*) INTO v_queued FROM public.marketplace_listing_vehicle_queue;
  IF v_queued < 100 THEN
    WITH pick AS (
      SELECT DISTINCT m.id
        FROM public.marketplace_listing_event_log l
        JOIN public.marketplace_listings m ON m.id = l.listing_id
       WHERE l.action = 'skipped_missing_vehicle'
         AND m.vehicle_id IS NOT NULL
         AND NOT EXISTS (SELECT FROM public.vehicles v WHERE v.id = m.vehicle_id)
         AND NOT EXISTS (SELECT FROM public.marketplace_listing_vehicle_queue q WHERE q.listing_id = m.id)
       LIMIT greatest(1, least(coalesce(p_limit, 300), 1000))
    ), ins AS (
      INSERT INTO public.marketplace_listing_vehicle_queue (listing_id)
      SELECT id FROM pick ON CONFLICT (listing_id) DO NOTHING RETURNING 1
    )
    SELECT count(*) INTO v_n FROM ins;
  END IF;
  RETURN jsonb_build_object('queued_before', v_queued, 'enqueued', v_n);
END
$fn$;

REVOKE ALL ON FUNCTION public.marketplace_listing_dangling_enqueue(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_listing_dangling_enqueue(integer) TO service_role;

COMMENT ON FUNCTION public.marketplace_listing_dangling_enqueue(integer) IS
  'Queues listings logged skipped_missing_vehicle whose vehicle_id still names no vehicle, for '
  'resolve_marketplace_listing_vehicle; at most p_limit a call, only while the queue is under 100. 20261213055100.';

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'marketplace-listing-dangling-enqueue';
  PERFORM cron.schedule('marketplace-listing-dangling-enqueue', '8-59/15 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.marketplace_listing_dangling_enqueue(300) WHERE NOT public.auction_close_yield('marketplace-listing-dangling-enqueue');$cmd$);
END
$job$;

COMMIT;
