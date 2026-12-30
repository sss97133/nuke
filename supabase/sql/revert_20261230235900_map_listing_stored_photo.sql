-- Reverts 20261230235900_map_listing_stored_photo.sql: map_listing_cohort's body returns to production's of 2026-12-30.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';
DO $repair$
DECLARE
  target constant regprocedure := 'public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[])'::regprocedure;
  definition text := pg_get_functiondef(target);
  anchor constant text := $a$FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND ((i.is_external IS TRUE
            AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
              OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url))))
          -- our stored copy (is_external false), when the pin is the car's own listing and that listing holds its address
          OR (i.is_external IS FALSE AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)
            AND public.stored_photo_on_vehicle_listing(i.id)))
$a$;
  branch constant text := $b$FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id AND i.is_external IS TRUE
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
          OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)))
$b$;
BEGIN
  IF md5(definition) = '109c078db0e38438c84dce528dbe6cda' THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM '8b0985971fcc011643bbd491ad04b5b5' THEN
    RAISE EXCEPTION 'Reconcile changed map_listing_cohort definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition, anchor, branch);
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM '109c078db0e38438c84dce528dbe6cda' THEN
    RAISE EXCEPTION 'Unexpected map_listing_cohort result (%)', md5(pg_get_functiondef(target));
  END IF;
END
$repair$;
COMMIT;
