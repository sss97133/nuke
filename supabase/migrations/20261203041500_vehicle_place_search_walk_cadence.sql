-- vehicle-place-search-walk (20261203024000) at 10,000 vehicles every 5 minutes fails under the current read load.
-- Measured 2026-12-03 03:20Z-03:35Z: the job failed 2 of 2 runs that held the cursor, each at its 55 s budget.
-- Service-role calls of walk_vehicle_place_search took 14 s per 10,000 vehicles at 03:10Z, then 50-60 s per 8,000 at
-- 03:30Z, while active backends waited on IO:DataFileRead. Over the same window 20261203021500 slowed four other folds
-- for the same reason.
-- New listing location rows reach the fold by trigger (trg_fold_vehicle_place_search). The walk only catches what the
-- trigger cannot see: rows that landed before it existed, and changes to the vehicle (visibility, identity words). The
-- reader re-checks visibility on every page it returns. The first pass is driven by bounded service-role calls; this
-- job keeps later passes going at 4,000 vehicles every 15 minutes (16,000 an hour), under a third of the time budget
-- at the slowest measured rate.
-- Tables touched: cron.job (one row rescheduled by name).
DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.schedule('vehicle-place-search-walk', '4-59/15 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.walk_vehicle_place_search(4000);$job$);
  END IF;
END $cron$;
