-- PG17, disposable db only. Reuse the real receipt columns and assessor.
\set ON_ERROR_STOP on
\set fixture `sed -e '/^\\set /d' -e '/^INSERT INTO public.capture_upload_status/,$d' supabase/sql/test_capture_upload_appearance.sql`
SELECT :'fixture' \gexec
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path)
  SELECT id,user_id,storage_path FROM public.vehicle_images WHERE id=md5('legacy')::uuid;
\ir ../migrations/20261213031954_capture_appearance.sql
\ir ../migrations/20261213095235_capture_committed_receipt.sql
\ir ../migrations/20261213095235_capture_committed_receipt.sql

CREATE FUNCTION attempt(item text) RETURNS integer LANGUAGE sql AS $$
  WITH receipt AS (INSERT INTO public.capture_upload_status(image_id,user_id,storage_path)
    SELECT id,user_id,storage_path FROM public.vehicle_images WHERE id=md5(item)::uuid
    ON CONFLICT(image_id) DO NOTHING RETURNING image_id)
  SELECT count(*)::int FROM receipt
$$;
-- A late replay of an old receipt must not create even one unattached appearance.
DO $$ BEGIN
  ASSERT attempt('legacy')=0;
  ASSERT NOT EXISTS (SELECT FROM image_appearances);
  ASSERT NOT EXISTS (SELECT FROM image_identities);
  ASSERT (SELECT appearance_basis IS NULL FROM capture_upload_status);
  ASSERT NOT has_function_privilege('authenticated','public.capture_upload_appearance()','execute');
END $$;
BEGIN;
SELECT attempt('initial');
DO $$ BEGIN ASSERT (SELECT count(*)=1 FROM image_appearances); END $$;
ROLLBACK;

-- The winner first withholds an identity pending a storage check. Even if
-- storage settles while the loser waits, only a stage change can retry it.
CREATE EXTENSION dblink;
SELECT dblink_connect('first',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_connect('second',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_exec('first','BEGIN');
SELECT * FROM dblink('first',$$SELECT attempt('missing')$$) AS t(n int);
INSERT INTO storage.objects SELECT 'vehicle-photos',storage_path,user_id::text,jsonb_build_object('size',17,'eTag',repeat('d',32))
 FROM public.vehicle_images WHERE id=md5('missing')::uuid;
SELECT pid AS peer_pid FROM dblink('second','SELECT pg_backend_pid()') AS t(pid integer) \gset
SELECT dblink_send_query('second',$$SELECT attempt('missing')$$);
CREATE FUNCTION wait_on_receipt(peer integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  FOR i IN 1..100 LOOP
    IF cardinality(pg_blocking_pids(peer))>0 THEN RETURN; END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  RAISE EXCEPTION 'expected a PK conflict';
END $$;
SELECT wait_on_receipt(:peer_pid);
SELECT dblink_exec('first','COMMIT');
CREATE TEMP TABLE replay AS SELECT * FROM dblink_get_result('second') AS t(n int);
SELECT dblink_disconnect('first');
SELECT dblink_disconnect('second');
DO $$ BEGIN
  ASSERT (SELECT n=0 FROM replay);
  ASSERT NOT EXISTS(SELECT FROM image_appearances);
  ASSERT NOT EXISTS(SELECT FROM image_identities);
  ASSERT (SELECT appearance_basis='storage_unconfirmed' FROM capture_upload_status WHERE image_id=md5('missing')::uuid);
END $$;
UPDATE public.capture_upload_status SET stage='classified' WHERE image_id=md5('missing')::uuid;

-- A prior local file is evidence for its own supplier only.
INSERT INTO image_identities(first_seen_source,content_hash_sha256) VALUES ('iphoto',repeat('c',64)), ('foreign',repeat('a',64));
INSERT INTO image_appearances(image_identity_id,source_type,content_hash,seen_by)
 SELECT id,'local_filesystem',content_hash_sha256,md5('u')::uuid FROM image_identities WHERE first_seen_source='iphoto';
INSERT INTO image_appearances(image_identity_id,source_type,content_hash,seen_by)
 SELECT id,'local_filesystem',content_hash_sha256,md5('third')::uuid FROM image_identities WHERE first_seen_source='foreign';
SELECT attempt('new_bytes'),attempt('multi'),attempt('metadata'),attempt('wrong_size');
INSERT INTO capture_upload_status(image_id,user_id,storage_path,appearance_id,appearance_basis)
 SELECT id,user_id,storage_path,(SELECT id FROM image_appearances WHERE source_type='local_filesystem' AND seen_by=md5('third')::uuid),'invalid'
 FROM vehicle_images WHERE id IN (md5('initial')::uuid,md5('retry')::uuid,md5('second_account')::uuid);
DO $$ BEGIN
  ASSERT (SELECT appearance_basis='prior_source_unresolved' FROM capture_upload_status WHERE image_id=md5('new_bytes')::uuid);
  ASSERT (SELECT appearance_basis='metadata_only' FROM capture_upload_status WHERE image_id=md5('metadata')::uuid);
  ASSERT (SELECT appearance_basis='multipart_object_only' FROM capture_upload_status WHERE image_id=md5('multi')::uuid);
  ASSERT (SELECT appearance_basis='storage_unconfirmed' FROM capture_upload_status WHERE image_id=md5('wrong_size')::uuid);
  ASSERT (SELECT count(*)=3 AND count(DISTINCT appearance_id)=2 FROM capture_upload_status
          WHERE appearance_id IS NOT NULL AND image_id<>md5('missing')::uuid);
  ASSERT (SELECT count(*)=4 FROM image_identities);
  ASSERT (SELECT count(*)=3 FROM image_appearances WHERE source_type='direct_upload');
  ASSERT NOT EXISTS(SELECT FROM image_appearances a LEFT JOIN capture_upload_status s ON s.appearance_id=a.id
    WHERE a.source_type='direct_upload' AND (s.image_id IS NULL OR a.seen_by<>s.user_id));
  ASSERT NOT EXISTS(SELECT FROM image_identities WHERE photographer_id IS NOT NULL);
END $$;
-- Model the key a verified library replay would complete, then retry.
UPDATE image_identities SET content_hash_md5=repeat('c',32),file_size_bytes=17 WHERE first_seen_source='iphoto';
UPDATE capture_upload_status SET stage='classified' WHERE image_id=md5('new_bytes')::uuid;
DO $$ BEGIN
  ASSERT (SELECT s.appearance_basis='reported_sha256_storage_etag_v1' AND a.seen_by=s.user_id AND a.source_type='direct_upload'
    FROM capture_upload_status s JOIN image_appearances a ON a.id=s.appearance_id
    JOIN image_identities k ON k.id=a.image_identity_id WHERE s.image_id=md5('new_bytes')::uuid AND k.first_seen_source='iphoto');
END $$;
