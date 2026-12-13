-- Fresh disposable PostgreSQL 17 only. Reuse the production-shaped fixture
-- including its empty-database assertion, up to its first migration.
\set ON_ERROR_STOP on
\set fixture `sed -e '/^\\set /d' -e '/^\\ir /,$d' supabase/sql/test_capture_upload_appearance.sql`
SELECT :'fixture' \gexec
CREATE TABLE public.vehicles AS SELECT md5('car')::uuid id;
ALTER TABLE public.vehicles ADD PRIMARY KEY(id);
ALTER TABLE public.capture_upload_status ADD COLUMN vehicle_id uuid REFERENCES public.vehicles(id);

-- One file already has a SHA library root without a storage digest.
INSERT INTO public.image_identities (content_hash_sha256, file_size_bytes, first_seen_source)
VALUES(repeat('c',64),17,'iphoto');
INSERT INTO public.capture_upload_status(image_id,user_id,storage_path,created_at,vehicle_id)
SELECT i.id, i.user_id, i.storage_path,
       CASE m.item WHEN 'second_account' THEN timestamptz '2026-10-01 00:00:00+00'
                   WHEN 'collision' THEN timestamptz '2026-06-02 00:00:00+00'
                   WHEN 'bad' THEN timestamptz '2026-12-13 03:20:00+00'
                   WHEN 'multi' THEN timestamptz '2026-12-08 15:03:50.99+00'
                   ELSE timestamptz '2026-11-01 12:00:00+00' END,
       CASE WHEN m.item='retry' THEN md5('car')::uuid END
FROM mock_deliveries m JOIN public.vehicle_images i ON i.id=md5(m.item)::uuid
WHERE m.item NOT LIKE 'page-%' AND m.item NOT IN ('initial','legacy','mismatch');
CREATE TEMP TABLE original AS SELECT image_id,user_id,storage_path,stage,created_at,vehicle_id
  FROM public.capture_upload_status;
\ir ../migrations/20261213031954_capture_appearance.sql
\ir ../migrations/20261213043410_capture_appearance_pages.sql
\ir ../migrations/20261213081500_capture_receipt_history.sql

DO $$ BEGIN
  ASSERT (SELECT count(*) FROM public.image_identities)=2;
  ASSERT (SELECT count(*) FROM public.image_appearances)=3;
  ASSERT (SELECT count(appearance_id) FROM public.capture_upload_status)=4;
  ASSERT (SELECT count(DISTINCT appearance_id) FROM public.capture_upload_status
          WHERE image_id IN (md5('initial')::uuid,md5('retry')::uuid))=1;
  ASSERT (SELECT count(*) FROM public.capture_upload_status WHERE image_id IN
          (md5('collision')::uuid,md5('legacy')::uuid,md5('bad')::uuid,md5('new_bytes')::uuid)
          AND appearance_id IS NULL AND appearance_basis IS NULL)=4;
  ASSERT NOT EXISTS (SELECT FROM public.capture_upload_status s JOIN mock_deliveries m ON s.image_id=md5(m.item)::uuid
      WHERE m.item NOT LIKE 'page-%' AND m.item NOT IN ('collision','legacy','bad','new_bytes')
        AND s.appearance_basis IS DISTINCT FROM CASE WHEN m.expected='ok' THEN 'reported_sha256_storage_etag_v1' ELSE m.expected END);
  ASSERT NOT EXISTS (SELECT FROM public.capture_upload_status s JOIN public.image_appearances a ON a.id=s.appearance_id
                     WHERE a.seen_by IS DISTINCT FROM s.user_id);
  ASSERT NOT EXISTS (SELECT FROM public.image_identities WHERE photographer_id IS NOT NULL);
  ASSERT NOT EXISTS (SELECT FROM original o FULL JOIN public.capture_upload_status s USING(image_id)
       WHERE o.image_id IS NULL OR s.image_id IS NULL OR
       (s.user_id,s.storage_path,s.stage,s.created_at,s.vehicle_id)
          IS DISTINCT FROM (o.user_id,o.storage_path,o.stage,o.created_at,o.vehicle_id));
END $$;

CREATE TEMP TABLE settled AS SELECT * FROM public.capture_upload_status;
\ir ../migrations/20261213081500_capture_receipt_history.sql
DO $$ BEGIN
  ASSERT NOT EXISTS ((TABLE settled EXCEPT TABLE public.capture_upload_status)
                UNION ALL (TABLE public.capture_upload_status EXCEPT TABLE settled));
  ASSERT (SELECT count(*) FROM public.image_appearances)=3;
END $$;
