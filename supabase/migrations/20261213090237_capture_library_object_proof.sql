-- Complete one missing exact file key from an independently stored library object.
-- The iPhone's claimed SHA is only a way to look for evidence within its own account.
-- The Mac importer hashed its own export. The upload could have found an existing path.
-- Require the two stored objects to agree as separate evidence. The Mac object
-- must agree on size and single-part Storage ETag. Receipt, author, vehicle,
-- access, Photos identifiers and timestamps stay separate. Never merge roots.
-- Narrow historical operation only, no client entry point or scheduled scan.
-- Stop between pages. Completed appearances remain valid evidence on rollback.
SELECT set_config(name, least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 9000 ELSE 1000 END)::text,false)
  FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
    WHERE t.tgrelid='public.capture_upload_status'::regclass
      AND t.tgfoid='public.capture_upload_appearance()'::regprocedure
      AND t.tgenabled IN ('A','O') AND p.prosecdef
      AND md5(p.prosrc)='378cca451799f52cb13352206ca0d284'
  ) THEN RAISE EXCEPTION 'check the current iPhone receipt assessor'; END IF;
END $guard$;

CREATE TEMP TABLE library_proof_window AS
SELECT image_id,created_at,row_number() OVER (ORDER BY created_at,image_id) AS ordinal
FROM public.capture_upload_status
WHERE created_at >= timestamptz '2026-10-01 00:00:00+00'
  AND created_at < timestamptz '2026-12-08 15:03:51+00'
  AND appearance_id IS NULL AND appearance_basis IS NULL
ORDER BY created_at,image_id LIMIT 699;
DO $$ BEGIN
  IF EXISTS (SELECT FROM pg_temp.library_proof_window WHERE ordinal>698) THEN
    RAISE EXCEPTION 'Recheck the earlier receipt window and the remaining unlinked population';
  END IF;
END $$;

CREATE FUNCTION pg_temp.check_library_proof(lo bigint, hi bigint)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $fn$
DECLARE
  receipt record;
  r record;
  witness record;
  phone_etag text;
  endpoint uuid;
  basis text;
BEGIN
  FOR receipt IN
    SELECT s.image_id,s.user_id,s.storage_path,split_part(s.storage_path,'/',4) digest
      FROM pg_temp.library_proof_window w
      JOIN public.capture_upload_status s USING(image_id,created_at)
      JOIN public.vehicle_images i ON i.id=s.image_id AND i.user_id=s.user_id
       AND i.source='capture_relay_ios' AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
       AND i.storage_path=s.storage_path AND i.file_hash=split_part(s.storage_path,'/',4)
     WHERE w.ordinal BETWEEN lo AND hi AND s.appearance_id IS NULL AND s.appearance_basis IS NULL
     ORDER BY w.ordinal FOR UPDATE OF s FOR SHARE OF i
  LOOP
    IF coalesce(receipt.digest,'') !~ '^[0-9a-f]{64}$' THEN CONTINUE; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('identity-first-sha:'||receipt.digest,0));
    -- Exactly one root across all sources. A legacy digest-only iOS key,
    -- another account, or an already split pair cannot qualify.
    BEGIN
      SELECT receipt.user_id AS user_id,receipt.digest AS digest,k.id AS root_id,
             k.file_size_bytes,k.first_seen_source,k.content_hash_md5
        INTO STRICT r FROM public.image_identities k WHERE k.content_hash_sha256=receipt.digest
        LIMIT 2 FOR UPDATE;
    EXCEPTION WHEN no_data_found OR too_many_rows THEN CONTINUE;
    END;
    IF r.first_seen_source IS DISTINCT FROM 'iphoto' OR coalesce(r.file_size_bytes,0)<=0 THEN CONTINUE; END IF;

    BEGIN
      SELECT v.id AS peer, a.id AS library_appearance, o.name AS library_object,
             lower(trim(both '"' from o.metadata->>'eTag')) AS stored_md5,
             v.file_size AS bytes
        INTO STRICT witness
        FROM public.vehicle_images v
        JOIN public.image_appearances a ON a.image_identity_id=v.image_identity_id
          AND a.source_type='local_filesystem' AND a.seen_by=v.user_id
          AND a.source_identifier=v.exif_data->>'uuid' AND a.content_hash=v.file_hash
        JOIN storage.objects o ON o.bucket_id='vehicle-photos' AND o.name=v.storage_path
          AND o.owner_id IS NULL AND o.metadata->>'size'=v.file_size::text
       WHERE v.user_id=r.user_id AND v.file_hash=r.digest AND v.source='iphoto'
         AND v.image_identity_id=r.root_id AND v.file_size=r.file_size_bytes AND v.file_size>0
         AND v.is_superseded IS NOT TRUE AND v.superseded_by IS NULL
         AND v.ai_scan_metadata#>>'{processing_policy,mode}' IS DISTINCT FROM 'subscription_review'
         AND a.source_identifier ~* '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
         AND v.storage_path LIKE 'users/'||r.user_id||'/photo-sync/'||a.source_identifier||'.%'
         AND split_part(v.storage_path,'/',4) ~* '^[a-f0-9-]{36}[.](heic|heif|jpg|jpeg|png|webp)$'
         AND split_part(v.storage_path,'/',5)='' AND length(v.storage_path)-length(replace(v.storage_path,'/',''))=3
         AND lower(trim(both '"' from o.metadata->>'eTag')) ~ '^[0-9a-f]{32}$'
         AND public.vehicle_image_holds_wrong_bytes(v.id) IS FALSE
         AND NOT EXISTS (
           SELECT FROM public.image_appearances other
            WHERE other.source_type='local_filesystem' AND other.source_identifier=a.source_identifier
              AND other.seen_by=v.user_id AND other.id<>a.id
              AND (other.content_hash IS DISTINCT FROM a.content_hash OR other.image_identity_id<>r.root_id)
         )
       LIMIT 2 FOR SHARE OF v,a,o;
    EXCEPTION WHEN no_data_found OR too_many_rows THEN CONTINUE;
    END;
    -- The Photos asset ID is not a content key. Never reuse the Mac appearance
    -- for a phone asset even if the two files are byte-identical.
    SELECT lower(trim(both '"' from o.metadata->>'eTag')) INTO phone_etag
      FROM storage.objects o
      WHERE o.name=receipt.storage_path AND o.bucket_id='vehicle-photos'
        AND o.name<>witness.library_object AND o.owner_id=receipt.user_id::text
        AND o.metadata->>'size'=witness.bytes::text FOR SHARE OF o;
    IF phone_etag IS DISTINCT FROM witness.stored_md5 THEN CONTINUE; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('capture-md5:'||witness.stored_md5,0));
    IF (r.content_hash_md5 IS NOT NULL AND r.content_hash_md5<>witness.stored_md5)
       OR EXISTS (SELECT FROM public.image_identities k WHERE k.content_hash_md5=witness.stored_md5 AND k.id<>r.root_id)
    THEN CONTINUE; END IF;
    BEGIN
      -- A later rejection, withdrawal or storage change rolls back the added key
      -- and any tentative appearance together. Keep the receipt unassessed.
      IF r.content_hash_md5 IS NULL THEN
        UPDATE public.image_identities SET content_hash_md5=witness.stored_md5
          WHERE id=r.root_id AND content_hash_md5 IS NULL;
        IF NOT FOUND THEN RAISE SQLSTATE 'P0421'; END IF;
      END IF;
      UPDATE public.capture_upload_status SET appearance_basis='assess'
       WHERE image_id=receipt.image_id AND user_id=receipt.user_id
         AND appearance_id IS NULL AND appearance_basis IS NULL
       RETURNING appearance_id,appearance_basis INTO endpoint,basis;
      IF basis IS NULL OR basis IN ('assess','projection_error','identity_race') THEN
        RAISE EXCEPTION 'Capture assessment did not settle. Check this page before retrying.';
      END IF;
      IF NOT EXISTS (
        SELECT FROM public.image_appearances a WHERE a.id=endpoint AND a.image_identity_id=r.root_id
          AND a.seen_by=receipt.user_id AND a.source_type='direct_upload'
          AND a.content_hash=receipt.digest AND a.metadata->>'storage_md5'=witness.stored_md5
      ) THEN RAISE SQLSTATE 'P0421'; END IF;
    EXCEPTION WHEN SQLSTATE 'P0421' THEN NULL;
    END;
  END LOOP;
END $fn$;

SELECT format('SELECT pg_temp.check_library_proof(%s,%s)',n,n+4)
  FROM generate_series(1,(SELECT max(ordinal) FROM pg_temp.library_proof_window),5) n
\gexec
DROP FUNCTION pg_temp.check_library_proof(bigint,bigint);
DROP TABLE pg_temp.library_proof_window;
