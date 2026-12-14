-- One bounded page of the owner's retained, stamped readings, in source ID order.
-- See project-components.mjs for parameter validation. No pixel or model requests.
-- Read-only. Keep URLs, labels and the exact source selectors out of public logs.
WITH args AS (
 SELECT :owner::uuid AS owner_id, :vehicle::uuid AS vehicle_id, :after::uuid AS cursor_id
), scope AS MATERIALIZED (
 SELECT a.*, image_stage_scope_ok((SELECT config_value FROM platform_config
           WHERE config_key='image_stage_deep_reading'), a.owner_id,a.vehicle_id) AS allowed
 FROM args a
), page AS MATERIALIZED (
 SELECT o.id, o.vehicle_id, o.structured_data, o.source_url, o.observed_at, o.confidence_score,
        o.confidence, o.agent_tier, o.agent_model, o.source_id
 FROM scope a JOIN vehicle_observations o ON o.vehicle_id=a.vehicle_id
 WHERE o.extraction_method='reviewed_image_analysis_v1' AND o.kind='condition'
   AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
   AND o.id>a.cursor_id AND a.allowed
 ORDER BY o.id LIMIT 51
), eligible AS MATERIALIZED (
 SELECT p.id, p.vehicle_id, p.structured_data AS d, p.source_url, p.observed_at, i.id AS image_id
 FROM (SELECT * FROM page ORDER BY id LIMIT 50) p
 JOIN observation_sources os ON os.id=p.source_id AND os.slug='photo_pipeline'
 JOIN vehicles v ON v.id=p.vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
 JOIN observation_witnesses w ON w.observation_id=p.id
 JOIN vehicle_images i ON i.id=w.image_id AND i.vehicle_id=p.vehicle_id AND i.user_id=(SELECT owner_id FROM scope)
 WHERE p.structured_data->>'image_id'=i.id::text AND p.source_url=i.image_url
   AND p.id=image_stage_reading_observation_id(i.ai_scan_metadata)
   AND p.structured_data->>'analysis_kind'='image_deep_byok'
   AND p.observed_at IS NOT NULL AND isfinite(p.observed_at)
   AND p.confidence_score BETWEEN 0.6 AND 1 AND p.confidence IS DISTINCT FROM 'low'
   AND nullif(btrim(p.agent_model),'') IS NOT NULL AND image_stage_reading_is_thin(p.agent_tier) IS FALSE
   AND p.structured_data->>'needs_clarification'='false'
   AND coalesce(p.structured_data->>'needs_review','false')='false'
   AND coalesce(p.structured_data->>'attribution_doubt','false')='false'
   AND p.structured_data->>'scene_type' NOT IN ('receipt_document','unknown')
   AND photo_reading_is_print(p.structured_data) IS FALSE
   AND i.vision_gate_status='approved' AND i.is_sensitive IS FALSE AND i.is_external IS FALSE
   AND i.superseded_by IS NULL AND i.duplicate_of IS NULL AND i.redaction_level='none'
   AND octet_length(i.image_url)<=4096 AND i.people_present IS NOT TRUE AND i.image_url LIKE 'https://%' AND i.image_url !~ '[?#]'
   AND left(i.id::text,8)<>'9cf5b7a4' AND left(i.vehicle_id::text,8)<>'9cf5b7a4'
   AND image_stage_photo_block(i.vehicle_id,i.vision_gate_status::text,i.is_document,i.doc_flag,
       i.image_vehicle_match_status,i.is_sensitive,i.is_duplicate,i.is_superseded,i.is_external,
       i.image_url,i.ai_processing_status) IS NULL
   AND vehicle_image_gallery_eligible(i) AND vehicle_image_holds_wrong_bytes(i.id) IS FALSE
   -- Administrative reads bypass viewer privacy. Hold any matching custody rule here.
   AND NOT EXISTS (SELECT FROM photo_extracted_fields f JOIN image_privacy_rules r ON r.field_name=f.field_name
     WHERE f.image_id=i.id AND r.enabled AND r.applies_to='custody'
       AND length(regexp_replace(upper(f.value),'[^A-Z0-9]','','g'))>=r.min_alnum)
), labels AS MATERIALIZED (
 SELECT e.id, e.vehicle_id, e.source_url, e.observed_at, e.image_id, a.ordinality-1 AS pos,
        a.item->>'label' AS label, a.item->'bbox' AS box, a.item->'confidence' AS score
 FROM eligible e CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(e.d->'components_seen')='array'
    THEN e.d->'components_seen' ELSE '[]' END) WITH ORDINALITY a(item,ordinality)
), matches AS (
 SELECT l.*,s.subject_id,s.subject_key,s.display_name,
   count(*) OVER (PARTITION BY l.id,l.pos) AS names,
   count(*) OVER (PARTITION BY l.id,s.subject_id) AS regions
 FROM labels l JOIN subject_taxonomy s ON s.is_active AND lower(l.label)=lower(s.display_name) AND length(l.label) BETWEEN 1 AND 160
), located AS (
 SELECT m.*, (SELECT count(*) FROM vehicle_observations c
    WHERE c.vehicle_id=m.vehicle_id AND c.extraction_method='retained_component_reading_v1'
      AND c.source_observation_id=m.id AND c.component_subject_id=m.subject_id
      AND c.property_id IS NOT NULL) AS prior
 FROM matches m
)
SELECT (SELECT allowed FROM scope) AS allowed, (SELECT count(*) FROM page) AS fetched,
 (SELECT id FROM page ORDER BY id OFFSET 49 LIMIT 1) AS last_id,
 (SELECT count(*) FROM eligible) AS eligible,
 (SELECT count(*) FROM labels) AS labels,
 (SELECT count(*) FROM observation_properties WHERE property_key='component_visible_present'
    AND namespace='core' AND data_type='boolean' AND cardinality='multi'
    AND discriminator_key='component_subject_id' AND ratified_at IS NOT NULL AND deprecated_at IS NULL) AS registered,
 (SELECT count(*) FROM vehicle_observations WHERE vehicle_id=(SELECT vehicle_id FROM scope)
    AND extraction_method='retained_component_reading_v1') AS fold_rows,
 coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.id,l.pos,l.subject_id) FROM located l),'[]') AS matches;
