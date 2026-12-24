SET statement_timeout = '30min';
SET lock_timeout = '10min';
SET maintenance_work_mem = '256MB';
-- idx_vehicle_observations_photo_address: find the readings of one of our stored photos by the photo's address.
--
-- WHY. A photo script asks GET /vehicle_observations?source_url=eq.<photo address> with no vehicle_id. No index leads
-- with source_url, so each call scans the 16 GB heap until the 60 s limit. edge_logs, 24 h to 2026-12-24 22:50Z:
-- 31 calls, 31 failed, 1,864 s, one after another, while other queries waited on DataFileRead.
--
-- WHAT. Only rows whose source_url is a photo in our own bucket: 17 of 3,915 sampled rows (about 0.4% of 17.8M), so
-- other inserts pay one comparison. The bounds are >= and < because the planner can prove those from
-- source_url = '<address>'; it cannot prove a LIKE. Lookups by any other address alone still scan: add vehicle_id.
--
-- BUILD. The SETs come first so they govern the build over the deploy's 120 s and 1 s. CONCURRENTLY scans the heap twice
-- and blocks no reads or writes. If it fails, drop the INVALID leftover with DROP INDEX CONCURRENTLY and rerun.
-- Undo: DROP INDEX CONCURRENTLY public.idx_vehicle_observations_photo_address;

DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_observations_photo_address')
             AND NOT indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicle_observations_photo_address exists but is INVALID; drop it CONCURRENTLY and rebuild';
  END IF;
END $guard$;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_observations_photo_address
  ON public.vehicle_observations (source_url)
  WHERE source_url >= 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/vehicle-images/'
    AND source_url < 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/vehicle-imaget';

RESET maintenance_work_mem;
RESET lock_timeout;
RESET statement_timeout;
