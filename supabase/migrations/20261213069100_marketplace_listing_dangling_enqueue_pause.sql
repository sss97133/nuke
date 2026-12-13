-- marketplace-listing-dangling-enqueue: paused until the resolver commits per listing and the deletions are explained.
--
-- WHY. The job (20261213055100) started 2026-12-13 05:23Z. Measured to 06:02Z:
--   marketplace_listing_vehicle_log since 05:20Z: cleared_missing_vehicle 220, followed_merge 0, created_vehicle
--   rising one for one: every dangling listing so far became a NEW vehicle. On that path the 4,741 logged listings
--   become about 4,700 new vehicles. The old ids are in no vehicle_dedup_decisions, vehicle_merge_proposals or
--   merge_deleted_rows row (60 sampled): why those vehicles were removed (listings first seen 2026-02/03) is not
--   recorded, so neither is whether they should come back.
--   resolve-marketplace-listing-vehicle: 5 of 5 runs succeeded before the feed, 7 of 11 failed after it, cancelled
--   inside one listing's vehicle create (vehicle_images count trigger, vehicles quality UPDATE) with 16-20 sessions
--   waiting on IO:DataFileRead; a cancelled call rolls back its listings and their attempt counts.
-- WHAT. The job is set inactive. The function, the index, the queue and the 220 listings already resolved are not
-- touched; listings still in the queue drain as before. Nothing is deleted.
-- To resume: SELECT cron.alter_job(jobid, active := true) FROM cron.job WHERE jobname = 'marketplace-listing-dangling-enqueue';

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'marketplace-listing-dangling-enqueue';
  IF j IS NOT NULL THEN PERFORM cron.alter_job(j, active := false); END IF;
END
$job$;

COMMIT;
