-- Roll back 20261213125100_gallery_null_uploader. Restores the prior anonymous NULL/NULL exemption.
-- Use only after reviewing the custody impact. No permissions or images are changed.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 900 END)::text, true)
FROM pg_settings WHERE name IN ('statement_timeout', 'lock_timeout');

DO $repair$
DECLARE
  target constant regprocedure := 'public.vehicle_image_privacy_withheld(uuid)'::regprocedure;
  prior constant text := 'f436f4baab0fa07e55e5326a7992054e';
  expected constant text := '8ccfb2ae77e3de2cf9c3153c05b761a1';
  definition text := pg_get_functiondef(target);
BEGIN
  IF md5(definition) = expected THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM prior THEN
    RAISE EXCEPTION 'Reconcile changed vehicle_image_privacy_withheld definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition,
    'AND (i.user_id = (SELECT auth.uid())) IS NOT TRUE',
    'AND i.user_id IS DISTINCT FROM (SELECT auth.uid())');
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected vehicle_image_privacy_withheld result';
  END IF;
END
$repair$;
COMMIT;
