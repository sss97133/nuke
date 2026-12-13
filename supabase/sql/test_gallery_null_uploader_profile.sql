-- Disposable PG17. Verify the profile response after #4887, including its
-- separate organization-only check. Never read or change actual media.
\set ON_ERROR_STOP on
\ir test_org_image_eligibility.sql
SET plpgsql.check_asserts = on;
-- Clone the public car's ordinary approved image, with no attributed uploader.
CREATE TABLE local_copy AS
 SELECT (jsonb_populate_record(i, jsonb_build_object('id',pg_temp.key(116),
   'image_url','https://fixture.invalid/local','user_id',NULL,'is_external',false))).*
 FROM sample_vehicle_images i WHERE id=pg_temp.key(111);
ALTER TABLE local_copy ADD PRIMARY KEY(id);
ALTER TABLE local_copy INHERIT public.vehicle_images;
CREATE TABLE local_plate AS
 SELECT id image_id,'license_plate'::text field_name,'TEST'::text value,NULL::uuid user_id
 FROM local_copy;
ALTER TABLE local_plate ALTER image_id SET NOT NULL, ADD FOREIGN KEY (image_id) REFERENCES local_copy(id);
ALTER TABLE local_plate INHERIT public.photo_extracted_fields;

CREATE TEMP VIEW profile_check AS
 SELECT phase,label,profile->'images' @> jsonb_build_array(jsonb_build_object('id',pg_temp.key(116))) AS shown
 FROM results WHERE car=1;
SELECT pg_temp.measure('before_fix');
\ir ../migrations/20261213132143_gallery_null_uploader.sql
SELECT pg_temp.measure('fixed');
DO $$ BEGIN
 ASSERT (SELECT shown FROM profile_check WHERE phase='before_fix' AND label='anon'),
   'precondition: anonymous profile included the keyed local copy';
 ASSERT (SELECT count(*)=3 AND bool_and(shown IS FALSE) FROM profile_check
   WHERE phase='fixed' AND label IN ('anon','other','manager')),
   'anonymous, unrelated and organization-only viewers must not get the copy';
 ASSERT (SELECT shown FROM profile_check WHERE phase='fixed' AND label='owner'),
   'independent owner still sees the copy';
 -- Across all 52 responses the only delta should be this one anonymous image.
 ASSERT (SELECT count(*)=52 AND bool_and(
   (a.parent_seen,a.rows_seen,a.card,a.work) IS NOT DISTINCT FROM (b.parent_seen,b.rows_seen,b.card,b.work)
   AND b.profile IS NOT DISTINCT FROM CASE WHEN a.car=1 AND a.label='anon' THEN
     jsonb_set(a.profile,'{images}',(SELECT jsonb_agg(x ORDER BY ord)
       FROM jsonb_array_elements(a.profile->'images') WITH ORDINALITY AS item(x,ord)
       WHERE x->>'id' IS DISTINCT FROM pg_temp.key(116)::text))
     ELSE a.profile END)
   FROM results a JOIN results b USING(label,car)
   WHERE a.phase='before_fix' AND b.phase='fixed'),
   'unexpected profile, row policy, card or work change';
END $$;
\ir revert_20261213132143_gallery_null_uploader.sql
SELECT pg_temp.measure('restored');
DO $$ BEGIN
 ASSERT NOT EXISTS (SELECT FROM results a JOIN results b USING(label,car)
   WHERE a.phase='before_fix' AND b.phase='restored' AND a.profile IS DISTINCT FROM b.profile),
   'rollback must restore every profile response';
END $$;
