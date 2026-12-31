-- One vehicle. Component presence and frame conditions are different claims
-- sharing the same current source and image. No transfer of a frame condition
-- to the part, no implication of independent agreement, no membership writes.
WITH args AS (
 SELECT :owner::uuid AS owner_id, :vehicle::uuid AS vehicle_id
), scope AS MATERIALIZED (
 SELECT a.*, image_stage_scope_ok((SELECT config_value FROM platform_config
           WHERE config_key='image_stage_deep_reading'), a.owner_id,a.vehicle_id) AS allowed
 FROM args a
), retained AS MATERIALIZED (
 SELECT c.id,c.vehicle_id,c.source_observation_id,c.component_subject_id,c.structured_data
 FROM scope a JOIN vehicles v ON v.id=a.vehicle_id AND v.is_public AND v.deleted_at IS NULL
   AND v.merged_into_vehicle_id IS NULL
 JOIN vehicle_observations c ON c.vehicle_id=v.id AND c.extraction_method='retained_component_reading_v1'
 WHERE a.allowed ORDER BY c.observed_at DESC,c.id DESC LIMIT 401
), sightings AS MATERIALIZED (
 SELECT c.id AS observation,c.source_observation_id AS parent,c.vehicle_id,i.id AS frame,s.subject_key,
   c.structured_data#>'{component_reading,path}' AS selector,c.structured_data#>'{component_reading,bbox}' AS box
 FROM retained c JOIN subject_taxonomy s ON s.subject_id=c.component_subject_id AND s.is_active
 JOIN observation_witnesses w ON w.observation_id=c.id AND w.witness_role='derived'
 JOIN vehicle_images i ON i.id=w.image_id AND i.vehicle_id=c.vehicle_id AND i.user_id=(SELECT owner_id FROM scope)
 WHERE (SELECT count(*) FROM retained)<=400
   AND c.structured_data->'component_visible_present'='true'::jsonb
   AND c.structured_data->>'image_id'=i.id::text AND component_reading_current(c.id)
   AND i.vision_gate_status='approved' AND i.is_sensitive IS FALSE AND i.is_external IS FALSE
   AND i.duplicate_of IS NULL AND i.redaction_level='none' AND i.people_present IS NOT TRUE
   AND left(i.id::text,8)<>'9cf5b7a4' AND left(i.vehicle_id::text,8)<>'9cf5b7a4'
   AND image_stage_photo_block(i.vehicle_id,i.vision_gate_status::text,i.is_document,i.doc_flag,
       i.image_vehicle_match_status,i.is_sensitive,i.is_duplicate,i.is_superseded,i.is_external,
       i.image_url,i.ai_processing_status) IS NULL
   AND vehicle_image_holds_wrong_bytes(i.id) IS FALSE
   AND NOT EXISTS (SELECT FROM photo_extracted_fields f JOIN image_privacy_rules r ON r.field_name=f.field_name
     WHERE f.image_id=i.id AND r.enabled AND r.applies_to='custody'
       AND length(regexp_replace(upper(f.value),'[^A-Z0-9]','','g'))>=r.min_alnum)
), joined AS (
 SELECT a.*, coalesce(ctx.axes,'[]'::jsonb) AS frame_conditions
 FROM sightings a LEFT JOIN LATERAL (
   SELECT jsonb_agg(jsonb_build_object('property',p.property_key,'value',o.structured_data->p.property_key,
     'observation',o.id) ORDER BY p.property_key,o.id) AS axes
   FROM observation_witnesses w JOIN vehicle_observations o ON o.id=w.observation_id
   JOIN vehicle_observations parent ON parent.id=a.parent
   JOIN observation_properties p ON p.id=o.property_id AND p.namespace='core' AND p.data_type='enum'
     AND p.ratified_at IS NOT NULL AND p.deprecated_at IS NULL
   WHERE w.image_id=a.frame AND w.witness_role='derived' AND o.vehicle_id=a.vehicle_id
     AND o.source_observation_id=a.parent AND o.structured_data->>'source_observation_id'=a.parent::text
     AND o.structured_data->>'image_id'=a.frame::text AND o.extraction_method='cached_byok_property_projection_v1'
     AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
     -- The three closed mappings of project_photo_keys_v1, checked against
     -- the source scalar as well as the registered enum on the projection.
     AND o.structured_data->>'analysis_kind'='image_property_projection'
     AND o.structured_data->>p.property_key=parent.structured_data->'state_observations'->>
       CASE p.property_key
         WHEN 'image_visible_rust_severity' THEN 'rust_severity'
         WHEN 'image_visible_paint_stage' THEN 'paint_state'
         WHEN 'image_visible_assembly_state' THEN 'completeness'
       END
     AND CASE p.property_key
       WHEN 'image_visible_rust_severity' THEN o.structured_data->>p.property_key IN ('none','surface','pitting','perforation')
       WHEN 'image_visible_paint_stage' THEN o.structured_data->>p.property_key IN ('bare_metal','primer','sealer','base','clear','aged')
       WHEN 'image_visible_assembly_state' THEN o.structured_data->>p.property_key IN ('stripped','partial','assembled')
       ELSE false END
 ) ctx ON true
)
SELECT (SELECT allowed FROM scope) AS allowed,(SELECT count(*) FROM retained)>400 AS truncated,
 coalesce(jsonb_agg(to_jsonb(j) ORDER BY subject_key,frame,observation),'[]'::jsonb) AS sightings
FROM joined j;
