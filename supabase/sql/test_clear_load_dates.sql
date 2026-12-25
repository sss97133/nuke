-- Contract for scripts/photo-date-corrections/clear_load_dates.py. Run by scripts/ci/run-db-contracts.sh.
--
-- Runs the statements the script prints against the real correct_image_provenance: only a Marketplace photo dated 0 to
-- 3 days before its import, on a car with no listing date, is cleared; every other photo stays as it was; the batch
-- limit holds; a rule B photo needs a capture of its own car's listing on its day, before it was loaded, and is counted
-- when it has none; rule B is left alone, by the correction and by the undo, unless asked for; a second run writes nothing; the undo restores the old values and the correction does not take them again.
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database, refused anywhere else by the check below.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
SET timezone = 'UTC';
DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;

CREATE TABLE public.vehicles (id int PRIMARY KEY, origin_metadata jsonb);
CREATE TABLE public.image_identities (id uuid PRIMARY KEY, taken_at timestamptz, photographer_name text, credit_line text,
  updated_at timestamptz);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), label text UNIQUE,
  vehicle_id int REFERENCES public.vehicles (id), user_id uuid, source text, image_identity_id uuid, taken_at timestamptz,
  created_at timestamptz, exif_data jsonb, ai_scan_metadata jsonb, is_duplicate boolean, duplicate_of uuid,
  image_vehicle_match_status text);
CREATE TABLE public.marketplace_listings (vehicle_id int REFERENCES public.vehicles(id), raw_scrape_data jsonb);
\i supabase/migrations/20260928220000_image_provenance_duplicate_and_match_status.sql

INSERT INTO public.vehicles VALUES (1, NULL), (2, '{"listed_date":"2026-12-02"}'), (3, '{"listed_date":""}'), (4, NULL), (5, NULL), (6, NULL), (7, NULL), (8, NULL);
-- Car 1 was captured on 7 and 9 December. Car 4 has listings without captures, 5 has no listing, 6 has captures that
-- cannot be read, 7 was captured only the day before and the day after, 8 only after the photo was loaded.
INSERT INTO public.marketplace_listings VALUES
  (1, '{"browser_captures":[{"observed_at":"2026-12-07T23:59:59Z"},{"observed_at":"2026-12-09T00:00:00Z"}]}'),
  (4, NULL), (4, '{"browser_captures":[]}'), (6, '{"browser_captures":{"observed_at":"2026-12-09T01:00:00Z"}}'),
  (6, '{"browser_captures":[{"observed_at":"2026-12-09 soon"},{"observed_at":null},{},"2026-12-09",null]}'),
  (7, '{"browser_captures":[{"observed_at":"2026-12-08T23:59:59Z"},{"observed_at":"2026-12-10T00:00:00Z"}]}'),
  (8, '{"browser_captures":[{"observed_at":"2026-12-10T09:00:01Z"}]}'),
  (NULL, '{"browser_captures":[{"observed_at":"2026-12-09T01:00:00Z"}]}');
-- A photo that matches rule A; each row below changes one thing.
CREATE FUNCTION public.photo(p_label text, p_taken text DEFAULT '2026-12-10', p_vehicle int DEFAULT 1,
  p_exif jsonb DEFAULT '{}', p_source text DEFAULT 'external_import', p_meta jsonb DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images (label, vehicle_id, source, taken_at, created_at, exif_data, ai_scan_metadata)
  VALUES (p_label, p_vehicle, p_source, p_taken::timestamptz, '2026-12-10 09:00+00', jsonb_strip_nulls(
    '{"import_source":"facebook_marketplace","original_url":"u","imported_at":"2026-12-10T09:00:00Z"}'::jsonb || p_exif),
    p_meta) $$;
SELECT photo('clear A'), photo('clear A empty listed_date', p_vehicle => 3), photo('clear A keeps other metadata', p_meta => '{"x":1}'),
  photo('clear B 1 day', '2026-12-09'), photo('clear B 3 days', '2026-12-07'),
  photo('keep B its day not captured', '2026-12-08'), photo('keep B no captures', '2026-12-09', 4),
  photo('keep B no listing', '2026-12-09', 5), photo('keep B unreadable captures', '2026-12-09', 6),
  photo('keep B captured another day', '2026-12-09', 7),
  photo('keep B captured after the load', '2026-12-10', 8, '{"imported_at":"2026-12-11T09:00:00Z"}'),
  photo('keep 4 days', '2026-12-06'), photo('keep after import', '2026-12-11'), photo('keep a time of day', '2026-12-10 08:15+00'),
  photo('keep car has a listing date', p_vehicle => 2), photo('keep other importer', p_exif => '{"import_source":"ksl"}'),
  photo('keep camera key', p_exif => '{"camera_make":"Apple"}'), photo('keep capture time', p_exif => '{"DateTimeOriginal":"x"}'),
  photo('keep date_source', p_exif => '{"date_source":"listing"}'), photo('keep no original_url', p_exif => '{"original_url":null}'),
  photo('keep no imported_at', p_exif => '{"imported_at":null}'), photo('keep unreadable imported_at', p_exif => '{"imported_at":"soon"}'),
  photo('keep other source', p_source => 'user_upload'), photo('keep no car', p_vehicle => NULL),
  photo('keep corrected before', p_meta => '{"provenance_corrections":[{"field":"taken_at","corrected":"2026-12-10"}]}'),
  photo('keep has a user'), photo('keep has an identity'), photo('keep other day') \g /dev/null
UPDATE public.vehicle_images SET user_id = gen_random_uuid() WHERE label = 'keep has a user';
UPDATE public.vehicle_images SET image_identity_id = gen_random_uuid() WHERE label = 'keep has an identity';
UPDATE public.vehicle_images SET created_at = '2026-12-11 00:00+00' WHERE label = 'keep other day';
CREATE TABLE public.start AS SELECT * FROM public.vehicle_images;

\set count `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql count`
\set count_both `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql count --rule both`
\set count_b `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql count --rule B`
\set both `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write --rule both`
\set two `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write --batch 2`
\set all `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write`
\set b `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write --rule B`
\set undo `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write --undo`
\set undo_b `python3 scripts/photo-date-corrections/clear_load_dates.py --day 2026-12-10 --print-sql write --undo --rule B`

CREATE FUNCTION public.ok(p_what text, p_ok boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', p_what; END IF; END $$;

SELECT ok('the writer is the body the script expects', md5(prosrc) = '7e5996fceb104fcd44950faf6f3d8476')
  FROM pg_proc WHERE proname = 'correct_image_provenance' \g /dev/null
:count \gset d_
SELECT ok('dry run counts rule A by default', :d_a = 3) \g /dev/null
:count_both \gset n_
SELECT ok('dry run counts both, and rule B without a capture apart', :n_a = 3 AND :n_b = 2 AND :n_b_no_capture = 6) \g /dev/null
:count_b \gset nb_
SELECT ok('dry run of rule B counts the same', :nb_b = 2 AND :nb_b_no_capture = 6) \g /dev/null
BEGIN; :both \gset w_
SELECT ok('--rule both writes A and captured B only', :w_corrected = 5 AND
  (SELECT bool_and((taken_at IS NULL) = (label LIKE 'clear%')) FROM public.vehicle_images)) \g /dev/null
ROLLBACK;
SELECT ok('dry run writes nothing', NOT EXISTS (TABLE public.vehicle_images EXCEPT TABLE public.start)) \g /dev/null

BEGIN; :two \gset w_
COMMIT;
SELECT ok('a batch of 2 writes 2', :w_corrected = 2 AND
  (SELECT count(*) = 2 FROM public.vehicle_images WHERE taken_at IS NULL)) \g /dev/null
BEGIN; :all \gset w_
COMMIT;
SELECT ok('the next batch writes the last rule A photo', :w_corrected = 1) \g /dev/null
SELECT ok('by default only rule A is cleared', bool_and((taken_at IS NULL) = (label LIKE 'clear A%'))) FROM public.vehicle_images \g /dev/null
SELECT ok('a rule B row is left exactly as it was', NOT EXISTS (
  (SELECT * FROM public.vehicle_images WHERE label LIKE 'clear B%') EXCEPT TABLE public.start)) \g /dev/null
BEGIN; :b \gset w_
COMMIT;
SELECT ok('--rule B writes the 2 rule B photos', :w_corrected = 2) \g /dev/null
SELECT ok('exactly the clear rows are empty', bool_and((taken_at IS NULL) = (label LIKE 'clear%'))) FROM public.vehicle_images \g /dev/null
SELECT ok('no kept row changed', NOT EXISTS (
  (SELECT * FROM public.vehicle_images WHERE label LIKE 'keep%') EXCEPT TABLE public.start)) \g /dev/null
SELECT ok('old value, reason, source and rule are on each photo', bool_and(
    c->>'original' = s.taken_at::text AND c->'corrected' = 'null' AND c->>'asserted_by' = 'photo-load-date-correction-v1'
    AND c->'source' ?& ARRAY['type', 'ref', 'reason'] AND c->'source'->>'rule' = substr(i.label, 7, 1)))
  FROM public.vehicle_images i JOIN public.start s USING (id), LATERAL (SELECT i.ai_scan_metadata->'provenance_corrections'->0 AS c) x
 WHERE i.label LIKE 'clear%' \g /dev/null
SELECT ok('other metadata stays', ai_scan_metadata->>'x' = '1') FROM public.vehicle_images WHERE label LIKE '%other metadata' \g /dev/null
BEGIN; :all \gset w_
COMMIT;
SELECT ok('a second run writes nothing', :w_corrected = 0) \g /dev/null

-- A photo someone else has corrected since is not ours to undo.
SELECT correct_image_provenance(ARRAY[id], 'taken_at', '2026-12-01', '{"type":"other"}', 'someone-else')
  FROM public.vehicle_images WHERE label = 'clear B 3 days' \g /dev/null
SELECT correct_image_provenance(ARRAY[id], 'taken_at', NULL, '{"type":"other"}', 'someone-else')
  FROM public.vehicle_images WHERE label = 'clear B 3 days' \g /dev/null
BEGIN; :undo \gset w_
COMMIT;
SELECT ok('the undo writes the 3 rule A photos', :w_corrected = 3) \g /dev/null
SELECT ok('the default undo leaves rule B', bool_and(taken_at IS NULL)) FROM public.vehicle_images WHERE label LIKE 'clear B%' \g /dev/null
BEGIN; :undo_b \gset w_
COMMIT;
SELECT ok('--undo --rule B writes the 1 that is still ours', :w_corrected = 1) \g /dev/null
SELECT ok('the undo restores every old value', bool_and(i.taken_at IS NOT DISTINCT FROM s.taken_at))
  FROM public.vehicle_images i JOIN public.start s USING (id) WHERE i.label <> 'clear B 3 days' \g /dev/null
SELECT ok('a later correction by someone else stands', taken_at IS NULL) FROM public.vehicle_images WHERE label = 'clear B 3 days' \g /dev/null
SELECT ok('both entries stay in the history', jsonb_array_length(ai_scan_metadata->'provenance_corrections') = 2)
  FROM public.vehicle_images WHERE label = 'clear A' \g /dev/null
BEGIN; :undo \gset w_
COMMIT;
SELECT ok('a second undo writes nothing', :w_corrected = 0) \g /dev/null
BEGIN; :all \gset w_
COMMIT;
SELECT ok('an undone photo is not corrected again', :w_corrected = 0) \g /dev/null
\echo 'clear_load_dates: ok'
