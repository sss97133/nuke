-- Reconcile the benchmark's legacy-only definition on bounded candidate frames.
-- Return evidence IDs and categorical holds. Never return pixels, URLs, source
-- text or values. Do not repair a link whose current source is in doubt.
WITH frames AS MATERIALIZED (
  SELECT i.* FROM public.vehicle_images i
  WHERE i.id=ANY(:frames::uuid[]) AND i.user_id=:owner::uuid
    AND i.created_at>=:since::timestamptz AND i.created_at<:cutoff::timestamptz
), ledger AS MATERIALIZED (
  SELECT image_id,state FROM public.capture_ledger_scoped_frames(
    :owner::uuid,'UTC',NULL,NULL,ARRAY(SELECT id FROM frames))
), active AS MATERIALIZED (
  SELECT i.id,i.vehicle_id,i.ai_scan_metadata,i.image_url,
    CASE
      WHEN public.image_stage_scope_ok((SELECT config_value FROM public.platform_config
        WHERE config_key='image_stage_deep_reading'),i.user_id,i.vehicle_id) IS NOT TRUE THEN 'scope'
      WHEN i.is_sensitive IS DISTINCT FROM false OR i.is_external IS DISTINCT FROM false
        OR i.people_present IS TRUE OR i.redaction_level IS DISTINCT FROM 'none'
        OR left(i.id::text,8)='9cf5b7a4' OR left(i.vehicle_id::text,8)='9cf5b7a4'
        OR EXISTS (SELECT FROM public.photo_extracted_fields f JOIN public.image_privacy_rules r ON r.field_name=f.field_name
          WHERE f.image_id=i.id AND r.enabled AND r.applies_to='custody'
            AND length(regexp_replace(upper(f.value),'[^A-Z0-9]','','g'))>=r.min_alnum) THEN 'privacy'
      WHEN v.id IS NULL OR v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL OR v.merged_into_vehicle_id IS NOT NULL
        OR i.image_url NOT LIKE 'https://%' OR i.image_url ~ '[?#]' OR octet_length(i.image_url)>4096
        OR i.vision_gate_status IS DISTINCT FROM 'approved' OR i.duplicate_of IS NOT NULL
        OR public.vehicle_image_gallery_eligible(i::public.vehicle_images) IS NOT TRUE OR public.vehicle_image_holds_wrong_bytes(i.id) IS NOT FALSE
        OR public.image_stage_photo_block(i.vehicle_id,i.vision_gate_status::text,i.is_document,i.doc_flag,
          i.image_vehicle_match_status,i.is_sensitive,i.is_duplicate,i.is_superseded,i.is_external,
          i.image_url,i.ai_processing_status) IS NOT NULL THEN 'filing'
    END AS frame_hold
  FROM frames i JOIN ledger l ON l.image_id=i.id AND l.state='on_vehicle'
  LEFT JOIN public.vehicles v ON v.id=i.vehicle_id
  WHERE i.vehicle_id IS NOT NULL AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE
    AND i.superseded_by IS NULL AND i.image_url ~ '^https?://'
), links AS MATERIALIZED (
  SELECT DISTINCT i.id AS image, i.vehicle_id AS vehicle, i.frame_hold,
    o.id AS child,p.id AS parent,o.source_observation_id IS NOT NULL AS typed
  FROM active i JOIN public.observation_witnesses w ON w.image_id=i.id
  JOIN public.vehicle_observations o ON o.id=w.observation_id AND o.vehicle_id=i.vehicle_id
  JOIN public.vehicle_observations p ON p.id=coalesce(o.source_observation_id,
    CASE WHEN o.extraction_method='cached_byok_property_projection_v1'
      AND o.structured_data->>'source_observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN public.cached_image_projection_parent_id(o.structured_data) END) AND p.vehicle_id=i.vehicle_id
  WHERE o.is_superseded IS FALSE AND o.superseded_by IS NULL
    AND p.is_superseded IS FALSE AND p.superseded_by IS NULL
    AND p.kind='condition' AND p.structured_data->>'analysis_kind'='image_deep_byok'
    AND p.structured_data->>'image_id'=i.id::text AND o.structured_data->>'image_id'=i.id::text
    AND (o.property_id IS NOT NULL OR o.descriptor_id IS NOT NULL)
    AND (o.extraction_method='retained_component_reading_v1' OR o.structured_data->>'source_observation_id'=p.id::text)
    AND EXISTS (SELECT FROM public.observation_witnesses pw WHERE pw.observation_id=p.id AND pw.image_id=i.id)
    AND CASE WHEN o.extraction_method='retained_component_reading_v1' THEN public.component_reading_current(o.id) ELSE true END
), legacy AS MATERIALIZED (
  SELECT l.*,count(*) OVER (PARTITION BY l.image,o.property_id) AS copies
  FROM links l JOIN public.vehicle_observations o ON o.id=l.child
  WHERE NOT l.typed AND NOT EXISTS (SELECT FROM links t WHERE t.image=l.image AND t.typed)
), assessed AS (
  SELECT l.vehicle,l.image,l.child,l.parent,ow.id AS witness,pw.id AS parent_witness,
    NULLIF(p.source_url,'') IS NULL AND public.image_stage_reading_observation_id(i.ai_scan_metadata) IS NULL
      AS no_url_or_stamp,
    encode(sha256(convert_to(o.content_hash||':typed_source_v1','UTF8')),'hex') AS successor_hash,
    CASE
      WHEN l.frame_hold IS NOT NULL THEN l.frame_hold
      WHEN l.copies<>1 THEN 'duplicate_key'
      WHEN ow.id IS NULL OR pw.id IS NULL THEN 'witness'
      WHEN p.id IS DISTINCT FROM (SELECT id FROM public.image_stage_reading_parent(
        i.id,i.vehicle_id,public.image_stage_reading_observation_id(i.ai_scan_metadata)))
        OR coalesce(i.ai_scan_metadata#>>'{byok_deep_analysis,observation_id}',p.id::text)<>p.id::text
        OR (NULLIF(p.source_url,'') IS NOT NULL AND p.source_url IS DISTINCT FROM i.image_url) THEN 'source_changed'
      WHEN public.photo_reading_is_print(p.structured_data) IS NOT FALSE
        OR p.structured_data->>'scene_type'='receipt_document' THEN 'indirect'
      WHEN public.image_stage_reading_is_thin(p.agent_tier) IS NOT FALSE
        OR p.confidence_score IS NULL OR p.confidence_score NOT BETWEEN 0.6 AND 1 OR p.confidence='low'
        OR p.structured_data->>'needs_review'='true' OR p.structured_data->>'needs_clarification'='true'
        OR coalesce(p.structured_data->>'attribution_doubt','') NOT IN ('','0','false') THEN 'review'
      -- Reject replay under the writer's unique key and conflicting siblings, including withdrawals.
      WHEN EXISTS (SELECT FROM public.vehicle_observations sibling
        WHERE sibling.structured_data->>'image_id'=l.image::text
          AND sibling.structured_data->>'analysis_kind'='image_property_projection'
          AND sibling.vehicle_id=l.vehicle AND sibling.property_id=o.property_id AND sibling.id<>o.id
          AND (sibling.source_observation_id=p.id OR sibling.structured_data->>'source_observation_id'=p.id::text))
        OR EXISTS (SELECT FROM public.vehicle_observations prior
          WHERE prior.source_id=o.source_id AND prior.source_identifier=o.source_identifier AND prior.kind=o.kind
            AND prior.content_hash=encode(sha256(convert_to(o.content_hash||':typed_source_v1','UTF8')),'hex'))
        THEN 'prior'
      WHEN EXISTS (SELECT FROM public.data_set_members mbr WHERE mbr.vehicle_id=l.vehicle
        AND mbr.state='active' AND mbr.basis_type='observation' AND mbr.basis_id=o.id)
        OR EXISTS (SELECT FROM public.vehicle_card_claims c WHERE c.vehicle_id=l.vehicle AND c.observation_id=o.id)
        THEN 'cited'
      WHEN (o.kind='condition' AND o.extraction_method='cached_byok_property_projection_v1'
        AND r.namespace='core' AND r.data_type='enum' AND r.discriminator_key='image_id'
        AND o.kind=ANY(r.applies_to_kinds) AND o.kind=ANY(os.supported_observations)
        AND o.content_text IS NULL AND o.source_url IS NULL AND coalesce(o.agent_cost_cents,0)=0
        AND o.content_hash ~ '^[0-9a-f]{64}$' AND o.lineage_chain IS NULL
        AND r.deprecated_at IS NULL
        AND (m.spec->1) ? (o.structured_data->>r.property_key)
        AND o.raw_source_ref='vehicle_observations:'||p.id::text
        AND o.source_identifier='byok_image_properties_v1:'||p.id::text||':'||(o.structured_data->>'source_result_hash')||':'||r.property_key
        AND o.structured_data->>'source_result_hash' ~ '^[a-f0-9]{64}$'
        AND o.agent_model=p.agent_model AND btrim(p.agent_model)<>''
        AND o.confidence_score BETWEEN 0 AND 0.6
        AND o.observed_at=p.ingested_at AND isfinite(p.ingested_at) AND os.slug='photo_pipeline') IS NOT TRUE THEN 'provenance'
      -- Compare the original v1 transport hash byte for byte. PostgreSQL jsonb sorts
      -- keys, so preserve JS key order and the stored timestamp spelling explicitly.
      WHEN encode(sha256(convert_to(concat(
        '{"observation_id":',to_json(p.id),',"image_id":',to_json(l.image),',"vehicle_id":',to_json(l.vehicle),
        ',"model":',to_json(p.agent_model),',"method":',to_json(p.extraction_method),
        ',"recorded_at":',o.structured_data->'source_recorded_at',
        ',"state_observations":{"rust_severity":',coalesce(p.structured_data#>'{state_observations,rust_severity}','null'),
        ',"paint_state":',coalesce(p.structured_data#>'{state_observations,paint_state}','null'),
        ',"completeness":',coalesce(p.structured_data#>'{state_observations,completeness}','null'),'}}'),
        'UTF8')),'hex') IS DISTINCT FROM o.structured_data->>'source_result_hash' THEN 'hash'
      -- As in 20261003023500: no extra text or inferred capture clocks.
      WHEN o.structured_data IS DISTINCT FROM jsonb_build_object(
        r.property_key,p.structured_data->'state_observations'->m.field,'image_id',l.image,'property_key',r.property_key,
        'analysis_kind','image_property_projection','projection_version','byok_image_properties_v1',
        'source_observation_id',p.id,'source_result_hash',o.structured_data->>'source_result_hash',
        'source_extraction_method',p.extraction_method,'source_model_confidence',p.confidence_score,
        'source_recorded_at',o.structured_data->>'source_recorded_at','source_observed_at',o.structured_data->'source_observed_at',
        'observed_at_basis','source_testimony_recorded_at','capture_at',NULL,'analyzed_at',NULL,
        'claim_role','inferred','source_family','image:'||l.image::text,
        'limitation','Projection of an existing model reading of one image. Capture and analysis clocks are unverified. Not whole-vehicle condition or independent corroboration.')
        OR (o.structured_data->>'source_recorded_at')::timestamptz IS DISTINCT FROM p.ingested_at
        OR (o.structured_data->>'source_observed_at')::timestamptz IS DISTINCT FROM p.observed_at THEN 'payload'
    END AS hold
  FROM legacy l JOIN active i ON i.id=l.image
  JOIN public.vehicle_observations o ON o.id=l.child JOIN public.vehicle_observations p ON p.id=l.parent
  LEFT JOIN public.observation_sources os ON os.id=o.source_id
  LEFT JOIN public.observation_properties r ON r.id=o.property_id
  LEFT JOIN jsonb_each(:props::jsonb) m(field,spec) ON m.spec->>0=r.property_key
  LEFT JOIN public.observation_witnesses ow ON ow.observation_id=o.id AND ow.image_id=l.image AND ow.witness_role='derived'
  LEFT JOIN LATERAL (
    SELECT w.id FROM public.observation_witnesses w WHERE w.observation_id=p.id
      AND w.image_id=l.image AND w.witness_role IN ('primary','derived')
    ORDER BY w.witness_role='primary' DESC LIMIT 1
  ) pw ON true
)
SELECT statement_timestamp() AS checked_at,(SELECT count(*) FROM frames) AS sampled,
  (SELECT count(*) FROM ledger) AS classified,(SELECT count(DISTINCT image_id) FROM ledger) AS distinct_frames,
  coalesce(jsonb_agg(a ORDER BY a.child),'[]') AS claims FROM assessed a;
