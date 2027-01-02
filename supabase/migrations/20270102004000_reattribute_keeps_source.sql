-- reattribute_observation: a moved row keeps the page it was read from, and a reading with its own identifier can move.
--
-- Rows: vehicle_observations and vehicle_images, one row moved from one vehicle to another: the old row is superseded and a
--   copy is written on the right vehicle.
-- 1. unique_observation is unique on (source_id, source_identifier, kind, content_hash) and counts superseded rows. The copy took
--    the same four values, so a reading that has an identifier could not be moved at all (23505). The copy's hash now names the
--    row it replaces, as follow_listing_claims does (20261223100000). Rows without an identifier keep their hash, as before.
-- 2. The copy lost what says where the row came from and how far to trust it: vehicle_images.source_url and is_external;
--    vehicle_observations.raw_source_ref, extraction_metadata, confidence_score, confidence_factors and observed_at_confidence.
--    retained_native_listing_source asks for a score of 0.6 or more, so a moved McCormick's reading would not have counted.
-- 3. The copy forgot that a reading's analysis is deferred (analysis_deferred) and that a photo's is skipped (ai_processing_status).
-- Nothing else in the body changes, and this file moves no row. First use: 20270102004500.
-- Undo: the body in 20261018180827_unfile_image_with_source_lineage.sql.
-- ALLOW_RAW_TESTIMONY_WRITE: this is the sanctioned supersession writer itself.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '3s';
DO $guard$
DECLARE v_print text := md5(pg_get_functiondef('public.reattribute_observation(text,uuid,uuid,text,uuid)'::regprocedure));
BEGIN
  IF v_print NOT IN ('80d2446a40d56654a522958dc397e909', '9547c241736cd1a64b8249c370169a7e') THEN -- gitleaks:allow (public function-definition fingerprints)
    RAISE EXCEPTION 'reattribute_observation drifted; review before replacement (md5 %)', v_print;
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.reattribute_observation(p_observation_type text, p_observation_id uuid, p_target_vehicle_id uuid, p_reason text, p_actor_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE v_old_vehicle_id UUID; v_already_superseded BOOLEAN; v_found BOOLEAN := false; v_new_observation_id UUID;
  v_copy UUID; v_audit_id UUID; v_source public.vehicle_images%ROWTYPE;
  v_unfile jsonb; v_expected jsonb;
BEGIN
  IF p_observation_type IS NULL OR p_observation_type NOT IN ('image', 'observation') THEN RAISE EXCEPTION 'observation_type must be image or observation, got %', p_observation_type; END IF;
  IF p_target_vehicle_id IS NULL AND p_observation_type <> 'image' THEN
    RAISE EXCEPTION 'only image observations can be unfiled';
  END IF;
  IF p_target_vehicle_id IS NOT NULL THEN
    PERFORM 1 FROM public.vehicles WHERE id = p_target_vehicle_id FOR KEY SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'target vehicle % does not exist', p_target_vehicle_id; END IF;
  END IF;
  IF p_observation_type = 'image' THEN
    SELECT true, vehicle_id, COALESCE(is_superseded, false) INTO v_found, v_old_vehicle_id, v_already_superseded FROM vehicle_images WHERE id = p_observation_id FOR UPDATE;
  ELSE
    SELECT true, vehicle_id, COALESCE(is_superseded, false) INTO v_found, v_old_vehicle_id, v_already_superseded FROM vehicle_observations WHERE id = p_observation_id FOR UPDATE;
  END IF;
  IF NOT v_found THEN RAISE EXCEPTION '% % not found', p_observation_type, p_observation_id; END IF;
  IF v_already_superseded THEN RETURN jsonb_build_object('success', false, 'error', 'already_superseded', 'observation_id', p_observation_id); END IF;
  IF v_old_vehicle_id IS NOT DISTINCT FROM p_target_vehicle_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'target_same_as_current', 'observation_id', p_observation_id, 'vehicle_id', v_old_vehicle_id); END IF;
  -- An unfile keeps the original source receipt and creates a pending attribution leaf.
  -- This operation requests no pixel analysis. 'skipped' is the existing pipeline state;
  -- it prevents the INSERT trigger from scheduling a new paid analysis of identical bytes.
  IF p_observation_type = 'image' AND p_target_vehicle_id IS NULL THEN
    IF p_reason IS NULL OR octet_length(p_reason)>16384 OR NOT pg_input_is_valid(p_reason,'jsonb') THEN
      RAISE EXCEPTION 'unfile requires a structured reviewed source contract';
    END IF;
    v_unfile:=p_reason::jsonb; v_expected:=v_unfile->'expected';
    IF jsonb_typeof(v_unfile) IS DISTINCT FROM 'object' OR jsonb_typeof(v_expected) IS DISTINCT FROM 'object'
       OR v_unfile->>'contract' IS DISTINCT FROM 'photo_unfile_review_v1'
       OR v_unfile->>'scope' IS DISTINCT FROM 'negative_vehicle_attribution'
       OR v_unfile->'destination_identity_asserted' IS DISTINCT FROM 'false'::jsonb
       OR nullif(btrim(v_unfile->>'reason'),'') IS NULL OR length(v_unfile->>'reason')>1000
       OR nullif(btrim(v_unfile->>'review_ref'),'') IS NULL OR length(v_unfile->>'review_ref')>2048
       OR nullif(btrim(v_unfile->>'review_method'),'') IS NULL OR length(v_unfile->>'review_method')>200
       OR nullif(btrim(v_unfile->>'review_observer'),'') IS NULL OR length(v_unfile->>'review_observer')>200
       OR jsonb_typeof(v_unfile->'reviewed_at') IS DISTINCT FROM 'string'
       OR coalesce(v_unfile->>'reviewed_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}'
       OR NOT coalesce(pg_input_is_valid(v_unfile->>'reviewed_at','timestamptz'),false) THEN
      RAISE EXCEPTION 'invalid unfile review provenance';
    END IF;
    IF NOT isfinite((v_unfile->>'reviewed_at')::timestamptz)
       OR (v_unfile->>'reviewed_at')::timestamptz > clock_timestamp()+interval '5 minutes' THEN
      RAISE EXCEPTION 'unfile requires a finite dated review within server future tolerance';
    END IF;
    SELECT * INTO STRICT v_source FROM public.vehicle_images WHERE id = p_observation_id;
    -- The actor is the authorization principal, not the observer of the visual review.
    IF p_actor_user_id IS NULL OR p_actor_user_id IS DISTINCT FROM v_source.user_id THEN
      RAISE EXCEPTION 'unfile actor must be the source account principal';
    END IF;
    IF NOT coalesce(pg_input_is_valid(v_expected->>'user_id','uuid'),false)
       OR NOT coalesce(pg_input_is_valid(v_expected->>'old_vehicle_id','uuid'),false)
       OR NOT coalesce(pg_input_is_valid(v_expected->>'created_at','timestamptz'),false)
       OR NOT coalesce(pg_input_is_valid(v_expected->>'taken_at','timestamptz'),false)
       OR coalesce(v_expected->>'source_sha256','') !~ '^[0-9a-f]{64}$' THEN
      RAISE EXCEPTION 'unfile requires exact expected source identity and clocks';
    END IF;
    IF NOT isfinite((v_expected->>'created_at')::timestamptz)
       OR NOT isfinite((v_expected->>'taken_at')::timestamptz) THEN
      RAISE EXCEPTION 'unfile requires finite expected source clocks';
    END IF;
    -- Compare-and-set under the already held source row lock. A correct re-filing
    -- or byte/clock repair after review must not be silently unfiled by a stale plan.
    IF (v_expected->>'user_id')::uuid IS DISTINCT FROM v_source.user_id
       OR (v_expected->>'old_vehicle_id')::uuid IS DISTINCT FROM v_source.vehicle_id
       OR v_expected->>'source_sha256' IS DISTINCT FROM v_source.file_hash
       OR v_expected->>'image_url' IS DISTINCT FROM v_source.image_url
       OR v_expected->>'storage_path' IS DISTINCT FROM v_source.storage_path
       OR (v_expected->>'created_at')::timestamptz IS DISTINCT FROM v_source.created_at
       OR (v_expected->>'taken_at')::timestamptz IS DISTINCT FROM v_source.taken_at THEN
      RAISE EXCEPTION 'unfile reviewed source changed; new preflight required';
    END IF;
    IF v_source.user_id IS NULL OR v_source.file_hash !~ '^[0-9a-f]{64}$'
       OR v_source.file_hash IS NULL OR v_source.storage_path IS NULL OR v_source.storage_path = ''
       OR v_source.image_url !~ '^https://' OR v_source.created_at IS NULL OR v_source.taken_at IS NULL
       OR NOT isfinite(v_source.created_at) OR NOT isfinite(v_source.taken_at)
       OR v_source.superseded_by IS NOT NULL OR v_source.superseded_at IS NOT NULL THEN
      RAISE EXCEPTION 'unfile requires a complete, current hashed source witness';
    END IF;
    v_audit_id := gen_random_uuid();
    INSERT INTO public.vehicle_images (
      vehicle_id, user_id, image_url, image_type, image_category, category, position, caption, is_primary, created_at, updated_at,
      file_name, source, exif_data, file_hash, file_size, taken_at, latitude, longitude, location_name, apple_ml_labels,
      photographer_attribution, documented_by_device, documented_by_user_id, storage_path, thumbnail_url, medium_url, large_url,
      merged_from_vehicle_id, is_superseded, superseded_by, vision_gate_status,
      is_sensitive, sensitive_type, redacted_by, redacted_at, redaction_reason, is_document,
      is_duplicate, duplicate_of, is_external, image_identity_id, is_approved, ai_processing_status, ai_scan_metadata)
    SELECT NULL, user_id, image_url, image_type, image_category, category, position, caption, false, created_at, NOW(),
      file_name, source, exif_data, file_hash, file_size, taken_at, latitude, longitude, location_name, apple_ml_labels,
      photographer_attribution, documented_by_device, documented_by_user_id, storage_path, thumbnail_url, medium_url, large_url,
      v_old_vehicle_id, false, NULL, 'pending',
      is_sensitive, sensitive_type, redacted_by, redacted_at, redaction_reason, is_document,
      is_duplicate, duplicate_of, is_external, image_identity_id, false, 'skipped',
      jsonb_build_object('reattribution', jsonb_build_object('operation', 'unfile',
        'source_image_id', p_observation_id, 'audit_id', v_audit_id, 'analysis_requested', false,
        'initial_vision_gate_status', 'pending', 'recorded_at', NOW(),
        'review_contract',v_unfile->>'contract','review_ref',v_unfile->>'review_ref',
        'review_method',v_unfile->>'review_method','review_observer',v_unfile->>'review_observer',
        'reviewed_at',v_unfile->'reviewed_at'))
    FROM public.vehicle_images WHERE id = p_observation_id RETURNING id INTO v_new_observation_id;
    -- The existing duplicate trigger may mark this row duplicate_of its ancestor.
    -- Do not clear that true duplicate flag: downstream lineage collapses it to ONE source photo.
    UPDATE public.vehicle_images SET is_superseded = true, superseded_at = NOW(), superseded_by = v_new_observation_id
      WHERE id = p_observation_id;
    INSERT INTO public.reattribution_audit
      (id, observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
    VALUES (v_audit_id, 'image', p_observation_id, v_old_vehicle_id, v_new_observation_id, NULL, p_reason, p_actor_user_id);
    RETURN jsonb_build_object('success', true, 'observation_type', 'image', 'old_observation_id', p_observation_id,
      'old_vehicle_id', v_old_vehicle_id, 'new_observation_id', v_new_observation_id, 'new_vehicle_id', NULL,
      'merged_from_vehicle_id', v_old_vehicle_id, 'reason', p_reason, 'superseded_at', NOW(),
      'audit_id', v_audit_id, 'analysis_requested', false, 'vision_gate_status', 'pending');
  END IF;
  -- The target may already hold this image (same image_url, live): supersede onto that copy instead of minting a
  -- second one. A hybrid row's Barrett-Jackson photos are exact copies of the docket car's own row (2026-10-15).
  IF p_observation_type = 'image' THEN
    SELECT t.id INTO v_copy FROM vehicle_images t
     WHERE t.vehicle_id = p_target_vehicle_id AND COALESCE(t.is_superseded, false) = false
       AND t.image_url = (SELECT s.image_url FROM vehicle_images s WHERE s.id = p_observation_id)
     ORDER BY t.created_at, t.id LIMIT 1;
    IF v_copy IS NOT NULL THEN
      UPDATE vehicle_images SET is_superseded = true, superseded_at = NOW(), superseded_by = v_copy WHERE id = p_observation_id;
      INSERT INTO reattribution_audit (observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
      VALUES (p_observation_type, p_observation_id, v_old_vehicle_id, v_copy, p_target_vehicle_id,
              p_reason || ' (the target already held this image; superseded onto its copy)', p_actor_user_id);
      RETURN jsonb_build_object('success', true, 'observation_type', p_observation_type, 'old_observation_id', p_observation_id,
        'old_vehicle_id', v_old_vehicle_id, 'new_observation_id', v_copy, 'new_vehicle_id', p_target_vehicle_id,
        'onto_existing_copy', true, 'reason', p_reason, 'superseded_at', NOW());
    END IF;
  END IF;
  IF p_observation_type = 'image' THEN
    INSERT INTO vehicle_images (
      vehicle_id, user_id, image_url, image_type, image_category, category, position, caption, is_primary, created_at, updated_at,
      file_name, source, exif_data, file_hash, file_size, taken_at, latitude, longitude, location_name, apple_ml_labels,
      photographer_attribution, documented_by_device, documented_by_user_id, storage_path, thumbnail_url, medium_url, large_url,
      merged_from_vehicle_id, is_superseded, superseded_by, vision_gate_status, source_url, is_external, ai_processing_status)
    SELECT p_target_vehicle_id, user_id, image_url, image_type, image_category, category, position, caption, is_primary, created_at, NOW(),
      file_name, source, exif_data, file_hash, file_size, taken_at, latitude, longitude, location_name, apple_ml_labels,
      photographer_attribution, documented_by_device, documented_by_user_id, storage_path, thumbnail_url, medium_url, large_url,
      v_old_vehicle_id, false, NULL, 'pending', source_url, is_external,
      CASE WHEN ai_processing_status = 'skipped' THEN 'skipped' ELSE 'pending' END
    FROM vehicle_images WHERE id = p_observation_id RETURNING id INTO v_new_observation_id;
    UPDATE vehicle_images SET is_superseded = true, superseded_at = NOW(), superseded_by = v_new_observation_id WHERE id = p_observation_id;
  ELSE
    INSERT INTO vehicle_observations (
      vehicle_id, kind, source_id, source_identifier, source_url, content_text, content_hash, structured_data, confidence,
      observed_at, ingested_at, observer_id, observer_raw, submitted_by_user_id, agent_tier, agent_model, extraction_method,
      rank, merged_from_vehicle_id, is_superseded, superseded_by, raw_source_ref, extraction_metadata,
      confidence_score, confidence_factors, observed_at_confidence, analysis_deferred)
    SELECT p_target_vehicle_id, kind, source_id, source_identifier, source_url, content_text,
      -- unique_observation holds (source, identifier, kind, hash): the copy's hash names the row it replaces.
      CASE WHEN source_identifier IS NULL THEN content_hash
           ELSE encode(sha256(convert_to(content_hash || ':reattributed_v1:' || id::text, 'UTF8')), 'hex') END,
      structured_data, confidence,
      observed_at, NOW(), observer_id, observer_raw, submitted_by_user_id, agent_tier, agent_model, extraction_method,
      rank, v_old_vehicle_id, false, NULL, raw_source_ref, extraction_metadata,
      confidence_score, confidence_factors, observed_at_confidence, analysis_deferred
    FROM vehicle_observations WHERE id = p_observation_id RETURNING id INTO v_new_observation_id;
    UPDATE vehicle_observations SET is_superseded = true, superseded_at = NOW(), superseded_by = v_new_observation_id WHERE id = p_observation_id;
  END IF;
  INSERT INTO reattribution_audit (observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
  VALUES (p_observation_type, p_observation_id, v_old_vehicle_id, v_new_observation_id, p_target_vehicle_id, p_reason, p_actor_user_id);
  RETURN jsonb_build_object('success', true, 'observation_type', p_observation_type, 'old_observation_id', p_observation_id, 'old_vehicle_id', v_old_vehicle_id,
    'new_observation_id', v_new_observation_id, 'new_vehicle_id', p_target_vehicle_id, 'merged_from_vehicle_id', v_old_vehicle_id, 'reason', p_reason, 'superseded_at', NOW());
END; $function$;
COMMIT;
