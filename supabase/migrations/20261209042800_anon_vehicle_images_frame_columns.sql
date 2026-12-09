-- anon SELECT on the eight card-art frame columns of vehicle_images (2026-12-09).
-- The defect (measured 2026-12-09 04:30Z, read-only): 20261208215000_vehicle_images_card_art_frame added pixel_width,
-- pixel_height, people_present, view_class, shot_type, frame_read_by, frame_read_run and frame_read_at to vehicle_images
-- and appended them to vehicle_images_public. That view is security_invoker, and anon reads vehicle_images through column
-- grants (20261020190000_anon_image_location_columns: "columns added later are not granted to anon until a migration
-- grants them"). has_column_privilege('anon', ...) was false on all eight, so every anon read of the view answered 42501
-- "permission denied for table vehicle_images": vehicle_images_public, rpc/vehicle_profile_read and observation_witnesses
-- (its policy reads the view). Logged-out live check red on every run since 2026-12-09 00:11Z (deploy 48193231335 at
-- 00:08Z); signed-out vehicle pages showed "Failed to load".
-- The fix: grant anon SELECT on those eight columns. They hold frame geometry, a people-present flag, shot labels and
-- the reader's provenance; none is a location, device identifier or person. authenticated already holds them.
-- Reverse: REVOKE SELECT (<the eight columns>) ON public.vehicle_images FROM anon (which re-breaks the view for anon).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

GRANT SELECT (pixel_width, pixel_height, people_present, view_class, shot_type, frame_read_by, frame_read_run, frame_read_at)
  ON TABLE public.vehicle_images TO anon;

NOTIFY pgrst, 'reload schema';
