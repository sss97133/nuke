-- A phone delivery is not a new picture, a new performance or proof of who pressed the shutter.
-- Extend capture_upload_status (one receipt per image row) with a private FK via image_appearances
-- (one endpoint per account, Photos item and content). Many receipts can name the same appearance.
-- Keep shared identity keys off the public vehicle gallery. No new client RPC or authority.
-- The phone reports SHA-256. Require independent object owner, path, length and a single-part
-- storage ETag as well. A match is content evidence, not a server recomputation of the phone's SHA.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

ALTER TABLE public.capture_upload_status
  ADD COLUMN IF NOT EXISTS appearance_id uuid REFERENCES public.image_appearances(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS appearance_basis text;
COMMENT ON COLUMN public.capture_upload_status.appearance_id IS
  'Private iOS delivery to endpoint appearance. Same account, Photos asset and content share one appearance across retries. NULL until qualified. Not photographer, rights or vehicle proof.';
COMMENT ON COLUMN public.capture_upload_status.appearance_basis IS
  'Receipt qualification at ingest, or the reason the link was withheld. NULL for legacy rows not assessed. Separate from classification and vehicle filing.';
CREATE INDEX IF NOT EXISTS capture_upload_status_appearance
  ON public.capture_upload_status (appearance_id) WHERE appearance_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS image_appearances_ios_endpoint
  ON public.image_appearances (seen_by, image_identity_id, source_identifier)
  WHERE source_type = 'direct_upload' AND source_identifier LIKE 'capture_ios_v1:%';

CREATE OR REPLACE FUNCTION public.capture_upload_appearance()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog SET lock_timeout = '500ms' AS $fn$
DECLARE
  f record;
  v_md5 text;
  v_endpoint text;
  v_root uuid;
  v_seen uuid;
  v_sha text;
  v_size bigint;
  v_old_sha text;
BEGIN
  IF TG_OP = 'UPDATE' AND (OLD.appearance_id IS NOT NULL OR
      (OLD.appearance_basis IS NOT DISTINCT FROM NEW.appearance_basis
       AND coalesce(OLD.appearance_basis, '') NOT IN ('storage_unconfirmed','projection_error','identity_race'))) THEN
    RETURN NEW;
  END IF;
  NEW.appearance_id := NULL;
  -- Errors in optional projection must not roll back an upload or suppress its status.
  BEGIN
    SELECT i.file_hash, i.storage_path, i.file_size, i.exif_data->>'uuid' AS asset,
           i.image_url, i.is_superseded, i.image_identity_id
      INTO f FROM public.vehicle_images i
     WHERE i.id = NEW.image_id AND i.user_id = NEW.user_id AND i.source = 'capture_relay_ios';
    IF NOT FOUND OR f.is_superseded THEN
      NEW.appearance_basis := 'no_current_receipt';
      RETURN NEW;
    END IF;
    IF nullif(btrim(f.image_url),'') IS NULL THEN
      NEW.appearance_basis := 'metadata_only';
      RETURN NEW;
    END IF;
    v_sha := f.file_hash;
    IF v_sha IS NULL OR v_sha !~ '^[0-9a-f]{64}$' OR nullif(btrim(f.asset),'') IS NULL
       OR f.storage_path IS NULL OR f.storage_path IS DISTINCT FROM NEW.storage_path
       OR lower(split_part(f.storage_path,'/',2)) <> NEW.user_id::text
       OR split_part(f.storage_path,'/',1) <> 'users' OR split_part(f.storage_path,'/',3) <> 'capture-relay'
       OR split_part(f.storage_path,'/',4) <> v_sha OR coalesce(f.file_size,0) <= 0
       OR public.vehicle_image_holds_wrong_bytes(NEW.image_id) IS DISTINCT FROM false THEN
      NEW.appearance_basis := 'insufficient_file_evidence';
      RETURN NEW;
    END IF;
    SELECT lower(trim(both '"' from o.metadata->>'eTag')) INTO v_md5
      FROM storage.objects o
     WHERE o.bucket_id = 'vehicle-photos' AND o.name = f.storage_path AND o.owner_id = NEW.user_id::text
       AND o.metadata->>'size' = f.file_size::text;
    IF v_md5 IS NULL OR v_md5 !~ '^[0-9a-f]{32}$' THEN
      NEW.appearance_basis := 'storage_unconfirmed';
      RETURN NEW;
    END IF;

    -- A phone can report an arbitrary hash. Do not let it reserve or test another
    -- party's SHA key. Reuse root_identity_by_content's storage key only, with the
    -- owner and size checks above. Record the reported SHA on the appearance.
    PERFORM pg_advisory_xact_lock(hashtextextended('capture-md5:' || v_md5, 0));
    SELECT id, file_size_bytes, content_hash_sha256 INTO v_root, v_size, v_old_sha
      FROM public.image_identities WHERE content_hash_md5 = v_md5;
    IF (v_size IS NOT NULL AND v_size <> f.file_size)
       OR (v_old_sha IS NOT NULL AND v_old_sha <> v_sha)
       OR (f.image_identity_id IS NOT NULL AND f.image_identity_id IS DISTINCT FROM v_root)
       OR EXISTS (SELECT FROM public.image_appearances a WHERE a.image_identity_id = v_root
                   AND a.content_hash <> v_sha AND a.source_type = 'direct_upload'
                   AND a.source_identifier LIKE 'capture_ios_v1:%') THEN
      NEW.appearance_basis := 'conflicting_identity';
      RETURN NEW;
    END IF;
    IF v_root IS NULL THEN
      INSERT INTO public.image_identities (content_hash_md5, file_size_bytes, first_seen_source)
      VALUES (v_md5, f.file_size, 'capture_relay_ios')
      ON CONFLICT (content_hash_md5) WHERE content_hash_md5 IS NOT NULL DO NOTHING RETURNING id INTO v_root;
      IF v_root IS NULL THEN
        NEW.appearance_basis := 'identity_race';
        RETURN NEW;
      END IF;
    END IF;
    v_endpoint := 'capture_ios_v1:' || encode(sha256(convert_to(NEW.user_id::text || '/' || f.asset,'UTF8')), 'hex');
    INSERT INTO public.image_appearances
      (image_identity_id, source_type, source_identifier, content_hash, seen_by, seen_at, metadata)
    VALUES (v_root, 'direct_upload', v_endpoint, v_sha, NEW.user_id, NEW.created_at,
      jsonb_build_object('channel','capture_relay_ios','basis','reported_sha256_storage_etag_v1',
                         'storage_md5', v_md5))
    ON CONFLICT (seen_by,image_identity_id,source_identifier)
      WHERE source_type = 'direct_upload' AND source_identifier LIKE 'capture_ios_v1:%'
      DO NOTHING RETURNING id INTO v_seen;
    IF v_seen IS NULL THEN
      SELECT id INTO STRICT v_seen FROM public.image_appearances
       WHERE seen_by = NEW.user_id AND image_identity_id = v_root AND source_identifier = v_endpoint
         AND source_type = 'direct_upload' AND content_hash = v_sha AND metadata->>'storage_md5' = v_md5;
    END IF;
    NEW.appearance_id := v_seen;
    NEW.appearance_basis := 'reported_sha256_storage_etag_v1';
  EXCEPTION WHEN OTHERS THEN
    NEW.appearance_id := NULL;
    NEW.appearance_basis := 'projection_error';
    RAISE WARNING 'capture_upload_appearance withheld a link (SQLSTATE %)', SQLSTATE;
  END;
  RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION public.capture_upload_appearance() FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.capture_upload_appearance() IS
  'Private receipt trigger. Deduplicate deliveries by account, Photos item and exact storage evidence. Creates no author, participant, grant or filing. Transient holds retry on next stage change.';
CREATE OR REPLACE TRIGGER capture_upload_appearance
  BEFORE INSERT OR UPDATE OF appearance_basis, stage ON public.capture_upload_status
  FOR EACH ROW EXECUTE FUNCTION public.capture_upload_appearance();
COMMIT;

-- Qualify one bounded recent page of the operational status projection through
-- the same trigger. No change to a source image, its analysis, progress or clocks.
-- A second deploy of this migration must not turn into a moving backfill.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';
DO $page$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT image_id FROM (
      SELECT image_id, created_at FROM public.capture_upload_status
       WHERE created_at >= timestamptz '2026-12-08 15:03:51+00' AND created_at < timestamptz '2026-12-13 03:20:00+00'
       ORDER BY created_at DESC, image_id LIMIT 400
    ) page ORDER BY created_at, image_id
  LOOP
    UPDATE public.capture_upload_status s SET appearance_basis = 'assess'
      WHERE s.image_id = r.image_id AND s.appearance_id IS NULL AND s.appearance_basis IS NULL;
  END LOOP;
END $page$;
COMMIT;
