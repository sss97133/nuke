-- An uploader exemption requires a positive match. Two missing identities cannot establish it.
-- Both gallery overloads call this helper. Leave service, jobs, vehicle ties and external custody intact.
-- Changing this body also changes vehicle_labor_appraisal_logic_key() for the existing fold.
-- Rollback: supabase/sql/revert_20261213125100_gallery_null_uploader.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 900 END)::text, true)
FROM pg_settings WHERE name IN ('statement_timeout', 'lock_timeout');

DO $repair$
DECLARE
  target constant regprocedure := 'public.vehicle_image_privacy_withheld(uuid)'::regprocedure;
  prior constant text := '8ccfb2ae77e3de2cf9c3153c05b761a1';
  expected constant text := 'f436f4baab0fa07e55e5326a7992054e';
  definition text := pg_get_functiondef(target);
BEGIN
  IF md5(definition) = expected THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM prior THEN
    RAISE EXCEPTION 'Reconcile changed vehicle_image_privacy_withheld definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition,
    'AND i.user_id IS DISTINCT FROM (SELECT auth.uid())',
    'AND (i.user_id = (SELECT auth.uid())) IS NOT TRUE');
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected vehicle_image_privacy_withheld result';
  END IF;
END
$repair$;
COMMIT;
