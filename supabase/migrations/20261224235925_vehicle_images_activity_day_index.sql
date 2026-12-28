SET statement_timeout = '45min';
SET lock_timeout = '15min';
SET maintenance_work_mem = '256MB';
-- idx_vehicle_images_activity_day: which days a vehicle was photographed, read from a small partial index.
--
-- WHY. get_vehicle_contribution_days_batch (the day squares) finds a vehicle's photo days by reading its photos from the
-- 63 GB heap. 20261224235930 moves that read onto this index; this file only builds it, so nothing reads it yet.
--
-- WHAT. One entry per photo that counts as activity: dated, not duplicate, superseded or mismatched, and not dated by
-- its own load. The CASE is the body of vehicle_image_taken_at_is_load_time written out, not a call: the planner
-- compares it with the reader's inlined call, so if that function changes the index stops matching and reads get
-- slower. Behind a call, the index would keep the old rule's rows and answer wrongly. vision_gate_status is a key
-- column because its cast to text is not immutable.
--
-- BUILD. Through supabase-deploy, as 20261116025000 built the last index on this table: the SETs come first, before any
-- transaction, so they govern the build over the deploy's 120 s and 1 s. A concurrent build scans the heap twice and
-- blocks no reads or writes; lock_timeout is long because it waits for older transactions at each phase, and giving
-- up there leaves an INVALID index. Not while auctions close: the 2026-11-12 build made bat-live-pull fail 17 runs.
-- If the build fails, drop the leftover with DROP INDEX CONCURRENTLY before running this again.
-- Undo: DROP INDEX CONCURRENTLY public.idx_vehicle_images_activity_day;

DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_images_activity_day') AND NOT indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicle_images_activity_day exists but is INVALID; drop it CONCURRENTLY and rebuild';
  END IF;
END $guard$;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_images_activity_day
  ON public.vehicle_images (vehicle_id, taken_at, vision_gate_status)
  WHERE taken_at IS NOT NULL
    AND NOT coalesce(is_duplicate, false)
    AND NOT coalesce(is_superseded, false)
    AND coalesce(image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')
    AND NOT CASE
      WHEN taken_at IS NULL OR created_at IS NULL THEN false
      WHEN abs(extract(epoch FROM (taken_at - created_at))) < 300
        THEN NOT coalesce(exif_data ?| array['Make', 'Model', 'camera_make', 'camera_model', 'DateTimeOriginal',
                                             'CreateDate', 'dateTaken', 'lens_model', 'LensModel'], false)
             OR coalesce(exif_data ->> 'date_source', '') = 'created_at_fallback'
      ELSE false
    END;
RESET maintenance_work_mem;
RESET lock_timeout;
RESET statement_timeout;

DO $check$
DECLARE d text;
BEGIN
  SELECT pg_get_indexdef(i.indexrelid) INTO d FROM pg_index i
   WHERE i.indexrelid = to_regclass('public.idx_vehicle_images_activity_day') AND i.indisvalid;
  IF d IS NULL OR d NOT LIKE '%(vehicle_id, taken_at, vision_gate_status) WHERE %' OR d NOT LIKE '%created_at_fallback%' THEN
    RAISE EXCEPTION 'idx_vehicle_images_activity_day not as intended: %', d;
  END IF;
END $check$;
