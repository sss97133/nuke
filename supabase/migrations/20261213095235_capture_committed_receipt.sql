-- A BEFORE INSERT trigger runs even for the losers of ON CONFLICT DO
-- NOTHING. Qualify a stored file only after the receipt won its PK. Keep
-- delivery, qualification and any new appearances in the same transaction.
-- The live writer reads status separately, never using INSERT RETURNING for
-- qualification. Realtime sees an insert followed by a same-id update.
-- Reverse by dropping the AFTER trigger and restoring the 20261213031954
-- function. No access change, new queue, historical edits or source writes.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $qualify$
DECLARE
  target regprocedure := 'public.capture_upload_appearance()'::regprocedure;
  before_hash text := '378cca451799f52cb13352206ca0d284';
  after_hash text := '753b2a33995be70be9f3094fe9c7004c';
  ddl text := pg_get_functiondef(target);
BEGIN
  IF NOT EXISTS (SELECT FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
      WHERE t.tgrelid='public.capture_upload_status'::regclass
        AND t.tgname='capture_upload_appearance' AND t.tgtype=23
        AND t.tgenabled IN ('A','O') AND p.oid=target AND p.prosecdef
        AND NOT has_function_privilege('authenticated',target,'execute')
        AND NOT has_function_privilege('anon',target,'execute')
        AND NOT has_function_privilege('service_role',target,'execute')
        AND md5(p.prosrc) IN (before_hash,after_hash)) OR EXISTS (
      SELECT FROM pg_trigger t WHERE t.tgrelid='public.capture_upload_status'::regclass
      AND t.tgname='capture_qualify_inserted_receipt' AND (t.tgfoid<>target OR t.tgtype<>5 OR t.tgenabled NOT IN ('A','O'))) THEN
    RAISE EXCEPTION 'Recheck the active private receipt assessor';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target)=after_hash THEN RETURN; END IF;
  ddl := replace(ddl, $old$  IF TG_OP = 'UPDATE' AND (OLD.appearance_id$old$,
    $new$  IF TG_OP = 'INSERT' AND TG_WHEN = 'AFTER' THEN
    -- No file evidence was published by the BEFORE trigger. Do not select
    -- a replacement if another trigger has since changed the receipt.
    UPDATE public.capture_upload_status s SET appearance_basis='assess'
      WHERE s.image_id=NEW.image_id AND s.user_id=NEW.user_id
        AND s.storage_path=NEW.storage_path AND s.appearance_id IS NULL
        AND s.appearance_basis IS NULL;
    RETURN NULL;
  END IF;
  IF TG_OP = 'INSERT' AND NEW.storage_path IS NOT NULL THEN
    NEW.appearance_id := NULL;
    NEW.appearance_basis := NULL;
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND (OLD.appearance_id$new$);
  -- A verified library replay may complete the missing key before the
  -- next stage. Reuse the normal transient retry, without polling.
  ddl := replace(ddl, $old$'projection_error','identity_race'$old$,
                       $new$'projection_error','identity_race','prior_source_unresolved'$new$);
  -- Multipart ETags describe the upload parts. They cannot be treated as
  -- a file's MD5 even when path, object owner and length are confirmed.
  ddl := replace(ddl,$old$    IF v_md5 IS NULL OR v_md5 !$old$,
    $new$    IF v_md5 ~ '^[0-9a-f]{32}-[1-9][0-9]*$' THEN
      NEW.appearance_basis := 'multipart_object_only';
      RETURN NEW;
    END IF;
    IF v_md5 IS NULL OR v_md5 !$new$);
  -- A legacy library or phone capture may hold only the stronger key.
  -- Never publish a competing key or reveal a different supplier's SHA.
  ddl := replace(ddl,$old$    IF v_root IS NULL THEN
      INSERT INTO public.image_identities$old$,
    $new$    IF EXISTS (
      SELECT FROM public.image_identities k
      JOIN public.image_appearances a ON a.image_identity_id=k.id
      WHERE k.content_hash_sha256=v_sha AND k.id IS DISTINCT FROM v_root
        AND a.source_type='local_filesystem' AND a.seen_by=NEW.user_id AND a.content_hash=v_sha
    ) THEN
      NEW.appearance_basis := 'prior_source_unresolved';
      RETURN NEW;
    END IF;
    IF v_root IS NULL THEN
      INSERT INTO public.image_identities$new$);
  EXECUTE ddl;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Incorrect capture revision %', (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  END IF;
END $qualify$;
CREATE OR REPLACE TRIGGER capture_qualify_inserted_receipt
  AFTER INSERT ON public.capture_upload_status FOR EACH ROW
  WHEN (NEW.storage_path IS NOT NULL AND NEW.appearance_basis IS NULL)
  EXECUTE FUNCTION public.capture_upload_appearance();
COMMIT;
