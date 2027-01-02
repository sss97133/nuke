-- Rollback of 20261231004700_gallery_photo_filed_under_listing.sql: both gate overloads and the proof function return to
-- the bodies of 20261230234700. No row changes either way.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';
DO $repair$
DECLARE
  target record;
  definition text;
BEGIN
  FOR target IN SELECT * FROM (VALUES
    ('public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
     'dbfdfc8ca7e4599a763da40e456cc77a', 'e257d53c66b32682e681ee800290f406'),
    ('public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure,
     'eb769cdedba318912b1b0067e6dbb270', 'f224c2251b2c1cee39a7ce622aef3110')) t(fn, prior, expected)
  LOOP
    definition := pg_get_functiondef(target.fn);
    CONTINUE WHEN md5(definition) = target.expected;
    IF md5(definition) IS DISTINCT FROM target.prior THEN
      RAISE EXCEPTION 'Reconcile changed % definition (%)', target.fn, md5(definition);
    END IF;
    EXECUTE replace(replace(definition,
      '-- our stored copy of a listing photo (is_external false: we hold the file), proven by the function below',
      '-- our stored copy of a listing photo (is_external false: we hold the file), proven by its own address'),
      $b$coalesce(($1).source IN ('external_import','facebook_marketplace'),false)$b$,
      $a$coalesce(($1).source='external_import',false)$a$);
    IF md5(pg_get_functiondef(target.fn)) IS DISTINCT FROM target.expected THEN
      RAISE EXCEPTION 'Unexpected % result (%)', target.fn, md5(pg_get_functiondef(target.fn));
    END IF;
  END LOOP;
END
$repair$;

CREATE OR REPLACE FUNCTION public.stored_photo_on_vehicle_listing(p_image_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER COST 100
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.vehicle_images i
    JOIN public.vehicles v ON v.id = i.vehicle_id AND v.is_public IS TRUE
    JOIN public.marketplace_listings m ON m.vehicle_id = i.vehicle_id
    WHERE i.id = p_image_id
      AND i.source = 'external_import' AND i.user_id IS NULL
      AND i.source_url ~* '^https://'
      AND m.url ~* '^https?://([a-z]+\.)?facebook\.com/marketplace/item/[0-9]+'
      AND (m.image_url = i.source_url OR i.source_url = ANY (m.all_images))
  );
$function$;
COMMENT ON FUNCTION public.stored_photo_on_vehicle_listing(uuid) IS
  'True when a stored, uploader-less external_import photo''s own source_url is a photo address on a marketplace listing of the same public vehicle. Read by both vehicle_image_gallery_eligible overloads.';
COMMIT;
