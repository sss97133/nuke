-- Fresh local PG17. Use the same relation types as test_deferred_photo_rendition
-- and materialize an isolated phone source fixture as in test_capture_upload_appearance.
-- The two writers below are the real owners. No production data or network.
\set ON_ERROR_STOP on
\set types `sed -e '/^\\set /d' -e '/^CREATE TABLE timeline_events/,$d' -e 's/^CREATE TABLE vehicle_images(/CREATE TABLE phone_shape(/' supabase/sql/test_deferred_photo_rendition.sql`
SELECT :'types' \gexec
\set helpers `sed -n '/^CREATE FUNCTION t_assert/,/^-- Current behavior/{ /^-- Current behavior/!p; }' supabase/sql/test_deferred_photo_rendition.sql`
SELECT :'helpers' \gexec
\set library `sed '/^BEGIN;/,$d' supabase/sql/fixtures/image_identity_before.sql`
SELECT :'library' \gexec
CREATE TABLE file_keys AS
SELECT name, uid, sha, h, app, phone, fixture_library(23) || jsonb_build_object(
   'content_sha256',sha,'library_object_md5',h,'storage_path',app,
   'exif_data',jsonb_build_object('uuid',md5(name||'Mac')::uuid),
   'image_url','https://example.invalid/'||app, 'source_identifier',md5(name||'Mac')::uuid) AS payload
FROM unnest(ARRAY['mac','phone','held','stale','split','invalid','wrong','simultaneous','reversed','legacy','separate','foreign','cleaned','cleaned_first']) name
CROSS JOIN LATERAL (SELECT (fixture_library(23)->>'user_id')::uuid uid,
  repeat(md5('sha'||name),2) sha, md5('md5'||name) h) x
CROSS JOIN LATERAL (SELECT 'users/'||uid||CASE WHEN name IN ('mac','reversed') THEN '/iphoto-intake/'||sha||'.png'
    ELSE '/photo-sync/'||sha||'/'||md5(name||'Mac')::uuid||'.jpg' END app,
  'users/'||upper(uid::text)||'/capture-relay/'||sha||'/file.jpg' phone) y;

CREATE TABLE public.vehicle_images AS
SELECT (jsonb_populate_record(null::phone_shape,jsonb_build_object(
   'id',md5(name)::uuid,'user_id',uid,'source','capture_relay_ios',
   'image_url','https://example.invalid/'||phone,'storage_path',phone,'file_size',12345,
   'file_hash',CASE WHEN name='wrong' THEN repeat('b',64) ELSE sha END,
   'exif_data',jsonb_build_object('uuid',md5(name||'phone')::uuid),
   'is_superseded',false,'is_external',true))).*
FROM file_keys;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id), ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ALTER COLUMN is_superseded SET DEFAULT false;
CREATE FUNCTION vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS $$SELECT false$$;
\set writer `sed -n '/^CREATE OR REPLACE FUNCTION public.ingest_image_identity_first/,/^CREATE OR REPLACE FUNCTION public.auto_group_photos_into_events/{ /^CREATE OR REPLACE FUNCTION public.auto_group_photos_into_events/!p; }; /^REVOKE ALL ON FUNCTION public.ingest_image_identity_first/p; /^GRANT EXECUTE ON FUNCTION public.ingest_image_identity_first/p' supabase/migrations/20261115182056_retained_preview_ingestion.sql`
SELECT :'writer' \gexec
\ir ../migrations/20261213043250_image_identity_custody.sql
ALTER TABLE public.image_identities ADD COLUMN content_hash_md5 text;
CREATE UNIQUE INDEX idx_image_identities_md5 ON public.image_identities(content_hash_md5)
  WHERE content_hash_md5 IS NOT NULL;
ALTER TABLE public.image_appearances ADD COLUMN seen_at timestamptz;
CREATE SCHEMA storage;
CREATE TABLE storage.objects(bucket_id text,name text,owner_id text,metadata jsonb,PRIMARY KEY(bucket_id,name));
CREATE TABLE public.capture_upload_status(image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id),
  user_id uuid NOT NULL,storage_path text,stage text DEFAULT 'uploaded',created_at timestamptz DEFAULT now());
\ir ../migrations/20261213031954_capture_appearance.sql
\ir ../migrations/20261213092440_library_file_keys.sql
\ir ../migrations/20261213092440_library_file_keys.sql

INSERT INTO storage.objects
  SELECT 'vehicle-photos',app,NULL,jsonb_build_object('size',12345,'eTag','"'||h||'"') FROM file_keys
  UNION ALL SELECT 'vehicle-photos',phone,uid::text,jsonb_build_object('size',12345,'eTag',h) FROM file_keys;
CREATE FUNCTION deliver(test_name text) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO capture_upload_status(image_id,user_id,storage_path)
  SELECT md5(name)::uuid,uid,phone FROM file_keys WHERE name=test_name RETURNING appearance_id
$$;
CREATE FUNCTION import_file(test_name text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT ingest_image_identity_first(payload) FROM file_keys WHERE name=test_name
$$;
CREATE FUNCTION one_file(test_name text) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*)=1 AND bool_and(k.first_seen_source=CASE WHEN test_name IN ('mac','reversed') THEN 'iphoto' ELSE 'capture_relay_ios' END
      AND k.content_hash_md5=f.h AND k.content_hash_sha256=f.sha AND k.photographer_id IS NULL
      AND (k.first_seen_source<>'capture_relay_ios' OR (k.gps_latitude IS NULL AND k.gps_longitude IS NULL AND k.taken_at IS NULL))
      AND (SELECT count(*)=2 AND count(DISTINCT a.source_type)=2 AND count(DISTINCT a.seen_by)=1
        FROM image_appearances a WHERE a.image_identity_id=k.id AND a.content_hash=f.sha)
      AND EXISTS(SELECT FROM capture_upload_status s JOIN image_appearances a ON a.id=s.appearance_id
          WHERE a.image_identity_id=k.id AND s.image_id=md5(test_name)::uuid))
   FROM file_keys f JOIN image_identities k ON k.content_hash_md5=f.h OR k.content_hash_sha256=f.sha
   WHERE f.name=test_name
$$;
SELECT t_assert((import_file('mac')->>'library_object_paired')::boolean,'Mac first establishes pair');
SELECT deliver('mac');
SELECT t_assert(one_file('mac'),'phone after Mac, two appearances and one root');
SELECT deliver('phone');
SELECT t_assert((import_file('phone')->>'library_object_paired')::boolean,'same account phone evidence carried into library');
SELECT t_assert((import_file('phone')->>'reused_leaf')::boolean,'retry reuses library leaf');
SELECT t_assert(one_file('phone'),'library after phone and retry retain both appearances on one file');

DO $$
DECLARE p jsonb;
BEGIN
  SELECT payload INTO p FROM file_keys WHERE name='invalid';
  BEGIN
    PERFORM ingest_image_identity_first(p||jsonb_build_object('library_object_md5',md5('wrong')));
    RAISE EXCEPTION 'expected tag rejection';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'unconfirmed_library_object' THEN RAISE; END IF; END;
  BEGIN
    PERFORM ingest_image_identity_first(p||jsonb_build_object('user_id',md5('foreign')::uuid));
    RAISE EXCEPTION 'expected account rejection';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_library_object_proof' THEN RAISE; END IF; END;
  ASSERT NOT EXISTS (SELECT FROM image_identities WHERE content_hash_sha256=p->>'content_sha256');
END $$;

SELECT deliver('held'),deliver('stale'),deliver('split'),deliver('wrong');
CREATE OR REPLACE FUNCTION vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS $$SELECT $1=md5('held')::uuid$$;
UPDATE storage.objects SET metadata='{}' WHERE name=(SELECT phone FROM file_keys WHERE name='stale');
SELECT ingest_image_identity_first(payload-'library_object_md5') FROM file_keys WHERE name IN ('legacy','split');
SELECT t_assert((import_file('legacy')->>'library_object_paired')::boolean,'later verified library replay supplies tag');
SELECT t_assert((import_file(name)->>'library_object_paired')::boolean=false,'preserve existing split or stale evidence')
  FROM file_keys WHERE name IN ('held','stale','split');
SELECT t_assert(NOT EXISTS(SELECT FROM image_identities k JOIN file_keys f ON k.content_hash_md5=f.h
   WHERE name IN ('held','stale','split') AND k.content_hash_sha256 IS NOT NULL),'no invalid merge');
SELECT t_assert((SELECT appearance_basis='insufficient_file_evidence' FROM capture_upload_status WHERE image_id=md5('wrong')::uuid),
   'foreign digest in phone path stays withheld');

-- An iPhone held by another account cannot make this pair on its own.
SELECT deliver('foreign');
DO $$
DECLARE p jsonb;
BEGIN
  SELECT payload || jsonb_build_object('user_id',md5('other')::uuid,
    'storage_path',replace(app,uid::text,md5('other')::uuid::text),
    'image_url','https://example.invalid/'||replace(app,uid::text,md5('other')::uuid::text)) INTO p
  FROM file_keys WHERE name='foreign';
  INSERT INTO storage.objects VALUES ('vehicle-photos',p->>'storage_path',NULL,
    jsonb_build_object('size',12345,'eTag',p->>'library_object_md5'));
  ASSERT (ingest_image_identity_first(p)->>'library_object_paired')::boolean IS FALSE;
  ASSERT EXISTS(SELECT FROM image_identities WHERE content_hash_md5=p->>'library_object_md5' AND content_hash_sha256 IS NULL);
END $$;
SELECT deliver('separate');
SELECT t_assert((ingest_image_identity_first(payload || jsonb_build_object('library_object_md5',NULL))
  ->>'library_object_paired') IS NULL,'standard service caller remains compatible') FROM file_keys WHERE name='separate';
SELECT t_assert((SELECT count(*)=2 FROM image_identities k JOIN file_keys f ON k.content_hash_md5=f.h OR k.content_hash_sha256=f.sha
  WHERE name='separate'),'caller without file proof cannot bind a phone');

CREATE EXTENSION dblink;
SELECT dblink_connect('first',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_connect('second',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_exec('first','SET request.jwt.claim.role=''service_role''');
SELECT dblink_exec('second','SET request.jwt.claim.role=''service_role''');
SELECT pid AS peer_pid FROM dblink('second','SELECT pg_backend_pid()') AS t(pid integer) \gset
-- The second writer must discover the first committed record after waiting.
SELECT dblink_exec('first','BEGIN');
SELECT * FROM dblink('first',$$SELECT deliver('simultaneous')$$) AS t(id uuid);
SELECT dblink_send_query('second',$$SELECT import_file('simultaneous')$$);
SELECT wait_for_fixture_lock(:peer_pid);
SELECT dblink_exec('first','COMMIT');
SELECT * FROM dblink_get_result('second') AS t(result jsonb);
SELECT * FROM dblink_get_result('second') AS t(result jsonb);
SELECT t_assert(one_file('simultaneous'),'concurrent library waits for phone then selects the same file');
SELECT dblink_exec('first','BEGIN');
SELECT * FROM dblink('first',$$SELECT import_file('reversed')$$) AS t(result jsonb);
SELECT dblink_send_query('second',$$SELECT deliver('reversed')$$);
SELECT wait_for_fixture_lock(:peer_pid);
SELECT dblink_exec('first','COMMIT');
SELECT * FROM dblink_get_result('second') AS t(id uuid);
SELECT t_assert(one_file('reversed'),'concurrent phone waits for library and retains its own appearance');
SELECT dblink_disconnect('first');
SELECT dblink_disconnect('second');

-- Files whose place was blanked in the store (20261231142300_photo_file_place) still pair by the fingerprint they landed with:
-- cleaned between the phone's receipt and the library's import, and cleaned before the phone's receipt was assessed.
\ir fixtures/photo_file_place_around.sql
\ir ../migrations/20261231142300_photo_file_place.sql
INSERT INTO auth.users SELECT DISTINCT uid FROM file_keys;
CREATE FUNCTION clean_files(test_name text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO photo_file_place_cuts(bucket_id,object_name,original_sha256,clean_sha256,user_id,original_etag,clean_md5,byte_size,cuts)
  SELECT o.bucket_id,o.name,f.sha,encode(sha256(convert_to(o.name,'UTF8')),'hex'),f.uid,o.metadata->>'eTag',md5(o.name),12345,'[{"at":1,"was":"AA=="}]'
    FROM file_keys f JOIN storage.objects o ON o.name IN (f.app,f.phone) WHERE f.name=test_name;
  UPDATE storage.objects o SET metadata=o.metadata||jsonb_build_object('eTag','"'||md5(o.name)||'"')
    FROM file_keys f WHERE f.name=test_name AND o.name IN (f.app,f.phone);
$$;
SELECT deliver('cleaned');
SELECT clean_files('cleaned');
SELECT t_assert((import_file('cleaned')->>'library_object_paired')::boolean,'both files cleaned after the phone, before the library');
SELECT t_assert(one_file('cleaned'),'still one file');
SELECT clean_files('cleaned_first');
SELECT deliver('cleaned_first');
SELECT t_assert((import_file('cleaned_first')->>'library_object_paired')::boolean,'cleaned before the phone was assessed');
SELECT t_assert(one_file('cleaned_first'),'one file, under the fingerprint it landed with');
