-- Restores both vehicle_image_gallery_eligible bodies as they stood before 20261230231500 and drops its helper.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';
DO $repair$
DECLARE
  anchor constant text := $a$            AND ($1).image_url ~* '^https://'
          )
        )
      ELSE false$a$;
  branch constant text := $b$            AND ($1).image_url ~* '^https://'
          )
          OR (
            -- our stored copy of a listing photo (is_external false: we hold the file), proven by its own address
            coalesce(($1).source='external_import',false)
            AND ($1).is_external IS FALSE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
            AND public.stored_photo_on_vehicle_listing(($1).id)
          )
        )
      ELSE false$b$;
  target record;
  definition text;
BEGIN
  FOR target IN SELECT * FROM (VALUES
    ('public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
     'e257d53c66b32682e681ee800290f406', 'ae77d4c4282d6741d629d1444222b0a2'),
    ('public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure,
     'f224c2251b2c1cee39a7ce622aef3110', '87378d008d4b84c2ddeab7299a822cca')) t(fn, prior, expected)
  LOOP
    definition := pg_get_functiondef(target.fn);
    CONTINUE WHEN md5(definition) = target.expected;
    IF md5(definition) IS DISTINCT FROM target.prior THEN
      RAISE EXCEPTION 'Reconcile changed % definition (%)', target.fn, md5(definition);
    END IF;
    EXECUTE replace(definition, branch, anchor);
    IF md5(pg_get_functiondef(target.fn)) IS DISTINCT FROM target.expected THEN
      RAISE EXCEPTION 'Unexpected % result (%)', target.fn, md5(pg_get_functiondef(target.fn));
    END IF;
  END LOOP;
END
$repair$;
DROP FUNCTION IF EXISTS public.stored_photo_on_vehicle_listing(uuid);
COMMIT;
