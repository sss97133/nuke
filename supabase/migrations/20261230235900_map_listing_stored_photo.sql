-- map_listing_cohort: a map card shows the listing photo we stored, not only one we link to.
-- The card's photo had to be is_external and carry the listing's own page as source_url. A Facebook listing's photo is
-- copied into our storage (is_external false) and its source_url is the photo's address, so no Facebook card had one.
-- The added branch reuses stored_photo_on_vehicle_listing(uuid) (20261230234700) as the proof, and only where the pin is
-- the car's current listing. vehicle_image_gallery_eligible still decides every photo.
-- Needs 20261230234700 first, and stops if it is missing.
-- Rollback: supabase/sql/revert_20261230235900_map_listing_stored_photo.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';
DO $repair$
DECLARE
  target constant regprocedure := 'public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[])'::regprocedure;
  definition text := pg_get_functiondef(target);
  anchor constant text := $a$FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id AND i.is_external IS TRUE
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
          OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)))
$a$;
  branch constant text := $b$FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND ((i.is_external IS TRUE
            AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
              OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url))))
          -- our stored copy (is_external false), when the pin is the car's own listing and that listing holds its address
          OR (i.is_external IS FALSE AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)
            AND public.stored_photo_on_vehicle_listing(i.id)))
$b$;
BEGIN
  IF to_regprocedure('public.stored_photo_on_vehicle_listing(uuid)') IS NULL THEN
    RAISE EXCEPTION 'map_listing_stored_photo needs 20261230234700_gallery_stored_listing_photo first';
  END IF;
  IF md5(definition) = '8b0985971fcc011643bbd491ad04b5b5' THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM '109c078db0e38438c84dce528dbe6cda' THEN
    RAISE EXCEPTION 'Reconcile changed map_listing_cohort definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition, anchor, branch);
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM '8b0985971fcc011643bbd491ad04b5b5' THEN
    RAISE EXCEPTION 'Unexpected map_listing_cohort result (%)', md5(pg_get_functiondef(target));
  END IF;
END
$repair$;
COMMIT;
