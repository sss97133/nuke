-- The service intake already gets a SHA-256 from both library importers.
-- Keep visual resemblance out of exact identity. Keep custody out of authorship.
-- Patch only identity selection, credit inference and the reads that decide reuse.
-- No source replay, new grants, policy changes, gallery edits or work orders.
-- Roll back by restoring the intake body from 20261115182056_retained_preview_ingestion.sql.
BEGIN;
SET LOCAL lock_timeout='650ms';
SET LOCAL statement_timeout='5s';

DO $guard$
BEGIN
 IF NOT EXISTS (
   SELECT 1 FROM pg_proc WHERE oid='public.ingest_image_identity_first(jsonb)'::regprocedure
    AND md5(prosrc) IN ('f14ad3e810182aa2868a2205f1d8addc','984e77ce6ee59bc3b1a9d9cb0926b1ee')
    AND prosecdef AND NOT has_function_privilege('authenticated',oid,'execute')
    AND NOT has_function_privilege('anon',oid,'execute')
 ) THEN RAISE EXCEPTION 'identity intake or access changed, recheck custody contract'; END IF;
END $guard$;

DO $custody$
DECLARE
  ddl text := pg_get_functiondef('public.ingest_image_identity_first(jsonb)'::regprocedure);
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.ingest_image_identity_first(jsonb)'::regprocedure)
      = '984e77ce6ee59bc3b1a9d9cb0926b1ee' THEN RETURN; END IF;

  ddl := replace(ddl, $was$  v_phash_hex := COALESCE(
    nullif(p_payload->>'phash_hex',''),
    CASE WHEN v_sha IS NOT NULL THEN 'sha256:'||v_sha END
  );
  IF v_phash_hex IS NULL THEN
    RAISE EXCEPTION 'ingest_image_identity_first: need phash_hex or content_sha256';
  END IF;$was$, $now$  -- The file importers hash the actual bytes. A visual hash remains an
  -- observation on the supplied file. It cannot authorize sharing a root.
  IF v_sha IS NULL OR v_sha !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'exact_content_sha256_required';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('identity-first-sha:' || v_sha, 0));
  -- Some earlier callers used a visual key even on a SHA-bearing root.
  -- Reuse its key only with a unique, size-compatible exact digest.
  SELECT min(k.phash_hex) INTO v_phash_hex FROM image_identities k
   WHERE k.content_hash_sha256 = v_sha
  HAVING count(*) = 1 AND (max(k.file_size_bytes) IS NULL
      OR nullif(p_payload->>'file_size_bytes','') IS NULL
      OR max(k.file_size_bytes) = nullif(p_payload->>'file_size_bytes','')::bigint);
  IF v_phash_hex IS NULL AND EXISTS (SELECT FROM image_identities WHERE content_hash_sha256 = v_sha) THEN
    RAISE EXCEPTION 'exact_content_requires_reconciliation';
  END IF;
  v_phash_hex := coalesce(v_phash_hex, 'sha256:' || v_sha);$now$);

  ddl := replace(ddl, $was$    CASE WHEN v_is_own THEN v_uid END
  )
  ON CONFLICT (phash_hex) DO UPDATE SET$was$, $now$    NULL -- seen_by records custody. Authorship needs its own testimony.
  )
  ON CONFLICT (phash_hex) DO UPDATE SET$now$);

  ddl := replace(ddl, $was$    photographer_id     = COALESCE(image_identities.photographer_id, EXCLUDED.photographer_id),
    updated_at          = now()
  RETURNING id INTO v_identity_id;$was$, $now$    updated_at          = now()
  WHERE image_identities.content_hash_sha256 = EXCLUDED.content_hash_sha256
    AND (image_identities.file_size_bytes IS NULL OR EXCLUDED.file_size_bytes IS NULL
         OR image_identities.file_size_bytes = EXCLUDED.file_size_bytes)
  RETURNING id INTO v_identity_id;
  IF v_identity_id IS NULL THEN
    RAISE EXCEPTION 'exact_content_requires_reconciliation';
  END IF;$now$);

  ddl := replace(ddl, $was$       AND (NOT v_deferred OR seen_by=v_uid)$was$, $now$       AND seen_by IS NOT DISTINCT FROM v_uid
       AND content_hash = v_sha$now$);

  ddl := replace(ddl, $was$    SELECT id INTO v_existing FROM vehicle_images
     WHERE file_hash = v_sha AND source = v_source LIMIT 1;$was$, $now$    -- Do not acknowledge another account's upload or reactivate an old
    -- source. A held preview stays behind the separate review route.
    SELECT * INTO v_existing_row FROM vehicle_images
     WHERE file_hash = v_sha AND source = v_source AND user_id IS NOT DISTINCT FROM v_uid
     ORDER BY is_superseded IS TRUE OR superseded_by IS NOT NULL, id
     LIMIT 1 FOR UPDATE;
    IF FOUND THEN
      IF v_existing_row.is_superseded OR v_existing_row.superseded_by IS NOT NULL
         OR v_existing_row.ai_scan_metadata#>>'{processing_policy,mode}' = 'subscription_review'
         OR (v_existing_row.image_identity_id IS NOT NULL AND v_existing_row.image_identity_id <> v_identity_id)
         OR (nullif(p_payload->>'vehicle_id','') IS NOT NULL AND
             v_existing_row.vehicle_id IS DISTINCT FROM nullif(p_payload->>'vehicle_id','')::uuid)
         OR public.vehicle_image_holds_wrong_bytes(v_existing_row.id) IS DISTINCT FROM false
      THEN RAISE EXCEPTION 'source_receipt_requires_reconciliation'; END IF;
      v_existing := v_existing_row.id;
    END IF;$now$);

  EXECUTE ddl;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.ingest_image_identity_first(jsonb)'::regprocedure)
      IS DISTINCT FROM '984e77ce6ee59bc3b1a9d9cb0926b1ee' THEN
    RAISE EXCEPTION 'identity intake patch incomplete';
  END IF;
END $custody$;

COMMENT ON COLUMN public.image_identities.photographer_id IS
  'Legacy account pointer. Library custody was formerly sufficient to fill this field. Do not treat it as verified authorship. New identity-first submissions retain the supplier on their own appearance without assigning a photographer.';
COMMIT;
