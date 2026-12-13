-- Fresh disposable PG17. Synthetic pairs only.
\set ON_ERROR_STOP on
\set fixture `sed -e '/^\\set /d' -e '/^CREATE TABLE mock_deliveries/,$d' supabase/sql/test_capture_upload_appearance.sql`
SELECT :'fixture' \gexec
CREATE TABLE examples AS SELECT key,md5('root'||key)::uuid root_id,
  md5('account')::uuid uid,md5('asset'||key)::uuid asset,
  repeat(md5('sha'||key),2) sha,md5('etag'||key) etag
  FROM unnest(ARRAY['ok','held','superseded','other','blocked','retired','bad_phone','no_object','bad_size',
    'different','mixed','ambiguous','split','archive','foreign_path','multipart','missing_asset',
    'bad_type','other_endpoint','old_library','bad_library','multiple_hashes','unowned','contradiction','outside']) key;
CREATE TABLE deliveries AS
SELECT key item,key FROM examples UNION ALL VALUES ('again','ok'),('other_item','ok');
INSERT INTO public.image_identities(id,content_hash_sha256,file_size_bytes,first_seen_source)
 SELECT root_id,sha,CASE WHEN key='bad_size' THEN 12 ELSE 17 END,
        CASE WHEN key='archive' THEN 'capture_relay_ios' ELSE 'iphoto' END FROM examples;
INSERT INTO public.image_identities(content_hash_sha256,file_size_bytes,first_seen_source)
 SELECT sha,17,'iphoto' FROM examples WHERE key='ambiguous';
INSERT INTO public.image_identities(content_hash_md5,file_size_bytes,first_seen_source)
 SELECT etag,17,'storage_etag_rooting' FROM examples WHERE key='split';

CREATE TABLE public.vehicle_images AS
SELECT md5(d.item)::uuid id, e.uid user_id, 'capture_relay_ios'::text source, e.sha file_hash,
  'users/'||upper(e.uid::text)||'/capture-relay/'||e.sha||'/file.jpg' storage_path, 17::bigint file_size,
  jsonb_build_object('uuid',CASE WHEN d.item='other_item' THEN 'phone-2' ELSE 'phone-1' END) exif_data,
  'https://example.test/x' image_url,e.key='retired' is_superseded,
  NULL::uuid image_identity_id,CASE WHEN e.key='superseded' THEN md5('new')::uuid END superseded_by,
  NULL::jsonb ai_scan_metadata
 FROM examples e JOIN deliveries d ON e.key=d.key
UNION ALL
SELECT md5('peer'||key)::uuid, CASE WHEN key='other' THEN md5('stranger')::uuid ELSE uid END,
  'iphoto',sha,'users/'||CASE WHEN key='foreign_path' THEN md5('stranger')::uuid ELSE uid END||
    '/photo-sync/'||asset||'.JPG',17,jsonb_build_object('uuid',asset), 'https://example.test/p',
  key='old_library',root_id,NULL::uuid,CASE WHEN key='blocked' THEN '{"processing_policy":{"mode":"subscription_review"}}'::jsonb END
 FROM examples;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id);
CREATE TABLE public.capture_upload_status(image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id),
  user_id uuid NOT NULL,storage_path text,stage text DEFAULT 'uploaded',created_at timestamptz DEFAULT now());
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS
  $$SELECT $1 IN (md5('held')::uuid,md5('peerbad_library')::uuid)$$;
INSERT INTO public.image_appearances (image_identity_id,source_type,source_identifier,content_hash,seen_by)
SELECT root_id,CASE WHEN key='bad_type' THEN 'direct_upload' ELSE 'local_filesystem' END,
       CASE WHEN key='missing_asset' THEN 'other-item' ELSE asset::text END,sha,
       CASE WHEN key='other_endpoint' THEN md5('stranger')::uuid ELSE uid END FROM examples;
INSERT INTO public.image_appearances(image_identity_id,source_type,source_identifier,content_hash,seen_by)
SELECT root_id,'local_filesystem',asset::text,repeat('0',64),uid FROM examples WHERE key='multiple_hashes';
INSERT INTO storage.objects
SELECT 'vehicle-photos', v.storage_path, CASE WHEN key='unowned' THEN uid::text END,
       jsonb_build_object('size', CASE WHEN key='mixed' THEN 13 ELSE 17 END,
       'eTag','"' || CASE WHEN key='different' THEN md5('changed') WHEN key='multipart' THEN etag||'-2' ELSE etag END || '"')
 FROM examples e JOIN public.vehicle_images v ON v.image_identity_id=e.root_id WHERE key<>'no_object';
INSERT INTO storage.objects
SELECT DISTINCT 'vehicle-photos',v.storage_path,
       CASE WHEN e.key='bad_phone' THEN md5('stranger')::uuid::text ELSE e.uid::text END,
       jsonb_build_object('size',17,'eTag','"'||e.etag||'"')
 FROM examples e JOIN public.vehicle_images v ON v.file_hash=e.sha AND v.source='capture_relay_ios';
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path,created_at)
SELECT v.id,v.user_id,CASE WHEN e.key='contradiction' THEN v.storage_path||'.changed' ELSE v.storage_path END,
  CASE WHEN e.key='outside' THEN '2026-06-11' ELSE '2026-11-07' END::timestamptz
 FROM examples e JOIN public.vehicle_images v ON v.file_hash=e.sha AND v.source='capture_relay_ios';

\ir ../migrations/20261213031954_capture_appearance.sql
CREATE TEMP TABLE before_rows AS SELECT * FROM public.vehicle_images;
-- Simulate an operational failure inside the optional phone assessor. Even
-- though the trigger converts that into a hold, a migration must surface it.
BEGIN;
CREATE OR REPLACE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
 IF $1 IN (md5('ok')::uuid,md5('again')::uuid,md5('other_item')::uuid) THEN
   RAISE EXCEPTION 'test assessor is unavailable';
 END IF;
 RETURN $1 IN (md5('held')::uuid,md5('peerbad_library')::uuid);
END $$;
\set assess `sed '/^SELECT format(/,$d' supabase/migrations/20261213090237_capture_library_object_proof.sql`
SELECT :'assess' \gexec
DO $$ BEGIN
  BEGIN
    PERFORM pg_temp.check_library_proof(1,698);
    RAISE EXCEPTION 'expected failure was swallowed';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'Capture assessment did not settle.%' THEN RAISE; END IF;
  END;
  ASSERT NOT EXISTS (SELECT FROM public.image_identities WHERE content_hash_sha256 IS NOT NULL AND content_hash_md5 IS NOT NULL);
END $$;
ROLLBACK;
\ir ../migrations/20261213090237_capture_library_object_proof.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=3 AND count(DISTINCT appearance_id)=2 FROM public.capture_upload_status
          WHERE appearance_id IS NOT NULL AND appearance_basis='reported_sha256_storage_etag_v1');
  ASSERT (SELECT count(*)=2 FROM public.image_appearances WHERE image_identity_id=md5('rootok')::uuid
          AND source_type='direct_upload' AND content_hash=repeat(md5('shaok'),2));
  ASSERT (SELECT count(*)=1 FROM public.image_identities WHERE content_hash_sha256 IS NOT NULL AND content_hash_md5 IS NOT NULL);
  ASSERT (SELECT content_hash_md5=md5('etagok') FROM public.image_identities WHERE id=md5('rootok')::uuid);
  ASSERT NOT EXISTS (SELECT FROM public.image_identities WHERE photographer_id IS NOT NULL);
  ASSERT NOT EXISTS (SELECT FROM public.capture_upload_status WHERE appearance_id IS NULL AND appearance_basis IS NOT NULL);
  ASSERT NOT EXISTS (SELECT FROM public.capture_upload_status WHERE stage IS DISTINCT FROM 'uploaded');
  ASSERT NOT EXISTS (SELECT * FROM public.vehicle_images EXCEPT SELECT * FROM before_rows);
  ASSERT NOT EXISTS (SELECT * FROM before_rows EXCEPT SELECT * FROM public.vehicle_images);
END $$;
CREATE TEMP TABLE once AS SELECT * FROM public.capture_upload_status;
\ir ../migrations/20261213090237_capture_library_object_proof.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT * FROM public.capture_upload_status EXCEPT SELECT * FROM once);
  ASSERT (SELECT count(*)=2 FROM public.image_appearances WHERE image_identity_id=md5('rootok')::uuid
          AND source_type='direct_upload');
END $$;
