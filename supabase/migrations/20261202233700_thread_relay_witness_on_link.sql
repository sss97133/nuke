-- Thread evidence relay, two attribution fixes found on the first live runs (2026-12-02 20:44Z-20:53Z):
-- 1. thread_relay_propose_link_v1 named the vehicle's open contributor invite as witness on REVIEW rows too, so two
--    personal threads that named the car carried the builder as their speaker. The witness is now resolved only when the
--    thread links, and review/rejected rows lose it here.
-- 2. thread_relay_land_image_v1 left device_attributions.contributor_id empty; contributor_intake_file points the EXIF
--    device row at the contributor. Same here, and the rows already landed are pointed at their link's witness.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.thread_relay_propose_link_v1(p_operator uuid, p_handle_sha256 text, p_identity_sha256s text[],
  p_vehicle_id uuid, p_basis text, p_evidence jsonb, p_valid_from timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.thread_relay_rules;
  v_status text;
  v_witness uuid;
  v_witness_basis text;
  v_row public.thread_vehicle_links;
BEGIN
  IF p_handle_sha256 !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'thread_relay: handle_sha256 must be 64 hex' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM public.thread_relay_rules WHERE rule_kind = 'link_basis' AND key = p_basis AND enabled;
  IF r.key IS NULL THEN RAISE EXCEPTION 'thread_relay: unknown link basis %', p_basis USING ERRCODE = '22023'; END IF;
  IF p_evidence IS NULL OR jsonb_typeof(p_evidence) <> 'object' OR p_evidence ? 'text' THEN
    RAISE EXCEPTION 'thread_relay: evidence locates the message by id only' USING ERRCODE = '22023';
  END IF;
  v_status := CASE WHEN r.auto_link THEN 'linked' ELSE 'review' END;

  -- The person speaking for the handle, resolved only when the thread links: an identity already keyed by this phone,
  -- else the vehicle's one open invite. A review row names no witness (a personal thread that named the car is not
  -- the builder speaking).
  IF v_status = 'linked' THEN
  SELECT c.id, 'phone_sha256' INTO v_witness, v_witness_basis
    FROM public.external_identities e JOIN public.contributors c ON c.external_identity_id = e.id
   WHERE e.platform = 'contributor' AND e.metadata ->> 'phone_sha256' = ANY (coalesce(p_identity_sha256s, ARRAY[]::text[]))
   ORDER BY c.created_at LIMIT 1;
  IF v_witness IS NULL THEN
    SELECT min(i.contributor_id::text)::uuid, 'sole_open_contributor_invite' INTO v_witness, v_witness_basis
      FROM public.vehicle_contributor_invites i
     WHERE i.vehicle_id = p_vehicle_id AND i.revoked_at IS NULL AND i.expires_at > now()
    HAVING count(DISTINCT i.contributor_id) = 1;
  END IF;
  END IF;

  INSERT INTO public.thread_vehicle_links AS l (operator_user_id, handle_sha256, vehicle_id, witness_contributor_id,
    witness_basis, basis, confidence, status, evidence, valid_from, decided_at)
  VALUES (p_operator, p_handle_sha256, p_vehicle_id, v_witness, CASE WHEN v_witness IS NOT NULL THEN v_witness_basis END,
    p_basis, r.num_value, v_status, p_evidence, coalesce(p_valid_from, now()), CASE WHEN v_status = 'linked' THEN now() END)
  ON CONFLICT (handle_sha256, vehicle_id) DO UPDATE
     SET basis = EXCLUDED.basis, confidence = EXCLUDED.confidence, status = EXCLUDED.status, evidence = EXCLUDED.evidence,
         valid_from = least(l.valid_from, EXCLUDED.valid_from), decided_at = EXCLUDED.decided_at,
         witness_contributor_id = CASE WHEN EXCLUDED.status = 'linked' THEN coalesce(l.witness_contributor_id, EXCLUDED.witness_contributor_id) END,
         witness_basis = CASE WHEN EXCLUDED.status = 'linked' THEN coalesce(l.witness_basis, EXCLUDED.witness_basis) END
   WHERE l.status <> 'rejected' AND EXCLUDED.confidence > l.confidence  -- never undo a rejection, never downgrade
  RETURNING * INTO v_row;
  IF v_row.id IS NULL THEN
    SELECT * INTO v_row FROM public.thread_vehicle_links WHERE handle_sha256 = p_handle_sha256 AND vehicle_id = p_vehicle_id;
  END IF;
  RETURN jsonb_build_object('link_id', v_row.id, 'status', v_row.status, 'basis', v_row.basis, 'confidence', v_row.confidence,
    'witness_contributor_id', v_row.witness_contributor_id);
END $$;

-- guardrail-allow(testimony-write): thread_relay_land_image_v1: unchanged writer from 20261202221500 (contributor_intake_file
-- shape, dedup on vehicle_id + file_hash, private landing); this redefinition only adds the device attribution update.
CREATE OR REPLACE FUNCTION public.thread_relay_land_image_v1(p_link_id uuid, p_file jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  l public.thread_vehicle_links;
  v_sha text := lower(p_file ->> 'sha256');
  v_path text := p_file ->> 'storage_path';
  v_att text := p_file ->> 'attachment_guid';
  v_exif jsonb := CASE WHEN jsonb_typeof(p_file -> 'exif') = 'object' THEN p_file -> 'exif' ELSE '{}'::jsonb END;
  v_id uuid;
  v_dup boolean := false;
BEGIN
  SELECT * INTO l FROM public.thread_vehicle_links WHERE id = p_link_id;
  IF l.id IS NULL OR l.status <> 'linked' THEN RAISE EXCEPTION 'thread_relay: link % is not linked', p_link_id USING ERRCODE = '42501'; END IF;
  IF v_sha IS NULL OR v_sha !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'thread_relay: sha256' USING ERRCODE = '22023'; END IF;
  IF v_path IS NULL OR v_path !~ ('^user-documents/' || l.operator_user_id || '/thread-relay/' || v_sha || '/[A-Za-z0-9._ -]{1,120}$') THEN
    RAISE EXCEPTION 'thread_relay: storage_path must be user-documents/<operator>/thread-relay/<sha256>/<file>' USING ERRCODE = '22023';
  END IF;
  IF v_att IS NULL OR v_att !~ '^[A-Za-z0-9:_-]{1,120}$' THEN RAISE EXCEPTION 'thread_relay: attachment_guid' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_file ->> 'mime_type', '') !~ '^image/' THEN RAISE EXCEPTION 'thread_relay: images only' USING ERRCODE = '22023'; END IF;

  SELECT id INTO v_id FROM public.vehicle_images
   WHERE vehicle_id = l.vehicle_id AND file_hash = v_sha AND coalesce(is_superseded, false) = false LIMIT 1;
  IF v_id IS NOT NULL THEN
    v_dup := true;
  ELSE
    INSERT INTO public.vehicle_images (vehicle_id, image_url, storage_path, file_hash, file_name, filename, file_size,
      mime_type, source, is_external, exif_data, taken_at, ingest_kind, image_medium, photographer_attribution,
      is_sensitive, sensitive_type, ai_processing_status, vision_gate_status, vision_gate_agent_reasoning)
    VALUES (l.vehicle_id, '', v_path, v_sha, left(p_file ->> 'file_name', 120), left(p_file ->> 'file_name', 120),
      nullif(p_file ->> 'size_bytes', '')::bigint, left(p_file ->> 'mime_type', 64), 'imessage_thread', true,
      v_exif || jsonb_build_object('thread_relay', jsonb_build_object('link_id', l.id, 'attachment_guid', v_att,
        'message_guid', p_file ->> 'message_guid', 'received_at', p_file ->> 'received_at', 'taken_at_basis', p_file ->> 'taken_at_basis')),
      nullif(p_file ->> 'taken_at', '')::timestamptz, 'import', 'received',
      CASE WHEN l.witness_contributor_id IS NOT NULL THEN 'contributor:' || l.witness_contributor_id ELSE 'thread:' || l.id END,
      true, 'private_thread', 'skipped', 'review_needed',
      'thread_relay_v1: received in a private message thread; held private until a person publishes it')
    RETURNING id INTO v_id;
    -- trg_auto_attribute_device wrote the EXIF device row; point it at the witness, as contributor_intake_file does.
    IF l.witness_contributor_id IS NOT NULL THEN
      UPDATE public.device_attributions SET contributor_id = l.witness_contributor_id, updated_at = now()
       WHERE image_id = v_id AND contributor_id IS NULL;
    END IF;
  END IF;
  PERFORM public.thread_relay_record_item_v1(l.id, 'att:' || v_att, 'attachment', 'image',
    coalesce(nullif(p_file ->> 'received_at', '')::timestamptz, now()), NULL, CASE WHEN v_dup THEN 'duplicate:' || v_id END);
  RETURN jsonb_build_object('image_id', v_id, 'duplicate', v_dup);
END $$;

UPDATE public.thread_vehicle_links SET witness_contributor_id = NULL, witness_basis = NULL
 WHERE status <> 'linked' AND witness_contributor_id IS NOT NULL;

UPDATE public.device_attributions da SET contributor_id = l.witness_contributor_id, updated_at = now()
  FROM public.thread_vehicle_links l
  JOIN public.vehicle_images vi ON vi.vehicle_id = l.vehicle_id AND vi.source = 'imessage_thread'
   AND vi.exif_data -> 'thread_relay' ->> 'link_id' = l.id::text
 WHERE da.image_id = vi.id AND da.contributor_id IS NULL AND l.status = 'linked' AND l.witness_contributor_id IS NOT NULL;
