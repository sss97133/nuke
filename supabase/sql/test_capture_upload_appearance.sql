-- Fresh disposable PostgreSQL 17 only. Synthetic rows materialized in an isolated source fixture.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000 <> 17
    OR EXISTS (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
   RAISE EXCEPTION 'Need an empty PG17 dm_refinement_* test db';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA storage;
CREATE TABLE storage.objects (bucket_id text,name text,owner_id text,metadata jsonb,PRIMARY KEY(bucket_id,name));
CREATE TABLE public.image_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),content_hash_md5 text,
  content_hash_sha256 text, file_size_bytes bigint, first_seen_source text, photographer_id uuid);
CREATE UNIQUE INDEX idx_image_identities_md5 ON public.image_identities(content_hash_md5) WHERE content_hash_md5 IS NOT NULL;
CREATE TABLE public.image_appearances (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  image_identity_id uuid NOT NULL REFERENCES public.image_identities(id),source_type text,source_identifier text,
  content_hash text,seen_by uuid,seen_at timestamptz,metadata jsonb);
CREATE TABLE mock_deliveries(item text PRIMARY KEY,who text,asset text,h text,etag text,expected text);
INSERT INTO mock_deliveries VALUES
 ('initial','u','a','a','a','ok'), ('legacy','u','old','b','b',NULL),
 ('retry','u','a','a','a','ok'), ('another_item','u','b','a','a','ok'),
 ('second_account','v','a','a','a','ok'),('new_bytes','u','a','c','c','ok'),
 ('metadata','u','c',NULL,NULL,'metadata_only'), ('missing','u','d','d',NULL,'storage_unconfirmed'),
 ('collision','v','e','e','a','conflicting_identity'), ('wrong_user','u','f','f','f','storage_unconfirmed'),
 ('wrong_size','u','g','1','1','storage_unconfirmed'),('held','u','h','2','2','insufficient_file_evidence'),
 ('retired','u','i','3','3','no_current_receipt'),('mismatch','u','j','4','4','no_current_receipt'),
 ('multi','u','k','5','5','storage_unconfirmed'),('bad','u','l','Z','6','insufficient_file_evidence');
-- Six too early for the fixed 400. Replaying must not move this window.
INSERT INTO mock_deliveries
 SELECT 'page-' || n, 'u', n::text, NULL, NULL, CASE WHEN n > 6 THEN 'metadata_only' END
 FROM generate_series(1,405) n;
CREATE TABLE public.vehicle_images AS
 SELECT md5(item)::uuid id,md5(who)::uuid user_id,'capture_relay_ios'::text AS source,repeat(h,64) file_hash,
  'users/' || upper(md5(who)::uuid::text) || '/capture-relay/' || repeat(h,64) || '/file.jpg' storage_path,
  17::bigint file_size,jsonb_build_object('uuid',asset,'owner_verified',true) exif_data,
  CASE WHEN h IS NULL THEN '' ELSE 'https://example.test/x' END image_url,item='retired' is_superseded,
  NULL::uuid image_identity_id FROM mock_deliveries;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id);
CREATE TABLE public.capture_upload_status(image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id),user_id uuid NOT NULL,storage_path text,
  stage text DEFAULT 'uploaded',created_at timestamptz DEFAULT now());
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS
  $$SELECT $1 = md5('held')::uuid$$;
INSERT INTO storage.objects
 SELECT DISTINCT 'vehicle-photos',i.storage_path,
    CASE WHEN m.item='wrong_user' THEN md5('stranger')::uuid::text ELSE i.user_id::text END,
    jsonb_build_object('size', CASE WHEN m.item='wrong_size' THEN 12 ELSE 17 END,
      'eTag','"' || repeat(m.etag,32) || CASE WHEN item='multi' THEN '-2' ELSE '' END || '"')
 FROM mock_deliveries m JOIN public.vehicle_images i ON i.id=md5(m.item)::uuid WHERE m.etag IS NOT NULL;
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path,created_at)
 SELECT id,user_id,storage_path,CASE WHEN id=md5('initial')::uuid THEN '2026-12-10'::timestamptz ELSE '2025-01-01' END
 FROM public.vehicle_images WHERE id IN (md5('initial')::uuid, md5('legacy')::uuid);
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path,created_at)
 SELECT md5('page-' || n)::uuid,md5('u')::uuid,NULL,timestamptz '2026-12-09 00:00:00+00' + n * interval '1 second'
 FROM generate_series(1,405) n;
\ir ../migrations/20261213031954_capture_appearance.sql
\ir ../migrations/20261213043410_capture_appearance_pages.sql
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path)
 SELECT id,CASE WHEN id=md5('mismatch')::uuid THEN md5('other')::uuid ELSE user_id END,storage_path
 FROM public.vehicle_images i WHERE NOT EXISTS (SELECT FROM public.capture_upload_status s WHERE s.image_id=i.id)
 ORDER BY id=md5('collision')::uuid;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.image_identities) <> 2
   OR (SELECT count(*) FROM public.image_appearances) <> 4
   OR (SELECT count(appearance_id) FROM public.capture_upload_status) <> 5
   OR (SELECT count(DISTINCT appearance_id) FROM public.capture_upload_status
        WHERE image_id IN (md5('initial')::uuid,md5('retry')::uuid)) <> 1
   OR EXISTS (SELECT FROM public.capture_upload_status s JOIN public.image_appearances a ON s.appearance_id=a.id
                WHERE s.user_id<>a.seen_by OR a.source_type<>'direct_upload')
   OR EXISTS (SELECT FROM public.image_identities WHERE photographer_id IS NOT NULL OR content_hash_sha256 IS NOT NULL)
   OR EXISTS (SELECT FROM public.capture_upload_status WHERE stage<>'uploaded')
   OR EXISTS (SELECT FROM public.capture_upload_status s JOIN mock_deliveries m ON s.image_id=md5(m.item)::uuid
        WHERE s.appearance_basis IS DISTINCT FROM CASE WHEN m.expected='ok' THEN 'reported_sha256_storage_etag_v1' ELSE m.expected END)
   OR has_function_privilege('authenticated','public.capture_upload_appearance()','EXECUTE')
   OR has_function_privilege('anon','public.capture_upload_appearance()','EXECUTE')
 THEN RAISE EXCEPTION 'receipt grain, state, role or access regression'; END IF;
END $$;
-- Storage eventually becomes available. Recover through the same gate.
INSERT INTO storage.objects SELECT 'vehicle-photos',storage_path,user_id::text,jsonb_build_object('size',17,'eTag',repeat('d',32))
 FROM public.capture_upload_status WHERE image_id=md5('missing')::uuid;
BEGIN;
UPDATE public.capture_upload_status SET stage='classified' WHERE image_id=md5('missing')::uuid;
ROLLBACK;
DO $$ BEGIN IF (SELECT count(*) FROM public.image_identities)<>2 THEN RAISE EXCEPTION 'rollback failure'; END IF; END $$;
UPDATE public.capture_upload_status SET stage='classified' WHERE image_id=md5('missing')::uuid;
\ir ../migrations/20261213031954_capture_appearance.sql
\ir ../migrations/20261213043410_capture_appearance_pages.sql
DO $$ BEGIN
 IF (SELECT count(*) FROM public.capture_upload_status WHERE appearance_basis IS NULL) <> 7
   OR (SELECT count(*) FROM public.image_identities) <> 3 OR (SELECT count(*) FROM public.image_appearances) <> 5
   OR (SELECT count(appearance_id) FROM public.capture_upload_status) <> 6 THEN
  RAISE EXCEPTION 'retry failure'; END IF;
END $$;
