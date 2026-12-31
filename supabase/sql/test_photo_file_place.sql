-- Contract: 20261231142300_photo_file_place and 20261231193700_photo_file_place_every_photo. A photo whose file lands goes in line; files are handed out uploads first and
-- within the daily bytes; the way back, and a place the row lacks, are kept before a file may count as done; "clean" needs
-- the store's own word and no earlier version left; the file keeps its owner; only the owner reads the way back.
-- The taught functions are tested on their real bodies in test_wrong_byte_image_holds, test_library_file_keys (the Mac
-- intake and the phone's receipt) and test_receipt_file_content_key. Disposable PG17 only, invented rows only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION public.t_assert(cond boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label; END $$;
CREATE FUNCTION public.t_refused(p_sql text, p_like text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN false; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM LIKE p_like; END $$;
-- as Supabase does: new tables and functions are open until a migration closes them
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon, authenticated, service_role;

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3 RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, failure_is_signal boolean, status text DEFAULT 'active');
CREATE FUNCTION public.job_registry_register(text, text, text, int, int, numeric, interval, numeric, text, text, boolean, int, text) RETURNS void
  LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES ($1, $11) $$;
\ir fixtures/photo_file_place_around.sql

\set u '00000000-0000-4000-9000-00000000000a'
\set v '00000000-0000-4000-9000-00000000000b'
INSERT INTO auth.users VALUES (:'u'), (:'v');
INSERT INTO vehicles (id, is_public, deleted_at) VALUES ('c0000000-0000-4000-8000-000000000001', true, NULL),
  ('c0000000-0000-4000-8000-000000000002', false, NULL), ('c0000000-0000-4000-8000-000000000003', true, now());
CREATE FUNCTION public.t_id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.t_url(n int) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'https://x.supabase.co/storage/v1/object/public/vehicle-photos/f/' || n || '.jpg' $$;
CREATE FUNCTION public.t_sha(s text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT encode(sha256(convert_to(s, 'UTF8')), 'hex') $$;
CREATE FUNCTION public.t_no(p uuid) RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT right(p::text, 4)::int $$;

-- Photos stored before the line exists: 1, 2, 3 at one spot on the public car, 4 at another; 5 on a private car, 6 on a
-- deleted one; 7 another person's; 8 from a page; 9 without a file, of the same instant as 10; 10 shares the file of 1;
-- the store does not hold the file of 12.
INSERT INTO vehicle_images (id, user_id, image_url, file_hash, vehicle_id, is_external, latitude, longitude, created_at)
SELECT t_id(n), CASE WHEN n = 7 THEN :'v' ELSE :'u' END::uuid, CASE n WHEN 9 THEN '' WHEN 10 THEN t_url(1) ELSE t_url(n) END,
       t_sha('o' || CASE n WHEN 10 THEN 1 ELSE n END), ('c0000000-0000-4000-8000-00000000000' || CASE n WHEN 5 THEN 2 WHEN 6 THEN 3 ELSE 1 END)::uuid, n = 8,
       CASE WHEN n IN (1, 2, 3) THEN 1.001 WHEN n = 4 THEN 9 END, CASE WHEN n IN (1, 2, 3) THEN 2.001 WHEN n = 4 THEN 9 END,
       timestamptz '2026-01-01' + make_interval(hours => CASE WHEN n = 9 THEN 10 ELSE n END)
  FROM generate_series(1, 12) n;
INSERT INTO storage.objects (bucket_id, name, owner_id, metadata)
SELECT 'vehicle-photos', 'f/' || n || '.jpg', :'u', jsonb_build_object('size', 1000 * n, 'eTag', '"' || md5('o' || n) || '"', 'mimetype', 'image/jpeg', 'cacheControl', '3600')
  FROM generate_series(1, 11) n;

\ir ../migrations/20261231142300_photo_file_place.sql
\ir ../migrations/20261231142300_photo_file_place.sql
\ir ../migrations/20261231193700_photo_file_place_every_photo.sql
\ir ../migrations/20261231193700_photo_file_place_every_photo.sql
\ir ../migrations/20261231201500_photo_file_address_decodes.sql
\ir ../migrations/20261231201500_photo_file_address_decodes.sql
SELECT t_assert((SELECT count(*) FROM photo_file_place_work) = 0 AND (SELECT count(*) FROM cron.job) = 2
  AND (SELECT failure_is_signal FROM job_registry WHERE jobname = 'photo-file-place-watch')
  AND NOT (SELECT failure_is_signal FROM job_registry WHERE jobname = 'photo-file-place'), 'applied twice: two registered jobs, an empty line');
SELECT t_assert((SELECT config_value = '{"enabled": false, "daily_bytes": 5000000000}' FROM platform_config WHERE config_key = 'photo_file_place'), 'it starts switched off');
UPDATE platform_config SET config_value = config_value || '{"enabled": true}' WHERE config_key = 'photo_file_place';

-- who may do what
SELECT t_assert((SELECT count(*) = 12 AND bool_and(NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname LIKE 'photo\_file\_%' OR p.proname IN ('photo_copy_matches', 'photo_first_etag'))),
  'none of the twelve functions answers a visitor or a signed-in account');
SELECT t_assert(NOT has_table_privilege('anon', 'photo_file_place_cuts', 'SELECT') AND NOT has_table_privilege('anon', 'photo_file_place_work', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'photo_file_place_work', 'SELECT') AND has_column_privilege('authenticated', 'photo_file_place_cuts', 'cuts', 'SELECT')
  AND NOT has_column_privilege('authenticated', 'photo_file_place_cuts', 'latitude', 'SELECT') AND NOT has_column_privilege('anon', 'photo_file_place_cuts', 'cuts', 'SELECT')
  AND NOT has_table_privilege('service_role', 'photo_file_place_cuts', 'INSERT, UPDATE, DELETE, TRUNCATE')
  AND NOT has_table_privilege('service_role', 'photo_file_place_work', 'INSERT, UPDATE, DELETE, TRUNCATE')
  AND NOT has_table_privilege('authenticated', 'photo_file_place_cuts', 'INSERT, UPDATE, DELETE, TRUNCATE'), 'table grants');

-- a person's stored photos, by pages of three; two photos of one instant stand on two pages and both are seen
CREATE TEMP TABLE pages (n serial, r jsonb);
DO $$ DECLARE r jsonb := '{"next": {}}'; BEGIN
  FOR i IN 1..9 LOOP
    r := photo_file_place_look_back('00000000-0000-4000-9000-00000000000a', coalesce((r #>> '{next,before}')::timestamptz, now()), (r #>> '{next,before_id}')::uuid, 3);
    INSERT INTO pages (r) VALUES (r);
    EXIT WHEN r -> 'next' = 'null'::jsonb;
  END LOOP;
END $$;
SELECT t_assert((SELECT sum((r->>'seen')::int) = 11 AND sum((r->>'lined_up')::int) = 9 AND max(n) = 4 FROM pages), 'four pages: eleven photos seen, nine lined up');
SELECT t_assert((SELECT array_agg(t_no(image_id) ORDER BY t_no(image_id)) = '{1,2,3,4,5,6,10,11,12}' AND bool_and(NOT is_upload AND state = 'waiting') FROM photo_file_place_work),
  'not the page''s photo, not the one without a file, not another person''s');
SELECT t_assert((SELECT array_agg(t_no(image_id) ORDER BY t_no(image_id)) = '{1,2,3,4,10,11,12}' FROM photo_file_place_work WHERE on_public_car), 'on a public car: not a private one, not a deleted one');
SELECT t_assert((photo_file_place_look_back(:'u') ->> 'lined_up')::int = 0, 'a second look adds nothing');

-- a file that lands goes in line, due ten minutes later
INSERT INTO vehicle_images (id, user_id, image_url, is_external) VALUES (t_id(20), :'u', t_url(20), false), (t_id(21), :'u', t_url(21), true),
  (t_id(22), NULL, t_url(22), false), (t_id(23), :'u', '', false), (t_id(24), :'u', 'https://example.test/24.jpg', false);
SELECT t_assert((SELECT array_agg(t_no(image_id)) = '{20}' AND bool_and(due_at BETWEEN now() + interval '9 minutes' AND now() + interval '10 minutes')
  FROM photo_file_place_work WHERE is_upload), 'landed: not a page''s photo, not one with nobody behind it, not one stored elsewhere');
UPDATE vehicle_images SET image_url = t_url(23) WHERE id = t_id(23);
UPDATE vehicle_images SET image_url = image_url, file_hash = 'x' WHERE id = t_id(1);
SELECT t_assert((SELECT is_upload FROM photo_file_place_work WHERE image_id = t_id(23)) AND NOT (SELECT is_upload FROM photo_file_place_work WHERE image_id = t_id(1)),
  'a file that comes later is a landing; the same address again is not');
UPDATE vehicle_images SET file_hash = t_sha('o1') WHERE id = t_id(1);
ALTER TABLE photo_file_place_work RENAME TO t_away;
INSERT INTO vehicle_images (id, user_id, image_url) VALUES (t_id(25), :'u', t_url(25));
ALTER TABLE t_away RENAME TO photo_file_place_work;
SELECT t_assert(EXISTS (SELECT FROM vehicle_images WHERE id = t_id(25)), 'an upload is never refused for this');

-- handing out: uploads first, then a public car, then the most photographed spot; each file once
INSERT INTO storage.objects (bucket_id, name, owner_id, metadata) VALUES ('vehicle-photos', 'f/20.jpg', :'u', '{"size": 20000, "eTag": "\"x-2\"", "mimetype": "image/heic", "cacheControl": "3600"}');
UPDATE photo_file_place_work SET due_at = now() - interval '1 minute' WHERE image_id = t_id(20);
SET ROLE service_role;
CREATE TEMP TABLE handed AS SELECT row_number() OVER () AS n, x.* FROM photo_file_place_next(4) x;
RESET ROLE;
SELECT t_assert((SELECT object_name FROM handed WHERE n = 1) = 'f/20.jpg'
  AND (SELECT array_agg(object_name ORDER BY object_name) FROM handed WHERE n > 1) = '{f/1.jpg,f/2.jpg,f/3.jpg}', 'the order');
SELECT t_assert((SELECT byte_size = 1000 AND content_type = 'image/jpeg' AND cache_control = '3600' AND etag = '"' || md5('o1') || '"' AND row_has_place FROM handed WHERE object_name = 'f/1.jpg')
  AND NOT (SELECT row_has_place FROM handed WHERE n = 1), 'what is handed out with a file');
SELECT t_assert((SELECT count(*) = 5 AND sum(bytes_read) = 26000 AND min(attempts) = 1 AND min(due_at) > now() + interval '59 minutes' FROM photo_file_place_work WHERE read_at IS NOT NULL),
  'a claim is spent, counts a file''s bytes once, and comes back in an hour');
CREATE TEMP TABLE rest AS SELECT * FROM photo_file_place_next(20);
SELECT t_assert((SELECT array_agg(object_name ORDER BY object_name) FROM rest) = '{f/11.jpg,f/12.jpg,f/4.jpg,f/5.jpg,f/6.jpg}'
  AND (SELECT byte_size IS NULL FROM rest WHERE object_name = 'f/12.jpg'), 'the others, none twice; a file the store does not hold has no size');

-- the daily bytes hold back stored photos, never an upload; switched off, nothing is handed out
UPDATE photo_file_place_work SET due_at = now() - interval '1 minute', attempts = 0;
UPDATE platform_config SET config_value = '{"enabled": true, "daily_bytes": 100}' WHERE config_key = 'photo_file_place';
SELECT t_assert((SELECT array_agg(object_name ORDER BY object_name) FROM photo_file_place_next(20)) = '{f/20.jpg,f/23.jpg}', 'over the daily bytes: uploads only');
UPDATE platform_config SET config_value = '{"enabled": false, "daily_bytes": 5000000000}' WHERE config_key = 'photo_file_place';
UPDATE photo_file_place_work SET due_at = now() - interval '1 minute', attempts = 0;
SELECT t_assert((SELECT count(*) FROM photo_file_place_next(20)) = 0, 'switched off');
UPDATE platform_config SET config_value = '{"enabled": true, "daily_bytes": 5000000000}' WHERE config_key = 'photo_file_place';
UPDATE storage.objects SET metadata = metadata || '{"size": 45000000}' WHERE name IN ('f/20.jpg', 'f/1.jpg');
SELECT t_assert((SELECT array_agg(object_name) FROM photo_file_place_next(20)) = '{f/20.jpg}', 'a run stops at about 40 MB, and a larger file goes alone');
UPDATE storage.objects SET metadata = metadata || jsonb_build_object('size', CASE name WHEN 'f/1.jpg' THEN 1000 ELSE 20000 END) WHERE name IN ('f/20.jpg', 'f/1.jpg');

-- keeping: only for the file the store holds now; a place the row lacks goes there, never on another photo's row
CREATE FUNCTION public.t_read(n int, was text DEFAULT 'AAEC') RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('original_sha256', t_sha('o' || n), 'clean_sha256', t_sha('c' || n), 'original_etag', '"' || md5('o' || n) || '"', 'clean_md5', md5('c' || n),
    'byte_size', 1000 * n, 'latitude', 12.5, 'longitude', -45.26, 'cuts', jsonb_build_array(jsonb_build_object('at', 40, 'was', was))) $$;
INSERT INTO vehicle_images (id, user_id, image_url, file_hash) VALUES (t_id(51), :'u', t_url(5), t_sha('another')), (t_id(52), :'u', t_url(5), NULL), (t_id(53), :'v', t_url(5), NULL), (t_id(55), :'u', t_url(5), NULL);
CREATE OR REPLACE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS 'SELECT $1 = public.t_id(55)';
SET ROLE service_role;
SELECT t_assert(t_refused($q$SELECT photo_file_place_keep('vehicle-photos', 'f/5.jpg', t_read(4))$q$, '%no longer the one%'), 'another file than the stored one is refused');
SELECT t_assert(t_refused($q$SELECT photo_file_place_keep('vehicle-photos', 'f/99.jpg', t_read(5))$q$, '%not in line%'), 'a file nobody lined up is refused');
SELECT photo_file_place_keep('vehicle-photos', 'f/5.jpg', t_read(5));
SELECT photo_file_place_keep('vehicle-photos', 'f/5.jpg', t_read(5));
SELECT t_assert(t_refused($q$SELECT photo_file_place_keep('vehicle-photos', 'f/5.jpg', t_read(5, 'AAED'))$q$, '%other bytes%'), 'the same file with other cuts is refused');
SELECT photo_file_place_keep('vehicle-photos', 'f/1.jpg', t_read(1));
RESET ROLE;
SELECT t_assert((SELECT count(*) = 2 AND bool_and(user_id = :'u') FROM photo_file_place_cuts), 'one record per file, its owner''s');
SELECT t_assert((SELECT count(*) = 3 FROM vehicle_images WHERE id IN (t_id(5), t_id(52), t_id(10)) AND latitude = 12.5 AND longitude = -45.26), 'the place is on the rows that had none');
SELECT t_assert((SELECT bool_and(latitude IS NULL) FROM vehicle_images WHERE id IN (t_id(51), t_id(53), t_id(55))), 'not on a row of other bytes, not on another person''s, not on one held as wrong');
SELECT t_assert((SELECT latitude = 1.001 FROM vehicle_images WHERE id = t_id(1)), 'a place that is there is never changed');

-- settling: clean only when the store holds the new file
SET ROLE service_role;
SELECT t_assert(NOT photo_file_place_settle('vehicle-photos', 'f/5.jpg', 'clean'), 'the old file is still there: not clean');
RESET ROLE;
SELECT t_assert((SELECT state = 'waiting' FROM photo_file_place_work WHERE image_id = t_id(5)), 'and nothing changed');
UPDATE storage.objects SET metadata = metadata || jsonb_build_object('eTag', '"' || md5('c5') || '"') WHERE name = 'f/5.jpg';
SELECT t_assert(photo_file_place_settle('vehicle-photos', 'f/5.jpg', 'clean'), 'by its fingerprint');
SELECT t_assert((SELECT count(*) = 5 AND bool_and(state = 'clean' AND settled_at IS NOT NULL) FROM photo_file_place_work WHERE object_name = 'f/5.jpg'), 'every row of the file');
SELECT photo_file_place_settle('vehicle-photos', 'f/5.jpg', 'no_place');
SELECT t_assert((SELECT bool_and(state = 'clean') FROM photo_file_place_work WHERE object_name = 'f/5.jpg'), 'a second reading finds none in a clean file: it stays clean');
UPDATE storage.objects SET metadata = metadata || '{"eTag": "\"abc-2\""}' WHERE name = 'f/1.jpg';
SELECT t_assert(NOT photo_file_place_settle('vehicle-photos', 'f/1.jpg', 'clean') AND NOT photo_file_place_settle('vehicle-photos', 'f/1.jpg', 'clean', NULL, NULL, t_sha('o1'))
  AND photo_first_etag('vehicle-photos', 'f/1.jpg', '"abc-2"') = '"abc-2"'
  AND photo_file_place_settle('vehicle-photos', 'f/1.jpg', 'clean', NULL, NULL, t_sha('c1')), 'stored in parts: by the hash of the file read back');
SELECT t_assert(photo_first_etag('vehicle-photos', 'f/1.jpg', '"abc-2"') = '"' || md5('o1') || '"' AND photo_first_etag('vehicle-photos', 'f/1.jpg', '"abd-2"') = '"abd-2"'
  AND (SELECT clean_etag = '"' || md5('c5') || '"' FROM photo_file_place_cuts WHERE object_name = 'f/5.jpg'), 'then the store''s own fingerprint of it leads back to the file that landed');
SELECT photo_file_place_settle('vehicle-photos', 'f/2.jpg', 'no_place', NULL, 512), photo_file_place_settle('vehicle-photos', 'f/3.jpg', 'waiting', 'stopped');
SELECT t_assert((SELECT state = 'no_place' AND bytes_read = 512 FROM photo_file_place_work WHERE image_id = t_id(2)), 'a file that names no place, at what it cost');
SELECT t_assert((SELECT state = 'waiting' AND reason = 'stopped' AND settled_at IS NULL FROM photo_file_place_work WHERE image_id = t_id(3)), 'a try that failed stays in line');

-- another row for a file that is done: no reading, and that row gets the place too
INSERT INTO vehicle_images (id, user_id, image_url, file_hash) VALUES (t_id(54), :'u', t_url(5), t_sha('o5'));
UPDATE photo_file_place_work SET due_at = CASE WHEN image_id = t_id(54) THEN now() - interval '1 minute' ELSE now() + interval '1 day' END;
SELECT t_assert((SELECT count(*) FROM photo_file_place_next(20)) = 0, 'nothing to read');
SELECT t_assert((SELECT state = 'clean' FROM photo_file_place_work WHERE image_id = t_id(54)) AND (SELECT latitude = 12.5 FROM vehicle_images WHERE id = t_id(54)), 'settled from the record');

-- five tries, then left alone; the watch speaks for uploads only, and not for a file that never arrived
SELECT t_assert(photo_file_place_watch() = '{"late": 0, "left_alone_today": 0}', 'nothing late');
UPDATE photo_file_place_work SET attempts = 5, due_at = now() - interval '1 minute' WHERE image_id = t_id(3);
SELECT t_assert((SELECT count(*) FROM photo_file_place_next(20)) = 0, 'not handed out a sixth time');
SELECT t_assert((SELECT state = 'left_alone' AND reason = 'stopped, five tries' FROM photo_file_place_work WHERE image_id = t_id(3)), 'left alone after five tries');
SELECT t_assert(photo_file_place_watch() IS NOT NULL, 'a stored photo left alone is not the watch''s news');
UPDATE photo_file_place_work SET added_at = now() - interval '25 hours', reason = 'no stored file' WHERE image_id = t_id(20);
SELECT t_assert(photo_file_place_watch() IS NOT NULL, 'nor is an upload whose file never arrived');
UPDATE photo_file_place_work SET reason = NULL WHERE image_id = t_id(20);
SELECT t_assert(t_refused('SELECT photo_file_place_watch()', '%1 uploads waited%'), 'an upload that waited a day is');
UPDATE photo_file_place_work SET state = 'left_alone', settled_at = now() WHERE image_id = t_id(20);
SELECT t_assert(t_refused('SELECT photo_file_place_watch()', '%1 were left alone%'), 'and one left alone today');

-- the way back is its owner's alone
SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-9000-00000000000a"}', false);
SELECT t_assert((SELECT count(*) FROM photo_file_place_cuts) = 2, 'its owner reads it');
SELECT set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-9000-00000000000b"}', false);
SELECT t_assert((SELECT count(*) FROM photo_file_place_cuts) = 0, 'nobody else does');
RESET ROLE;

-- the two questions, also after a second pass over the same file
INSERT INTO photo_file_place_cuts (bucket_id, object_name, original_sha256, clean_sha256, user_id, original_etag, clean_md5, byte_size, cuts)
VALUES ('vehicle-photos', 'f/5.jpg', t_sha('c5'), t_sha('d5'), :'u', '"' || md5('c5') || '"', md5('d5'), 5000, '[{"at": 90, "was": "AA=="}]');
SELECT t_assert(photo_copy_matches(t_sha('o5'), t_sha('o5')) AND photo_copy_matches(t_sha('c5'), t_sha('o5')) AND photo_copy_matches(t_sha('d5'), t_sha('o5'))
  AND photo_copy_matches(upper(t_sha('c5')), upper(t_sha('o5'))) AND NOT photo_copy_matches(t_sha('c5'), t_sha('o1')) AND NOT photo_copy_matches(t_sha('o5'), t_sha('c5'))
  AND NOT photo_copy_matches(NULL, t_sha('o5')) AND NOT photo_copy_matches(t_sha('o5'), NULL), 'which photo a stored file is');
SELECT t_assert(photo_first_etag('vehicle-photos', 'f/5.jpg', '"' || md5('d5') || '"') = '"' || md5('o5') || '"'
  AND photo_first_etag('vehicle-photos', 'f/4.jpg', '"' || md5('c5') || '"') = '"' || md5('c5') || '"'
  AND photo_first_etag('vehicle-photos', 'f/5.jpg', NULL) IS NULL, 'the fingerprint a file landed with');

-- The store keeps what is replaced: a file is its current version, and it is done only when nothing earlier is left.
UPDATE storage.objects SET owner = :'u', version = 'first' WHERE name = 'f/11.jpg';
SELECT photo_file_place_keep('vehicle-photos', 'f/11.jpg', t_read(11));
UPDATE storage.objects SET archived_at = now() - interval '1 minute' WHERE name = 'f/11.jpg';
INSERT INTO storage.objects (bucket_id, name, version, archived_at, is_delete_marker, metadata) VALUES
  ('vehicle-photos', 'f/11.jpg', 'marker', now() - interval '2 minutes', true, NULL),
  ('vehicle-photos', 'f/11.jpg', 'older', now() - interval '3 minutes', false, '{"size": 7, "eTag": "\"o\""}'),
  ('vehicle-images', 'f/11.jpg', 'elsewhere', now(), false, '{"size": 7, "eTag": "\"o\""}'),
  ('vehicle-photos', 'f/11.jpg', 'second', NULL, false, jsonb_build_object('size', 11000, 'eTag', '"' || md5('c11') || '"', 'mimetype', 'image/jpeg', 'cacheControl', '3600'));
UPDATE photo_file_place_work SET due_at = CASE WHEN image_id = t_id(11) THEN now() - interval '1 minute' ELSE now() + interval '1 day' END;
CREATE TEMP TABLE versions AS SELECT * FROM photo_file_place_next(20);
SELECT t_assert((SELECT count(*) = 1 AND bool_and(byte_size = 11000 AND etag = '"' || md5('c11') || '"') FROM versions), 'four versions: handed out once, as the current one, and not taken as done');
SELECT t_assert(t_refused($q$SELECT photo_file_place_keep('vehicle-photos', 'f/11.jpg', t_read(11))$q$, '%no longer the one%'), 'a version that was replaced is not the stored file');
SELECT t_assert((SELECT owner = :'u' AND owner_id = :'u' FROM storage.objects WHERE version = 'second'), 'a run that stopped after the replacement: its owner is back');
UPDATE storage.objects SET owner = NULL, owner_id = NULL WHERE version = 'second';
SET ROLE service_role;
SELECT t_assert(photo_file_place_replaced('vehicle-photos', 'f/11.jpg') = '{older,first}', 'the earlier versions, oldest first, without markers or another bucket''s');
RESET ROLE;
SELECT t_assert((SELECT owner = :'u' AND owner_id = :'u' FROM storage.objects WHERE version = 'second') AND (SELECT owner_id IS NULL FROM storage.objects WHERE version = 'older'),
  'and the owner is put back, on the current one only');
SELECT t_assert(NOT photo_file_place_settle('vehicle-photos', 'f/11.jpg', 'clean') AND NOT photo_file_place_settle('vehicle-photos', 'f/11.jpg', 'no_place')
  AND photo_file_place_settle('vehicle-photos', 'f/11.jpg', 'waiting', 'stopped'), 'not done while the store keeps an earlier version');
SELECT t_assert((SELECT state = 'waiting' FROM photo_file_place_work WHERE image_id = t_id(11)), 'it stays in line');
DELETE FROM storage.objects WHERE bucket_id = 'vehicle-photos' AND version IN ('older', 'first');   -- the store moved them away
UPDATE storage.objects SET owner = NULL, owner_id = NULL WHERE version = 'second';
SELECT t_assert(photo_file_place_settle('vehicle-photos', 'f/11.jpg', 'clean'), 'done when nothing earlier is left');
SELECT t_assert((SELECT owner_id = :'u' FROM storage.objects WHERE version = 'second'), 'with its owner');

-- exactly the owner it had: none stays none, and somebody else's later upload is theirs
UPDATE storage.objects SET owner_id = NULL WHERE name = 'f/4.jpg';
SELECT photo_file_place_keep('vehicle-photos', 'f/4.jpg', t_read(4));
SELECT t_assert(photo_file_place_replaced('vehicle-photos', 'f/4.jpg') IS NULL AND (SELECT owner IS NULL AND owner_id IS NULL FROM storage.objects WHERE name = 'f/4.jpg'), 'a file without an owner stays without one');
UPDATE storage.objects SET owner_id = :'v' WHERE version = 'second';
SELECT photo_file_place_replaced('vehicle-photos', 'f/11.jpg');
SELECT t_assert((SELECT owner_id = :'v' FROM storage.objects WHERE version = 'second'), 'an owner that is there is not changed');

-- a file that was deleted is not there, whatever the store still keeps of it
UPDATE storage.objects SET archived_at = now() WHERE version = 'second';
INSERT INTO storage.objects (bucket_id, name, version, is_delete_marker) VALUES ('vehicle-photos', 'f/11.jpg', 'gone', true);
UPDATE photo_file_place_work SET state = 'waiting', due_at = now() - interval '1 minute' WHERE image_id = t_id(11);
SELECT t_assert((SELECT count(*) = 1 AND bool_and(byte_size IS NULL) FROM photo_file_place_next(20)), 'a deleted file has no size');
SELECT t_assert((SELECT owner_id IS NULL FROM storage.objects WHERE version = 'gone'), 'and its marker gets no owner');

-- photos by their id: 70 and 75 name nobody, 71 and 76 are marked external and 76 is the file of 75; 72 is stored elsewhere, the store does not hold 73
INSERT INTO vehicle_images (id, user_id, image_url, is_external, vehicle_id) VALUES (t_id(70), NULL, t_url(70), false, 'c0000000-0000-4000-8000-000000000001'),
  (t_id(71), :'u', t_url(71), true, NULL), (t_id(72), NULL, 'https://example.test/72.jpg', false, NULL), (t_id(73), NULL, t_url(73), false, NULL),
  (t_id(75), NULL, t_url(75), false, NULL), (t_id(76), :'u', t_url(75), true, NULL);
INSERT INTO storage.objects (bucket_id, name, metadata)
SELECT 'vehicle-photos', 'f/' || n || '.jpg', jsonb_build_object('size', 1000 * n, 'eTag', '"' || md5('o' || n) || '"', 'mimetype', 'image/jpeg', 'cacheControl', '3600') FROM unnest('{70,71,75}'::int[]) n;
SELECT t_assert(NOT EXISTS (SELECT FROM photo_file_place_work WHERE image_id IN (t_id(70), t_id(71), t_id(75), t_id(76))), 'fixture: none of them goes in line by itself');
SET ROLE service_role;
SELECT t_assert(photo_file_place_line_up_photos(ARRAY[t_id(70), t_id(71), t_id(72), t_id(73), t_id(75), t_id(76), t_id(5)]) = 4
  AND photo_file_place_line_up_photos(ARRAY[t_id(70)]) = 0 AND photo_file_place_line_up_photos('{}') = 0, 'whoever the row names, once, and only a file the store holds');
SELECT photo_file_place_keep('vehicle-photos', 'f/70.jpg', t_read(70)), photo_file_place_keep('vehicle-photos', 'f/75.jpg', t_read(75));
RESET ROLE;
SELECT t_assert((SELECT user_id IS NULL AND on_public_car AND NOT is_upload AND state = 'waiting' FROM photo_file_place_work WHERE image_id = t_id(70))
  AND (SELECT user_id IS NULL FROM photo_file_place_cuts WHERE object_name = 'f/70.jpg') AND (SELECT user_id = :'u' FROM photo_file_place_cuts WHERE object_name = 'f/75.jpg'),
  'nobody is claimed; a file two rows share is kept for the one that names an account');
SELECT t_assert((SELECT array_agg(t_no(id)) = '{76}' FROM vehicle_images WHERE id IN (t_id(70), t_id(75), t_id(76)) AND (latitude IS NOT NULL OR longitude IS NOT NULL))
  AND (SELECT latitude = 12.5 AND longitude = -45.26 FROM photo_file_place_cuts WHERE object_name = 'f/70.jpg'), 'a row that names nobody gets no place; it stays with the way back');
UPDATE photo_file_place_work SET due_at = CASE WHEN user_id IS NULL THEN now() - interval '1 minute' ELSE now() + interval '1 day' END;
SELECT t_assert((SELECT array_agg(object_name) FROM photo_file_place_next(20)) = '{f/70.jpg,f/75.jpg}', 'they are handed out like the others');
SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-9000-00000000000a"}', false);
SELECT t_assert((SELECT count(*) FROM photo_file_place_cuts WHERE object_name = 'f/75.jpg') = 1 AND (SELECT count(*) FROM photo_file_place_cuts WHERE object_name = 'f/70.jpg') = 0,
  'a way back that names nobody is read by no account');
RESET ROLE;

-- an address writes some characters of a name in code; the store knows the name itself
SELECT t_assert((SELECT count(*) = 5 AND bool_and(a.bucket_id = 'b' AND a.object_name = x.name) FROM (VALUES ('a%20b/c.jpg', 'a b/c.jpg'), ('caf%C3%A9%20%281%29.jpg', 'café (1).jpg'),
    ('100%25.jpg', '100%.jpg'), ('50%.jpg', '50%.jpg'), ('plain-1.jpg', 'plain-1.jpg')) x(coded, name) CROSS JOIN LATERAL photo_file_address('https://x.supabase.co/storage/v1/object/public/b/' || x.coded || '?v=%20') a),
  'the store''s own name, whatever the address writes in code');
INSERT INTO vehicle_images (id, user_id, image_url, is_external) VALUES (t_id(80), NULL, 'https://x.supabase.co/storage/v1/object/public/vehicle-photos/f/8%200.jpg', false),
  (t_id(81), :'u', 'https://x.supabase.co/storage/v1/object/public/vehicle-photos/f/8%201.jpg', true);
INSERT INTO storage.objects (bucket_id, name, metadata) VALUES ('vehicle-photos', 'f/8 0.jpg', '{"size": 8, "eTag": "\"e80\""}'), ('vehicle-photos', 'f/8 1.jpg', '{"size": 8, "eTag": "\"e81\""}');
SELECT photo_file_place_line_up_photos(ARRAY[t_id(80)]);
SELECT t_assert((SELECT object_name = 'f/8 0.jpg' FROM photo_file_place_work WHERE image_id = t_id(80)), 'such a photo goes in line under that name');
INSERT INTO photo_file_place_work (image_id, user_id, bucket_id, object_name, attempts, due_at) VALUES (t_id(81), :'u', 'vehicle-photos', 'f/8%201.jpg', 2, now() + interval '4 hours');
\ir ../migrations/20261231201500_photo_file_address_decodes.sql
SELECT t_assert((SELECT object_name = 'f/8 1.jpg' AND attempts = 0 AND due_at <= now() FROM photo_file_place_work WHERE image_id = t_id(81)), 'and one that waited under the coded name goes on under its own');
DELETE FROM photo_file_place_work WHERE image_id IN (t_id(80), t_id(81));

-- files that were done before the store's fingerprint was noted get it from the store, those that are not done do not
UPDATE storage.objects SET metadata = metadata || jsonb_build_object('eTag', '"' || md5('c75') || '"') WHERE name = 'f/75.jpg';
SELECT t_assert(photo_file_place_settle('vehicle-photos', 'f/75.jpg', 'clean'), 'fixture: 75 is done');
UPDATE storage.objects SET metadata = metadata || jsonb_build_object('size', CASE name WHEN 'f/5.jpg' THEN 5000 ELSE 7 END) WHERE name IN ('f/5.jpg', 'f/75.jpg');   -- another file lies at 75 by now
UPDATE photo_file_place_cuts SET clean_etag = NULL;
\ir ../migrations/20261231193700_photo_file_place_every_photo.sql
SELECT t_assert((SELECT clean_etag FROM photo_file_place_cuts WHERE object_name = 'f/1.jpg') = '"abc-2"' AND (SELECT count(*) FROM photo_file_place_cuts WHERE clean_etag IS NOT NULL) = 1,
  'only where the file is done, of the same length, and has one record');

-- a taught function this file was not written for stops the whole migration
CREATE OR REPLACE FUNCTION public.receipt_file_content_key(text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN RETURN 'something else'; END $$;
DELETE FROM platform_config;
\set ON_ERROR_STOP off
\ir ../migrations/20261231142300_photo_file_place.sql
\set ON_ERROR_STOP on
SELECT t_assert(NOT EXISTS (SELECT FROM platform_config), 'a drifted function stops the migration');
INSERT INTO platform_config (config_key, config_value) VALUES ('photo_file_place', '{"enabled": true, "daily_bytes": 5000000000}');
UPDATE photo_file_place_work SET state = 'waiting', attempts = 0, due_at = now() - interval '1 minute' WHERE image_id = t_id(6);
SELECT t_assert((SELECT count(*) FROM photo_file_place_next(20)) = 1, 'before the undo a file is handed out');
UPDATE photo_file_place_work SET due_at = now() - interval '1 minute' WHERE image_id = t_id(6);

-- undo of the third file: the name as the address writes it
\ir ../rollbacks/20261231201500_photo_file_address_decodes_down.sql
SELECT t_assert((SELECT object_name = 'a%20b.jpg' FROM photo_file_address('https://x.supabase.co/storage/v1/object/public/b/a%20b.jpg')), 'as it was before');

-- undo of the second file: what names nobody leaves the line, its way back stays, and the store's fingerprint is still known
\ir ../rollbacks/20261231193700_photo_file_place_every_photo_down.sql
SELECT t_assert(to_regprocedure('public.photo_file_place_line_up_photos(uuid[])') IS NULL AND NOT EXISTS (SELECT FROM photo_file_place_work WHERE user_id IS NULL AND state = 'waiting')
  AND (SELECT count(*) FROM photo_file_place_cuts WHERE user_id IS NULL) = 1 AND photo_first_etag('vehicle-photos', 'f/1.jpg', '"abc-2"') = '"' || md5('o1') || '"', 'the way back outlives the line');

-- undo: the line stops; the way back and the two questions stay
\ir ../rollbacks/20261231142300_photo_file_place_down.sql
INSERT INTO vehicle_images (id, user_id, image_url) VALUES (t_id(60), :'u', t_url(60));
SELECT t_assert(NOT EXISTS (SELECT FROM cron.job) AND NOT EXISTS (SELECT FROM photo_file_place_work WHERE image_id = t_id(60)) AND (SELECT count(*) FROM photo_file_place_next(20)) = 0
  AND (SELECT count(*) FROM photo_file_place_cuts) = 7 AND photo_copy_matches(t_sha('c5'), t_sha('o5')), 'undo stops the line and keeps the way back');
SELECT 'test_photo_file_place: ok' AS result;
