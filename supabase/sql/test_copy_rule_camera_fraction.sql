-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_copy_rule_camera_fraction -f this-file.sql
-- Contract for 20261231235945_copy_rule_camera_fraction.sql, on the fixture of test_photo_copy_keep_rule.sql (that contract runs
-- first and has to pass): a time with the camera's own fraction finds the library's time before it, also across the second; a
-- library time after it, or too long before it, is another shot, and so are two camera fractions in one second; a random id is no
-- name; one import with the same file twice is one shot; every other set of the earlier contract comes out as before.
\set ON_ERROR_STOP on
\i supabase/sql/test_photo_copy_keep_rule.sql
SET client_min_messages = warning;
\i supabase/migrations/20261231234700_photo_copy_keep_rule.sql

-- what the rule said of every car of the earlier contract, all marks taken back
UPDATE public.vehicle_images SET is_duplicate = false, duplicate_of = NULL WHERE is_duplicate; -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
CREATE TEMP TABLE said(car uuid, r jsonb, now boolean);
CREATE FUNCTION pg_temp.ask(is_now boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c uuid;
BEGIN
  FOR c IN SELECT DISTINCT vehicle_id FROM public.vehicle_images WHERE vehicle_id IS NOT NULL ORDER BY 1 LOOP
    INSERT INTO said VALUES (c, public.flag_cross_sweep_moment_duplicates(c, NULL, true), is_now);
  END LOOP;
END $$;
SELECT pg_temp.ask(false);

-- a body nobody recorded is not overwritten
CREATE OR REPLACE FUNCTION public.flag_cross_sweep_moment_duplicates(p_vehicle_id uuid, p_day date DEFAULT NULL, p_dry_run boolean DEFAULT false, p_max_groups integer DEFAULT 25)
 RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RETURN '{"someone": "else"}'; END $$;
\set ON_ERROR_STOP off
\i supabase/migrations/20261231235945_copy_rule_camera_fraction.sql
ROLLBACK;
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SELECT pg_temp.ok('a live body this change was not made from stops the migration', public.flag_cross_sweep_moment_duplicates(NULL) ? 'someone');
SET client_min_messages = warning;
\i supabase/rollbacks/20261231235945_copy_rule_camera_fraction_down.sql
\i supabase/migrations/20261231235945_copy_rule_camera_fraction.sql
\i supabase/migrations/20261231235945_copy_rule_camera_fraction.sql
SELECT pg_temp.ask(true);
SET client_min_messages = notice;
SELECT pg_temp.ok('the earlier sets come out as before, but for one file twice in one import',
  (SELECT count(*) > 15 AND array_agg(pg_temp.n(o.car) ORDER BY o.car) FILTER (WHERE o.r IS DISTINCT FROM n.r) = ARRAY[9007]
     FROM said o JOIN said n USING (car) WHERE NOT o.now AND n.now));

-- a photo with the camera's fraction: stored time and what the file states
CREATE FUNCTION pg_temp.camera(n int, at text, states text, src text, name text DEFAULT NULL, bytes bigint DEFAULT 1000) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.photo(n, at, src, name, bytes);
  UPDATE public.vehicle_images SET exif_data = jsonb_build_object('SubSecTimeOriginal', states) WHERE id = pg_temp.i(n) $$; -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture

-- 1. the camera's time and the library's time before it -----------------------------------------------------------------------
SELECT pg_temp.photo(401, '2030-06-01 10:00:16.192160+00', 'library', 'F1.jpg', 5000), pg_temp.camera(402, '2030-06-01 10:00:16.858+00', '858', 'upload', 'F1.jpg'),
       pg_temp.photo(403, '2030-06-01 10:00:20.643845+00', 'library', 'F2.jpg', 5000), pg_temp.camera(404, '2030-06-01 10:00:21.254+00', '254', 'upload'),
       pg_temp.photo(405, '2030-06-01 10:00:30.100+00', 'library', NULL, 5000), pg_temp.camera(406, '2030-06-01 10:00:30.5+00', '5', 'upload');
SELECT pg_temp.run(40);
SELECT pg_temp.ok('the camera''s fraction finds the library''s time in the same second and in the one before', pg_temp.marks(40) = '402>401 404>403 406>405');
SELECT pg_temp.ok('the log says how far apart they were stored', pg_temp.why(402) LIKE '%;gap_ms=666;names=agree / %' AND pg_temp.why(404) LIKE '%;gap_ms=610;names=missing / %');

SELECT pg_temp.photo(411, '2030-06-02 10:00:10.700+00', 'library'), pg_temp.camera(412, '2030-06-02 10:00:10.100+00', '100', 'upload'),
       pg_temp.photo(413, '2030-06-02 10:00:20.050+00', 'library'), pg_temp.camera(414, '2030-06-02 10:00:20.930+00', '930', 'upload');
SELECT pg_temp.ok('a library time after the camera''s, or more than 0.87 s before it, is another shot',
  pg_temp.run(41) @> '{"groups_collapsible": 0, "groups_skipped_ambiguous": 0}' AND pg_temp.marks(41) = 'none');

SELECT pg_temp.photo(421, '2030-06-03 10:00:16.192+00', 'library', NULL, 5000), pg_temp.photo(422, '2030-06-03 10:00:16.900+00', 'library', NULL, 5000),
       pg_temp.camera(423, '2030-06-03 10:00:16.858+00', '858', 'upload');
SELECT pg_temp.run(42);
SELECT pg_temp.ok('the fraction tells which of two library times is the one', pg_temp.marks(42) = '423>421');

SELECT pg_temp.photo(431, '2030-06-04 10:00:10.050+00', 'library'), pg_temp.camera(432, '2030-06-04 10:00:10.300+00', '300', 'upload'),
       pg_temp.camera(433, '2030-06-04 10:00:10.800+00', '800', 'archive');
SELECT pg_temp.ok('two camera fractions in one second are two shots: left alone and counted',
  (pg_temp.run(43) ->> 'groups_skipped_ambiguous')::int = 1 AND pg_temp.marks(43) = 'none');

SELECT pg_temp.photo(441, '2030-06-05 10:00:10+00', 'archive', NULL, 5000), pg_temp.camera(442, '2030-06-05 10:00:10.858+00', '858', 'upload'),
       pg_temp.photo(443, '2030-06-05 10:00:20+00', 'archive', 'F3.jpg', 5000), pg_temp.camera(444, '2030-06-05 10:00:20.858+00', '858', 'upload', 'F4.jpg');
SELECT pg_temp.ok('a whole second and the same second with its fraction are one shot; other names still speak against it',
  (pg_temp.run(44) ->> 'groups_skipped_ambiguous')::int = 1 AND pg_temp.marks(44) = '442>441');

SELECT pg_temp.camera(451, '2030-06-06 10:00:16.192+00', '858', 'library', NULL, 5000), pg_temp.camera(452, '2030-06-06 10:00:16.858+00', '858', 'upload'),
       pg_temp.camera(453, '2030-06-06 10:00:30+00', '000', 'upload'), pg_temp.photo(454, '2030-06-06 10:00:30.300+00', 'library', NULL, 5000);
SELECT pg_temp.run(45);
SELECT pg_temp.ok('a stored time that is not what the file states stays a library time; a fraction of zero says nothing', pg_temp.marks(45) = '452>451 453>454');

-- 2. names, and one import with the file twice --------------------------------------------------------------------------------
SELECT pg_temp.photo(461, '2030-06-07 10:00:10.250+00', 'library', 'F5.jpg', 5000), pg_temp.photo(462, '2030-06-07 10:00:10.250+00', 'upload', '6f9619ff-8b86-4011-b42d-00c04fc964ff.jpeg'),
       pg_temp.photo(463, '2030-06-07 10:00:20.250+00', 'library', 'F6.jpg', 5000), pg_temp.photo(464, '2030-06-07 10:00:20.250+00', 'upload', '6f9619ff-F7.jpeg');
SELECT pg_temp.ok('a random id is no name; another name still is one',
  (pg_temp.run(46) ->> 'groups_skipped_ambiguous')::int = 1 AND pg_temp.marks(46) = '462>461' AND pg_temp.why(462) LIKE '%;names=missing / %');

SELECT pg_temp.photo(471, '2030-06-08 10:00:16.192+00', 'library', 'F8.jpg', 700), pg_temp.camera(472, '2030-06-08 10:00:16.858+00', '858', 'library', 'F8.jpg', 700),
       pg_temp.photo(473, '2030-06-08 10:00:20.192+00', 'library', 'F9.jpg', 700), pg_temp.camera(474, '2030-06-08 10:00:20.858+00', '858', 'library', 'F9.jpg', 701),
       pg_temp.photo(475, '2030-06-08 10:00:30.192+00', 'library', NULL, 700), pg_temp.camera(476, '2030-06-08 10:00:30.858+00', '858', 'library', 'G1.jpg', 700);
SELECT pg_temp.ok('one import twice: the same name and the same size are one file; another size or a missing name is not enough',
  (pg_temp.run(47) ->> 'groups_skipped_ambiguous')::int = 2 AND pg_temp.marks(47) = '471>472');

-- 3. rights and the way back --------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('service role only', has_function_privilege('service_role', f, 'execute') AND NOT has_function_privilege('anon', f, 'execute') AND NOT has_function_privilege('authenticated', f, 'execute'))
  FROM (VALUES ('public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)')) v(f);
SELECT run_id AS a_run FROM public.capture_exact_copy_log WHERE image_id = pg_temp.i(402) \gset
SET client_min_messages = warning;
\i supabase/rollbacks/20261231235945_copy_rule_camera_fraction_down.sql
SET client_min_messages = notice;
SELECT public.revert_duplicate_image_run(:'a_run'::uuid, pg_temp.i(700), 200) AS undone \gset
SELECT pg_temp.ok('the way back restores the body before, and the marks stay undoable',
  (SELECT md5(prosrc) = 'e01c24450a9fb6af13f9b1af093a4b3e' FROM pg_proc WHERE oid = 'public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)'::regprocedure)
  AND (:'undone')::jsonb ->> 'restored' = '3' AND pg_temp.marks(40) = 'none');
\echo 'test_copy_rule_camera_fraction: all assertions passed'
