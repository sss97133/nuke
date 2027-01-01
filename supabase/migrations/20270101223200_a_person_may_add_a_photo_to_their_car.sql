-- A signed-in person could not put a photo on their own car from nuke.ag. The insert passes the photo rules, then six
-- bookkeeping triggers run as that person, and four of them need what only the service key has: compute_vehicle_value and
-- recompute_vehicle_primary_image may not be run by a person, and the completion and listing-summary queues have row
-- security with no rule for one. Postgres refused the whole insert (42501), the uploader filed the photo with no car and
-- said it had landed. Measured live 2027-01-01 with a test person: 403 'permission denied for function compute_vehicle_value'.
-- The other two (readiness, grade) swallow the same refusal, so nothing was computed.
--
-- The six now run as their owner, as the photo triggers beside them do. Who may add a photo is unchanged: that is
-- vehicle_images_insert_uploader (user_can_edit_vehicle). A trigger function cannot be called directly, and no longer may be.
-- Contract: supabase/sql/test_a_person_adds_a_photo.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
ALTER FUNCTION public.recompute_value_from_images() SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.sync_vehicle_primary_image_stmt() SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.enqueue_completion_from_rows() SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.enqueue_listing_photo_summary_rows() SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.trigger_ars_on_image_stmt() SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.trigger_regrade_vehicle_stmt() SECURITY DEFINER SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.recompute_value_from_images() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_vehicle_primary_image_stmt() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enqueue_completion_from_rows() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enqueue_listing_photo_summary_rows() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trigger_ars_on_image_stmt() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trigger_regrade_vehicle_stmt() FROM PUBLIC, anon, authenticated;
COMMIT;
