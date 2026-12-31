-- A private paper lies in its owner's own folder of the private bucket, and every row that names it says so.
--
-- New papers land there (lib/ownStorage, land_document_pages): user-documents/<owner>/..., opened through an address signed for
-- whoever may read it. private_paper_move gives a paper filed elsewhere in the store the same place. The caller moves the file
-- with the store's own move; the function says where to, checks that the file that arrived is the one that left, and lets the
-- rows follow in one transaction.
--
-- | Table | One row | Holds |
-- |---|---|---|
-- | private_paper_moves | a private paper whose file was moved | the address it had and has, the store's key of the file (eTag and size), and which timeline rows had a copy of the address |
--
--   private_paper_move(paper, 'plan')     where the file lies and where it goes. Changes no paper
--   private_paper_move(paper, 'follow')   the file is at its new address: the rows follow
--   private_paper_move(paper, 'back')     the file is at its old address again: the rows go back
--
-- What follows: vehicle_documents.file_url, receipts.file_url, documents.file_url, organization_ownership_verifications.document_url.
-- A timeline row names its paper by metadata.document_id; a copy of the address beside it (metadata.receipt_url) goes, because the
-- address stands in the paper's own row.
--
-- What stays: an observation keeps the address it cited, because testimony is not rewritten. Its key to the paper is
-- structured_data.receipt_id, and private_paper_moves says where a cited file lies now. Photos (vehicle_images) are not moved here.
--
-- receipts_flag_duplicate reads a receipt again when its address changes. A receipt that would come out as another one's
-- duplicate, or no longer as one, stops the move.
-- Contract: supabase/sql/test_private_paper_moves.sql. Undo: supabase/rollbacks/20261231160500_private_paper_moves_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '15s';

CREATE TABLE IF NOT EXISTS public.private_paper_moves (
  document_id uuid UNIQUE REFERENCES public.vehicle_documents(id) ON DELETE CASCADE,
  verification_id uuid UNIQUE REFERENCES public.organization_ownership_verifications(id) ON DELETE CASCADE,
  paper_id uuid GENERATED ALWAYS AS (coalesce(document_id, verification_id)) STORED PRIMARY KEY,
  old_address text NOT NULL,
  new_address text NOT NULL,
  file_key text NOT NULL,
  timeline_event_ids uuid[] NOT NULL DEFAULT '{}',
  state text NOT NULL DEFAULT 'planned' CHECK (state IN ('planned', 'moved', 'back')),
  planned_at timestamptz NOT NULL DEFAULT now(),
  settled_at timestamptz,
  CHECK (num_nonnulls(document_id, verification_id) = 1)
);
COMMENT ON TABLE public.private_paper_moves IS
  'One row per private paper whose file was moved into its owner''s own folder: the address it had and the one it has. Written by private_paper_move only; service role only. Says where a file cited by its old address lies now.';
COMMENT ON COLUMN public.private_paper_moves.document_id IS 'The paper, when it is a car''s document; else verification_id is set.';
COMMENT ON COLUMN public.private_paper_moves.verification_id IS 'The paper, when it is the proof somebody gave for a company.';
COMMENT ON COLUMN public.private_paper_moves.paper_id IS 'Whichever of the two is set: the id private_paper_move is called with.';
COMMENT ON COLUMN public.private_paper_moves.old_address IS 'Where the file was, as the rows named it. An observation still cites it.';
COMMENT ON COLUMN public.private_paper_moves.new_address IS 'Where the file is: user-documents/<owner>/papers/<paper id>/<file name>. Opens only through a signed address.';
COMMENT ON COLUMN public.private_paper_moves.planned_at IS 'When the addresses were worked out.';
COMMENT ON COLUMN public.private_paper_moves.settled_at IS 'When the rows last followed the file, or went back with it.';
COMMENT ON COLUMN public.private_paper_moves.file_key IS 'The store''s own key of the file, eTag and size, as receipts.file_content_key has it. The rows follow only a file that still has it.';
COMMENT ON COLUMN public.private_paper_moves.timeline_event_ids IS 'Timeline rows whose metadata had a copy of the old address, so the way back can give it to them again.';
COMMENT ON COLUMN public.private_paper_moves.state IS 'planned = the addresses are worked out, no row follows yet; moved = the rows name the new address; back = the rows name the old one again';
ALTER TABLE public.private_paper_moves ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.private_paper_moves FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.private_paper_moves TO service_role;

CREATE OR REPLACE FUNCTION public.private_paper_move(p_paper uuid, p_step text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  c_stored constant text := '^(https?://[^/]+/storage/v1/object/)(?:public|sign|authenticated)/([^/?#]+)/([^?#]+)$';
  m public.private_paper_moves;
  v_owner uuid;
  a text[];  -- the store, the bucket and the name in an address
  v_done text := CASE p_step WHEN 'follow' THEN 'moved' ELSE 'back' END;
  v_from text;
  v_to text;
  v_key text;
  v_standing jsonb;
  v_rows jsonb := '{}';
  n integer;
BEGIN
  IF p_step IS NULL OR p_step NOT IN ('plan', 'follow', 'back') THEN
    RAISE EXCEPTION 'private_paper_move: the step is plan, follow or back';
  END IF;
  SELECT * INTO m FROM public.private_paper_moves t WHERE t.paper_id = p_paper FOR UPDATE;

  IF p_step = 'plan' THEN
    IF m.state = 'moved' THEN
      RETURN jsonb_build_object('paper', p_paper, 'state', 'moved');
    END IF;
    SELECT d.id, NULL, d.uploaded_by, d.file_url INTO m.document_id, m.verification_id, v_owner, m.old_address
      FROM public.vehicle_documents d WHERE d.id = p_paper AND d.privacy_level IS DISTINCT FROM 'public';
    IF NOT FOUND THEN
      SELECT NULL, v.id, v.user_id, v.document_url INTO m.document_id, m.verification_id, v_owner, m.old_address
        FROM public.organization_ownership_verifications v WHERE v.id = p_paper;
    END IF;
    IF v_owner IS NULL THEN
      RAISE EXCEPTION 'private_paper_move: no private paper with an owner has this id';
    END IF;
    a := regexp_match(m.old_address, c_stored);
    -- a paper outside our store, or already in a private bucket, stays where it is
    IF a IS NULL OR NOT EXISTS (SELECT FROM storage.buckets b WHERE b.id = a[2] AND b.public) THEN
      RETURN jsonb_build_object('paper', p_paper, 'state', 'stays');
    END IF;
    -- only its owner can open the file once it is in the owner's folder
    IF EXISTS (SELECT FROM public.vehicle_documents d WHERE d.file_url = m.old_address AND (d.uploaded_by IS DISTINCT FROM v_owner OR d.privacy_level = 'public'))
       OR EXISTS (SELECT FROM public.receipts r WHERE r.file_url = m.old_address AND r.user_id IS DISTINCT FROM v_owner) THEN
      RAISE EXCEPTION 'private_paper_move: a public paper or somebody else''s names this file too';
    END IF;
    SELECT (o.metadata->>'eTag') || ':' || (o.metadata->>'size') INTO v_key
      FROM storage.objects o WHERE o.bucket_id = a[2] AND o.name = a[3] AND o.archived_at IS NULL;
    -- the file has left already: the receipts read from it kept its key
    IF v_key IS NULL THEN
      SELECT min(r.file_content_key) INTO v_key FROM public.receipts r
       WHERE r.file_url = m.old_address HAVING count(DISTINCT r.file_content_key) = 1;
    END IF;
    IF v_key IS NULL THEN
      RAISE EXCEPTION 'private_paper_move: no file at this paper''s address, and no receipt that kept its key';
    END IF;
    m.new_address := a[1] || 'authenticated/user-documents/' || v_owner || '/papers/' || p_paper || '/' || regexp_replace(a[3], '^.*/', '');
    INSERT INTO public.private_paper_moves (document_id, verification_id, old_address, new_address, file_key)
    VALUES (m.document_id, m.verification_id, m.old_address, m.new_address, v_key)
    ON CONFLICT (paper_id) DO UPDATE SET old_address = EXCLUDED.old_address, new_address = EXCLUDED.new_address, file_key = EXCLUDED.file_key,
      timeline_event_ids = '{}', state = 'planned', planned_at = now(), settled_at = NULL;
    RETURN jsonb_build_object('paper', p_paper, 'state', 'planned', 'file_key', v_key,
      'from', jsonb_build_object('bucket', a[2], 'name', a[3]),
      'to', jsonb_build_object('bucket', 'user-documents', 'name', substring(m.new_address FROM '/user-documents/(.+)$')));
  END IF;

  IF m.paper_id IS NULL THEN
    RAISE EXCEPTION 'private_paper_move: plan this paper first';
  END IF;
  IF m.state = v_done OR (p_step = 'back' AND m.state = 'planned') THEN
    RETURN jsonb_build_object('paper', p_paper, 'state', m.state);
  END IF;
  v_from := CASE p_step WHEN 'follow' THEN m.old_address ELSE m.new_address END;
  v_to := CASE p_step WHEN 'follow' THEN m.new_address ELSE m.old_address END;

  a := regexp_match(v_to, c_stored);
  SELECT (o.metadata->>'eTag') || ':' || (o.metadata->>'size') INTO v_key
    FROM storage.objects o WHERE o.bucket_id = a[2] AND o.name = a[3] AND o.archived_at IS NULL;
  IF v_key IS DISTINCT FROM m.file_key THEN
    RAISE EXCEPTION 'private_paper_move: the file is not at the address the rows would get, or is another file';
  END IF;

  SELECT jsonb_object_agg(r.id, jsonb_build_array(r.is_superseded, r.duplicate_of, r.file_content_key)) INTO v_standing
    FROM public.receipts r WHERE r.file_url = v_from;

  UPDATE public.vehicle_documents SET file_url = v_to, updated_at = now() WHERE file_url = v_from;
  GET DIAGNOSTICS n = ROW_COUNT;
  v_rows := v_rows || jsonb_build_object('vehicle_documents', n);
  UPDATE public.receipts SET file_url = v_to WHERE file_url = v_from;
  GET DIAGNOSTICS n = ROW_COUNT;
  v_rows := v_rows || jsonb_build_object('receipts', n);
  UPDATE public.documents SET file_url = v_to WHERE file_url = v_from;
  GET DIAGNOSTICS n = ROW_COUNT;
  v_rows := v_rows || jsonb_build_object('documents', n);
  UPDATE public.organization_ownership_verifications SET document_url = v_to, updated_at = now() WHERE document_url = v_from;
  GET DIAGNOSTICS n = ROW_COUNT;
  v_rows := v_rows || jsonb_build_object('organization_ownership_verifications', n);
  IF p_step = 'follow' THEN
    WITH dropped AS (
      UPDATE public.timeline_events e SET metadata = e.metadata - 'receipt_url'
       WHERE e.vehicle_id = (SELECT d.vehicle_id FROM public.vehicle_documents d WHERE d.id = m.document_id)
         AND e.metadata->>'receipt_url' = v_from RETURNING e.id
    )
    SELECT coalesce(array_agg(id), '{}') INTO m.timeline_event_ids FROM dropped;
  ELSE
    UPDATE public.timeline_events e SET metadata = e.metadata || jsonb_build_object('receipt_url', v_to)
     WHERE e.id = ANY (m.timeline_event_ids);
  END IF;
  v_rows := v_rows || jsonb_build_object('timeline_events', cardinality(m.timeline_event_ids));

  IF EXISTS (SELECT FROM public.receipts r WHERE v_standing ? r.id::text
              AND jsonb_build_array(r.is_superseded, r.duplicate_of, r.file_content_key) IS DISTINCT FROM v_standing->(r.id::text)) THEN
    RAISE EXCEPTION 'private_paper_move: a receipt of this paper would change its standing';
  END IF;

  UPDATE public.private_paper_moves t SET state = v_done, timeline_event_ids = m.timeline_event_ids, settled_at = now() WHERE t.paper_id = p_paper;
  RETURN jsonb_build_object('paper', p_paper, 'state', v_done, 'rows', v_rows);
END $function$;
COMMENT ON FUNCTION public.private_paper_move(uuid, text) IS
  'Lets the rows of a private paper follow its file into the owner''s own folder of user-documents, or back. Service role only; the caller moves the file. Steps: plan, follow, back.';
REVOKE ALL ON FUNCTION public.private_paper_move(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.private_paper_move(uuid, text) TO service_role;
COMMIT;
