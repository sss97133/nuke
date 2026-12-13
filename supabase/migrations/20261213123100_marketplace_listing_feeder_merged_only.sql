-- marketplace-listing-dangling-enqueue: stop feeding listings on a missing vehicle; keep feeding listings on a
-- merged vehicle.
--
-- WHY (prod, 2026-12-13 10:05Z-12:27Z, marketplace_listing_vehicle_log). Of 359 listings on a missing vehicle the
-- resolver cleared since the feed resumed at 50 per run: 313 became a new vehicle, 37 matched an existing one,
-- 19 were skipped for no identity. Creates are 87%; the rule for this feed was to stop it above half. The listings
-- are from February-March 2026 and their vehicles were deleted outside any recorded path, so for most of them no
-- holder exists to match. Over the same window 158 listings on a merged vehicle were re-pointed (followed_merge,
-- no create), and the resolver had 0 failed runs in 21 since 10:44Z.
-- WHAT. The job's command passes 0 for the missing-vehicle feed and 70 for the merged-vehicle feed (the resolver
-- takes at most 72 per 15 minutes). Whether the remaining 3,680 listings on a missing vehicle should mint vehicles
-- is a decision, not a job setting; this leaves them as they are.
-- Reversal: cron.alter_job(<jobid>, command := ... marketplace_listing_dangling_enqueue(50, 20) ...).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'marketplace-listing-dangling-enqueue';
  IF j IS NULL THEN RAISE EXCEPTION 'marketplace-listing-dangling-enqueue is not scheduled'; END IF;
  PERFORM cron.alter_job(j,
    command := $cmd$SET client_min_messages = error; SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.marketplace_listing_dangling_enqueue(0, 70) WHERE NOT public.auction_close_yield('marketplace-listing-dangling-enqueue');$cmd$);
END
$job$;

COMMIT;
