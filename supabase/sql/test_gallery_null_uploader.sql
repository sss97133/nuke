-- Disposable PG17. Reuse both production overloads, grants, RLS and the real keyed privacy rule.
\set ON_ERROR_STOP on
\ir test_gallery_plate_privacy_rule.sql
-- The base contract ends by reverting its migration.
\ir ../migrations/20261125135000_gallery_plate_privacy_rule.sql

-- A local copy of the external listing fixture, with the same missing uploader
-- and qualifying keyed plate. Use inheritance as in test_org_image_eligibility.
CREATE TABLE local_photo AS
 SELECT (jsonb_populate_record(i, '{"id":"10000000-0000-0000-0000-000000000008",
   "source":"external_import","is_external":false,"image_url":"https://x.invalid/p8_local.jpg"}')).*
 FROM public.vehicle_images i WHERE image_url LIKE '%/p2_listing.jpg';
ALTER TABLE local_photo ADD PRIMARY KEY(id);
ALTER TABLE local_photo INHERIT public.vehicle_images;
CREATE TABLE local_reading AS
 SELECT gen_random_uuid() id,i.id image_id,i.user_id,i.vehicle_id,'license_plate'::text field_name,
        'TEST'::text value,'test'::text source FROM local_photo i;
ALTER TABLE local_reading ADD PRIMARY KEY(id), ALTER field_name SET NOT NULL,
 ALTER source SET NOT NULL, ADD FOREIGN KEY (image_id) REFERENCES local_photo(id);
ALTER TABLE local_reading INHERIT public.photo_extracted_fields;

\set BEFORE '''p2_listing,p3_short,p4_noplate,p7_extiphoto,p8_local'''
\set EIGHT '''p1_custody,p2_listing,p3_short,p4_noplate,p5_u3,p6_cached,p7_extiphoto,p8_local'''
CREATE TEMP VIEW helper_state AS
 SELECT oid,proowner,proacl,prosecdef,proconfig,provolatile,procost
 FROM pg_proc WHERE oid='public.vehicle_image_privacy_withheld(uuid)'::regprocedure;
CREATE TEMP TABLE original AS TABLE helper_state;
SELECT t_claims('');
SELECT t_assert(t_tbl()=:BEFORE AND t_pub()=:BEFORE, 'before: NULL viewer matches NULL uploader in both overloads');

\ir ../migrations/20261213125100_gallery_null_uploader.sql
\ir ../migrations/20261213125100_gallery_null_uploader.sql
SELECT t_assert((SELECT md5(prosrc)='8a9c933910c631c366904e9259149500' FROM pg_proc
 WHERE oid='public.vehicle_image_privacy_withheld(uuid)'::regprocedure)
 AND NOT EXISTS ((TABLE helper_state EXCEPT TABLE original) UNION ALL (TABLE original EXCEPT TABLE helper_state)),
 'exact new body, same identity, security settings and ACL');
-- Exercise both row types with anonymous claims, then the actual anon column grants on the public view.
SELECT t_assert(t_tbl()=:PUBLIC AND t_pub()=:PUBLIC, 'anonymous claims: both overloads withhold only the extra local copy');
SET ROLE anon;
SELECT t_assert(auth.uid() IS NULL AND t_pub()=:PUBLIC, 'actual anon: external, short, unkeyed and non-custody controls remain');
RESET ROLE;
SET SESSION AUTHORIZATION authenticator;
SET ROLE anon;
SELECT t_claims('none');
SELECT t_assert(t_pub()=:PUBLIC, 'claimless authenticator cannot take the job exemption');
RESET ROLE;
RESET SESSION AUTHORIZATION;

SET ROLE authenticated;
SELECT set_config('request.jwt.claims','{"role":"authenticated"}',false);
SELECT t_assert(auth.uid() IS NULL AND t_tbl()=:PUBLIC AND t_pub()=:PUBLIC, 'missing subject never establishes uploader');
SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(t_tbl()=:PUBLIC AND t_pub()=:PUBLIC, 'untied non-uploader');
SELECT t_claims('00000000-0000-0000-0000-000000000003');
SELECT t_assert(t_tbl()=:U3 AND t_pub()=:U3, 'independent uploader keeps only their extra p5');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(t_tbl()=:EIGHT AND t_pub()=:EIGHT, 'owner still sees null-uploader photo');
SELECT t_claims('00000000-0000-0000-0000-000000000004');
SELECT t_assert(t_tbl()=:EIGHT AND t_pub()=:EIGHT, 'independent vehicle tie');
RESET ROLE;
SET ROLE service_role;
SELECT t_claims('service');
SELECT t_assert(t_tbl()=:EIGHT AND t_pub()=:EIGHT, 'service role');
RESET ROLE;
SELECT t_claims('none');
SELECT t_assert(t_tbl()=:EIGHT AND t_pub()=:EIGHT, 'direct job without request claims');

BEGIN;
UPDATE public.image_privacy_rules SET enabled=false WHERE field_name='license_plate';
SELECT t_claims('');
SELECT t_assert(t_tbl()=:EIGHT AND t_pub()=:EIGHT, 'disabled custody rule does not withhold the local copy');
ROLLBACK;

\ir revert_20261213125100_gallery_null_uploader.sql
\ir revert_20261213125100_gallery_null_uploader.sql
SELECT t_claims('');
SELECT t_assert(t_tbl()=:BEFORE AND t_pub()=:BEFORE AND
 (SELECT md5(prosrc)='48c17b8f6d46b16a138fa6bec73bf074' FROM pg_proc
  WHERE oid='public.vehicle_image_privacy_withheld(uuid)'::regprocedure)
 AND NOT EXISTS ((TABLE helper_state EXCEPT TABLE original) UNION ALL (TABLE original EXCEPT TABLE helper_state)),
 'revert restores the prior behavior, body, ACL and identity exactly');

-- Neither direction may overwrite an independently edited function.
\set forward `sed -n '/^DO [$]repair[$]/,/^[$]repair[$];/p' supabase/migrations/20261213125100_gallery_null_uploader.sql`
\set backward `sed -n '/^DO [$]repair[$]/,/^[$]repair[$];/p' supabase/sql/revert_20261213125100_gallery_null_uploader.sql`
BEGIN;
ALTER FUNCTION public.vehicle_image_privacy_withheld(uuid) COST 51;
CREATE FUNCTION pg_temp.reject_drift(ddl text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 EXECUTE ddl;
 RAISE EXCEPTION 'definition drift accepted';
EXCEPTION WHEN raise_exception THEN
 IF NOT starts_with(SQLERRM,'Reconcile changed vehicle_image_privacy_withheld') THEN RAISE; END IF;
END $$;
SELECT pg_temp.reject_drift(:'forward'),pg_temp.reject_drift(:'backward');
ROLLBACK;
