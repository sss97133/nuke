-- Pre-build of the index 20261224234500_day_squares_photo_index.sql reads. Run by hand, before that migration merges,
-- outside a transaction and not while auctions close: vehicle_images is over 2M rows (62 GB), so this scans the whole
-- heap twice. It blocks no reads or writes. If it is interrupted it leaves an INVALID index: drop that CONCURRENTLY
-- and run this again.
-- Undo: DROP INDEX CONCURRENTLY public.idx_vehicle_images_activity_day;
--
-- One entry per photo that counts as activity: dated, not duplicate, superseded or mismatched, and not dated by its own
-- load. The CASE is the body of vehicle_image_taken_at_is_load_time written out, not a call: the planner compares it
-- with the reader's inlined call, so if that function changes the index stops matching and reads get slower. Behind a
-- call, the index would keep the old rule's rows and answer wrongly. vision_gate_status is a key column because
-- its cast to text is not immutable.
--
-- Session settings as 20261116025000 used for the last index on this table: the role's 10 s would cancel the build, and a
-- concurrent build waits for older transactions at each phase.
SET statement_timeout = '45min';
SET lock_timeout = '15min';
SET maintenance_work_mem = '256MB';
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
