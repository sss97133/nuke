-- The library importer computes both digests on one local buffer. Admit the
-- Storage key only with a corroborating, independently stored object. A phone
-- alone never establishes a SHA. No history scan, change of access or rewrite
-- of a supplier, filing, photographer, location or original source.
-- Roll back the writer to 20261213043250, retaining completed file evidence.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');
DO $patch$
DECLARE
  target regprocedure := 'public.ingest_image_identity_first(jsonb)'::regprocedure;
  field_name text;
  ddl text := pg_get_functiondef(target);
  before_hash text := '984e77ce6ee59bc3b1a9d9cb0926b1ee';
  after_hash text := 'a05b224c58254d09df8b449cf6f274d9';
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef
         AND NOT has_function_privilege('authenticated',oid,'execute')
         AND NOT has_function_privilege('anon',oid,'execute')
         AND has_function_privilege('service_role',oid,'execute')
         AND md5(prosrc) IN (before_hash,after_hash))
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.capture_upload_appearance()'::regprocedure
         AND md5(prosrc)='378cca451799f52cb13352206ca0d284') THEN
    RAISE EXCEPTION 'Recheck the active library and phone owners';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target)=after_hash THEN RETURN; END IF;
  ddl := replace(ddl, '  v_sha text;', $new$  v_sha text;
  v_tag text := p_payload->>'library_object_md5';
  v_path text := p_payload->>'storage_path';
  v_bytes bigint;
  v_asset text := p_payload->>'source_identifier';
  v_filename text;
  v_peer public.image_identities%ROWTYPE;
  v_paired boolean;$new$);

  ddl := replace(ddl, $old$  -- Some earlier callers used a visual key$old$, $new$  -- Lock order is SHA (already taken), then the storage fingerprint.
  -- Existing automatic and deferred callers without a paired key are unchanged.
  IF v_tag IS NOT NULL THEN
    v_bytes := nullif(p_payload->>'file_size_bytes','')::bigint;
    IF auth.role() IS DISTINCT FROM 'service_role' OR auth.uid() IS NOT NULL
       OR v_deferred OR v_uid IS NULL OR p_payload->>'source' IS DISTINCT FROM 'iphoto'
       OR p_payload->>'source_type' IS DISTINCT FROM 'local_filesystem'
       OR coalesce(v_asset,'') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
       OR p_payload#>>'{exif_data,uuid}' IS DISTINCT FROM v_asset
       OR p_payload->>'user_id' IS DISTINCT FROM v_uid::text
       OR v_tag !~ '^[0-9a-f]{32}$' OR coalesce(v_bytes,0)<=0
       OR v_path IS NULL OR v_path !~ ('^users/'||v_uid||'/(photo-sync|iphoto-intake)/('||v_sha||'/)?[^/]+$')
       OR v_path ~ '/[.]{1,2}$' OR strpos(v_path,chr(92))>0 THEN
      RAISE EXCEPTION 'invalid_library_object_proof';
    END IF;
    v_filename := reverse(split_part(reverse(v_path),'/',1));
    IF right(v_image_url,length(v_path)+1) IS DISTINCT FROM '/'||v_path
       OR (split_part(v_path,'/',3)='photo-sync'
            AND v_filename !~* ('^'||v_asset||'[.](jpe?g|png|heic|webp)$'))
       OR (split_part(v_path,'/',3)='iphoto-intake'
            AND v_filename !~ ('^'||v_sha||'[.](jpg|png)$')) THEN
      RAISE EXCEPTION 'invalid_library_object_proof';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('capture-md5:' || v_tag, 0));
    PERFORM FROM storage.objects o
      WHERE o.bucket_id='vehicle-photos' AND o.name=v_path AND o.owner_id IS NULL
        AND o.metadata->>'size'=v_bytes::text
        AND lower(o.metadata->>'eTag') IN (v_tag,'"'||v_tag||'"')
      FOR SHARE OF o;
    IF NOT FOUND THEN RAISE EXCEPTION 'unconfirmed_library_object'; END IF;

    SELECT * INTO v_peer FROM public.image_identities WHERE content_hash_md5=v_tag FOR UPDATE;
    IF NOT FOUND THEN
      v_paired := true;
    ELSIF v_peer.content_hash_sha256=v_sha AND (v_peer.file_size_bytes IS NULL OR v_peer.file_size_bytes=v_bytes) THEN
      v_paired := true;
    ELSE
      -- A previous split, stale phone receipt, or another supplier's sole
      -- claim is insufficient. Leave the existing identity alone and preserve
      -- the library's own SHA intake. Do not lose a photo to a phone claim.
      v_paired := false;
      IF v_peer.first_seen_source='capture_relay_ios' AND v_peer.content_hash_sha256 IS NULL
         AND v_peer.phash_hex IS NULL AND v_peer.file_size_bytes=v_bytes
         AND NOT EXISTS (SELECT FROM public.image_identities WHERE content_hash_sha256=v_sha)
         AND NOT EXISTS (SELECT FROM public.image_appearances a WHERE a.image_identity_id=v_peer.id
               AND (a.content_hash IS DISTINCT FROM v_sha OR a.source_type IS DISTINCT FROM 'direct_upload'
                 OR a.metadata->>'storage_md5' IS DISTINCT FROM v_tag)) THEN
        PERFORM FROM public.image_appearances a
          JOIN public.capture_upload_status s ON s.appearance_id=a.id AND s.user_id=a.seen_by
          JOIN public.vehicle_images i ON i.id=s.image_id AND i.user_id=s.user_id AND i.storage_path=s.storage_path
          JOIN storage.objects o ON o.bucket_id='vehicle-photos' AND o.name=i.storage_path
         WHERE a.image_identity_id=v_peer.id AND a.seen_by=v_uid AND a.content_hash=v_sha
           AND a.source_type='direct_upload' AND a.metadata->>'channel'='capture_relay_ios'
           AND s.appearance_basis='reported_sha256_storage_etag_v1'
           AND i.source='capture_relay_ios' AND i.file_hash=v_sha AND i.file_size=v_bytes
           AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
           AND nullif(btrim(i.image_url),'') IS NOT NULL AND nullif(btrim(i.exif_data->>'uuid'),'') IS NOT NULL
           AND a.source_identifier='capture_ios_v1:'||encode(sha256(convert_to(v_uid::text||'/'||(i.exif_data->>'uuid'),'UTF8')),'hex')
           AND split_part(i.storage_path,'/',1)='users' AND lower(split_part(i.storage_path,'/',2))=v_uid::text
           AND split_part(i.storage_path,'/',3)='capture-relay' AND split_part(i.storage_path,'/',4)=v_sha
           AND (i.image_identity_id IS NULL OR i.image_identity_id=v_peer.id)
           AND public.vehicle_image_holds_wrong_bytes(i.id) IS FALSE
           AND o.owner_id=v_uid::text AND o.metadata->>'size'=v_bytes::text
           AND lower(o.metadata->>'eTag') IN (v_tag,'"'||v_tag||'"')
         LIMIT 1 FOR SHARE OF a,s,i,o;
        IF FOUND THEN
          UPDATE public.image_identities SET content_hash_sha256=v_sha, phash_hex='sha256:'||v_sha
           WHERE id=v_peer.id AND content_hash_md5=v_tag AND file_size_bytes=v_bytes
             AND first_seen_source='capture_relay_ios' AND content_hash_sha256 IS NULL AND phash_hex IS NULL;
          v_paired := FOUND;
        END IF;
      END IF;
    END IF;
  END IF;
  -- Some earlier callers used a visual key$new$);

  -- Never copy the Mac account's metadata into a preexisting phone record.
  -- Keep those facts on the Mac source even when the file is shared.
  FOREACH field_name IN ARRAY ARRAY['camera_make','camera_model','taken_at','gps_latitude','gps_longitude'] LOOP
    ddl := replace(ddl, format('COALESCE(image_identities.%1$I, EXCLUDED.%1$I)',field_name),
      format('COALESCE(image_identities.%1$I, CASE WHEN image_identities.first_seen_source IS DISTINCT FROM ''capture_relay_ios'' THEN EXCLUDED.%1$I END)',field_name));
  END LOOP;

  ddl := replace(ddl, $old$  IF v_source_identifier IS NOT NULL THEN$old$, $new$  IF v_paired THEN
    IF v_peer.id IS NOT NULL AND v_peer.id<>v_identity_id THEN RAISE EXCEPTION 'library_object_digest_conflict'; END IF;
    UPDATE public.image_identities SET content_hash_md5=v_tag, file_size_bytes=coalesce(file_size_bytes,v_bytes)
     WHERE id=v_identity_id AND content_hash_sha256=v_sha
       AND (content_hash_md5 IS NULL OR (content_hash_md5=v_tag AND file_size_bytes IS NULL))
       AND (file_size_bytes IS NULL OR file_size_bytes=v_bytes);
    IF NOT FOUND AND NOT EXISTS (SELECT FROM public.image_identities
          WHERE id=v_identity_id AND content_hash_sha256=v_sha AND content_hash_md5=v_tag AND file_size_bytes=v_bytes)
    THEN RAISE EXCEPTION 'library_object_digest_conflict'; END IF;
  END IF;

  IF v_source_identifier IS NOT NULL THEN$new$);
  ddl := replace(ddl, $old$    'reused_leaf', (v_existing IS NOT NULL)
  );$old$, $new$    'reused_leaf', (v_existing IS NOT NULL)
  ) || CASE WHEN v_tag IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('library_object_paired',v_paired) END;$new$);
  EXECUTE ddl;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Incorrect library proof revision %', (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  END IF;
END $patch$;
COMMIT;
