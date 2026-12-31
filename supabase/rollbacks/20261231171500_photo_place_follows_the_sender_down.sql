-- Undo of 20261231171500_photo_place_follows_the_sender.sql: the read rule for photos of public cars is one again, the public photo list runs with the rights of its caller, the search by
-- point looks among all cars, and the role photo_viewer is gone. After it, whoever is signed in reads the place of every photo of a public car.
SET lock_timeout = '3s';
SET statement_timeout = '60s';

DELETE FROM public.done_check_runs WHERE key = 'photo-place-rule-in-place';
DELETE FROM public.done_checks WHERE key = 'photo-place-rule-in-place';
DELETE FROM public.private_row_probes WHERE relation = 'vehicle_images' AND subject_kind = 'private_column' AND subject_column = 'latitude' AND reader = '' AND owner_lane = 'photo-places';

DO $rules$
DECLARE
  v_try int := 0;
BEGIN
  LOOP
    BEGIN
      v_try := v_try + 1;
      IF EXISTS (SELECT 1 FROM pg_class c WHERE c.oid = 'public.vehicle_images_public'::regclass AND pg_get_userbyid(c.relowner) = 'photo_viewer') THEN
        ALTER VIEW public.vehicle_images_public SET (security_invoker = true);
        EXECUTE format('ALTER VIEW public.vehicle_images_public OWNER TO %I', current_user);
      END IF;
      DROP POLICY IF EXISTS "Own photos in the public photo list" ON public.vehicle_images;
      DROP POLICY IF EXISTS vehicle_images_viewer_server_read ON public.vehicle_images;
      ALTER POLICY "Users can view images for public vehicles" ON public.vehicle_images TO public;
      DROP POLICY IF EXISTS "Users can view images for public vehicles, places left out" ON public.vehicle_images;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF v_try >= 10 THEN
        RAISE;
      END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $rules$;

COMMENT ON VIEW public.vehicle_images_public IS
  'vehicle_images without precise location, EXIF and device columns, read under the caller''s row policies and column grants. What signed-out visitors read; carries vehicle_image_gallery_eligible.';

DO $role$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'photo_viewer') THEN
    REVOKE anon FROM photo_viewer;
    DROP ROLE photo_viewer;
  END IF;
END $role$;

DROP FUNCTION IF EXISTS viewer_text.reads_photo_row(uuid);
DROP FUNCTION IF EXISTS viewer_text.may_read_more_photos();
DROP FUNCTION IF EXISTS viewer_text.photo_names_a_place(numeric, numeric, text, text, jsonb);

DO $near$
DECLARE
  c_fn constant regprocedure := 'public.find_vehicles_near_gps(double precision,double precision,integer,uuid)'::regprocedure;
  c_line constant text := $n$    AND public.vehicle_viewer_tied(v.id)  -- photo_place_v1: a place is for the people of the car
$n$;
BEGIN
  EXECUTE replace(pg_get_functiondef(c_fn), c_line, '');
END $near$;

UPDATE public.private_row_policy_copies c
   SET recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h), recorded_at = now(),
       note = replace(c.note, ' Checked again for 20261231171500: the rule for whoever is signed in leaves out photos that name a place; this reader names none and follows vehicle_images_public.', '')
 WHERE c.relation = 'vehicle_images' AND c.active AND c.recorded_hash <> (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h);
