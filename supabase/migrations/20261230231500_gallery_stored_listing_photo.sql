-- vehicle_image_gallery_eligible: admit our stored copy of a marketplace listing's own photo.
-- vehicle_images.is_external means "not stored in our storage", so a listing photo that backfill-images copied into
-- storage is is_external=false, and the pending "listing capture" branch (is_external IS TRUE) never admits it.
-- The new branch asks for proof instead of relaxing that flag: source external_import, no uploader, approved, not
-- redacted, and stored_photo_on_vehicle_listing() finds the photo's own address on a marketplace listing of the same
-- public vehicle. Sensitive, rejected, duplicate and plate-withheld photos stay out through the tests around the branch.
-- Both overloads change together. The changed body also changes vehicle_labor_appraisal_logic_key().
-- Rollback: supabase/sql/revert_20261230231500_gallery_stored_listing_photo.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';

-- SECURITY DEFINER because marketplace_listings has row security and no policy: a visitor cannot read it. The answer is
-- one boolean about one photo id.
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
REVOKE ALL ON FUNCTION public.stored_photo_on_vehicle_listing(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.stored_photo_on_vehicle_listing(uuid) TO anon, authenticated, service_role;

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
     'ae77d4c4282d6741d629d1444222b0a2', 'e257d53c66b32682e681ee800290f406'),
    ('public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure,
     '87378d008d4b84c2ddeab7299a822cca', 'f224c2251b2c1cee39a7ce622aef3110')) t(fn, prior, expected)
  LOOP
    definition := pg_get_functiondef(target.fn);
    CONTINUE WHEN md5(definition) = target.expected;
    IF md5(definition) IS DISTINCT FROM target.prior THEN
      RAISE EXCEPTION 'Reconcile changed % definition (%)', target.fn, md5(definition);
    END IF;
    EXECUTE replace(definition, anchor, branch);
    IF md5(pg_get_functiondef(target.fn)) IS DISTINCT FROM target.expected THEN
      RAISE EXCEPTION 'Unexpected % result (%)', target.fn, md5(pg_get_functiondef(target.fn));
    END IF;
  END LOOP;
END
$repair$;
COMMIT;
