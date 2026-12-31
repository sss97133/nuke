-- stored_photo_on_vehicle_listing: also accept a photo the marketplace importer filed under the listing's own id.
-- The finds-landing importer (service key, outside this repo) stores a listing's lead photo and writes our own address as
-- source_url, so the address proof of 20261230234700 can never hold for it. What it does leave is the filing: the object
-- vehicle-images/<vehicle>/facebook_marketplace/<listing id>.jpg. The second proof asks for all of: that exact path, the
-- row's address being that object, the same listing id on the vehicle's listing_url and on its facebook_marketplace event,
-- and an object with no owner. The last one matters: any signed-in account can upload to any path in this bucket, and
-- storage then records that account as owner; only the service key leaves it empty.
-- Both vehicle_image_gallery_eligible overloads ask the same function for this source too. Everything else they test
-- (approved, not rejected, not redacted, not sensitive, not duplicate, no uploader, plate rules) is unchanged.
-- The changed bodies also change vehicle_labor_appraisal_logic_key().
-- Rollback: supabase/sql/revert_20261231004700_gallery_photo_filed_under_listing.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';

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
  ) OR EXISTS (
    -- filed by the importer under the id of this vehicle's own listing
    SELECT 1
    FROM public.vehicle_images i
    JOIN public.vehicles v ON v.id = i.vehicle_id AND v.is_public IS TRUE
      AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    JOIN public.vehicle_events e ON e.vehicle_id = i.vehicle_id AND e.source_platform = 'facebook_marketplace'
      AND e.source_listing_id = substring(v.listing_url FROM '^https?://(?:[a-z]+\.)?facebook\.com/marketplace/item/([0-9]+)/?$')
    JOIN storage.objects o ON o.bucket_id = 'vehicle-images'
      AND o.name = i.vehicle_id::text || '/facebook_marketplace/' || e.source_listing_id || '.jpg'
      AND o.owner IS NULL AND o.owner_id IS NULL
    WHERE i.id = p_image_id
      AND i.source = 'facebook_marketplace' AND i.user_id IS NULL
      AND i.storage_path = 'vehicle-images/' || o.name
      AND i.image_url = 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/' || i.storage_path
  );
$function$;
COMMENT ON FUNCTION public.stored_photo_on_vehicle_listing(uuid) IS
  'True when a stored, uploader-less photo is proven to come from its public vehicle''s own marketplace listing: an external_import photo whose source_url is a photo address on the listing, or a facebook_marketplace photo the importer (service key, ownerless object) filed under the id of the vehicle''s listing. Read by both vehicle_image_gallery_eligible overloads and map_listing_cohort. SECURITY DEFINER: marketplace_listings and storage.objects are not readable by visitors; the answer is one boolean about one photo id.';

DO $repair$
DECLARE
  target record;
  definition text;
BEGIN
  FOR target IN SELECT * FROM (VALUES
    ('public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
     'e257d53c66b32682e681ee800290f406', 'dbfdfc8ca7e4599a763da40e456cc77a'),
    ('public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure,
     'f224c2251b2c1cee39a7ce622aef3110', 'eb769cdedba318912b1b0067e6dbb270')) t(fn, prior, expected)
  LOOP
    definition := pg_get_functiondef(target.fn);
    CONTINUE WHEN md5(definition) = target.expected;
    IF md5(definition) IS DISTINCT FROM target.prior THEN
      RAISE EXCEPTION 'Reconcile changed % definition (%)', target.fn, md5(definition);
    END IF;
    EXECUTE replace(replace(definition,
      '-- our stored copy of a listing photo (is_external false: we hold the file), proven by its own address',
      '-- our stored copy of a listing photo (is_external false: we hold the file), proven by the function below'),
      $a$coalesce(($1).source='external_import',false)$a$,
      $b$coalesce(($1).source IN ('external_import','facebook_marketplace'),false)$b$);
    IF md5(pg_get_functiondef(target.fn)) IS DISTINCT FROM target.expected THEN
      RAISE EXCEPTION 'Unexpected % result (%)', target.fn, md5(pg_get_functiondef(target.fn));
    END IF;
  END LOOP;
END
$repair$;
COMMIT;
