-- One owner, one keyset page. The library ledger owns filing decisions.
-- Use the iOS verdict bridge on exact inventory keys. Never export local IDs,
-- locations, URLs, image content or reading text into the report.
WITH scope AS NOT MATERIALIZED (
 SELECT :owner::uuid uid, :cutoff::timestamptz cutoff, :cursor::timestamptz cursor_at, :id::uuid cursor_id
), page AS MATERIALIZED (
 SELECT i.id,i.source,i.created_at,i.vehicle_id,i.user_id,i.ai_processing_status,
        i.is_duplicate,i.is_superseded,i.superseded_by,i.image_url,
        nullif(i.exif_data->>'uuid','') AS local_id
 FROM vehicle_images i, scope s
 WHERE i.user_id=s.uid AND i.created_at>=:since::timestamptz AND i.created_at<s.cutoff
   AND (i.created_at,i.id)<(s.cursor_at,s.cursor_id)
 ORDER BY i.created_at DESC,i.id DESC LIMIT 1000
), ledger AS MATERIALIZED (
 SELECT image_id,state FROM capture_ledger_scoped_frames(
   (SELECT uid FROM scope),'UTC',null,null,ARRAY(SELECT id FROM page))
), measured AS (
 SELECT i.id,i.created_at,coalesce(i.source,'(unknown)') AS source,l.state,
   i.vehicle_id IS NOT NULL AS filed,
   coalesce(i.image_url ~ '^https?://',false) AS url,
   coalesce(i.ai_processing_status='completed',false) AS completed,
   i.is_duplicate IS TRUE OR i.is_superseded IS TRUE OR i.superseded_by IS NOT NULL AS retired,
   li.drain_state AS drain,
   CASE WHEN li.asset_local_id IS NOT NULL THEN
     encode(sha256(convert_to(:salt || li.asset_local_id,'UTF8')),'hex') END AS asset,
   coalesce(obs.reading,false) AS reading, obs.keys, obs.derived, obs.legacy, obs.subjects,
   coalesce(rec.parent = ANY(obs.projected),false) AS receipt_link,
   coalesce(rec.outcome='succeeded',false) AS receipt
 FROM page i LEFT JOIN ledger l ON l.image_id=i.id
 LEFT JOIN library_inventory li ON li.user_id=i.user_id AND li.media_type='image'
   AND li.asset_local_id=i.local_id
 LEFT JOIN LATERAL (
   SELECT bool_or(o.kind='condition' AND o.structured_data->>'analysis_kind'='image_deep_byok'
       AND o.structured_data->>'image_id'=i.id::text) AS reading,
     count(DISTINCT o.id) FILTER (WHERE o.property_id IS NOT NULL OR o.descriptor_id IS NOT NULL) AS keys,
     count(DISTINCT o.id) FILTER (WHERE proof.linked AND o.source_observation_id IS NOT NULL) AS derived,
     count(DISTINCT o.id) FILTER (WHERE proof.linked AND o.source_observation_id IS NULL) AS legacy,
     array_agg(p.id::text) FILTER (WHERE proof.linked AND o.extraction_method='cached_byok_property_projection_v1') AS projected,
     count(DISTINCT o.component_subject_id) FILTER (WHERE o.extraction_method='retained_component_reading_v1') AS subjects
   FROM observation_witnesses w JOIN vehicle_observations o ON o.id=w.observation_id
   LEFT JOIN vehicle_observations p ON p.id=coalesce(o.source_observation_id,
     CASE WHEN o.extraction_method='cached_byok_property_projection_v1'
       AND o.structured_data->>'source_observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
       THEN (o.structured_data->>'source_observation_id')::uuid END) AND p.vehicle_id=i.vehicle_id
     AND p.is_superseded IS FALSE AND p.superseded_by IS NULL
   CROSS JOIN LATERAL (SELECT (
     p.kind='condition' AND p.structured_data->>'analysis_kind'='image_deep_byok'
     AND p.structured_data->>'image_id'=i.id::text AND o.structured_data->>'image_id'=i.id::text
     AND (o.property_id IS NOT NULL OR o.descriptor_id IS NOT NULL)
     AND (o.extraction_method='retained_component_reading_v1'
       OR o.structured_data->>'source_observation_id'=p.id::text)
     AND EXISTS (SELECT 1 FROM observation_witnesses pw WHERE pw.observation_id=p.id AND pw.image_id=i.id)
   ) AS linked) proof
   WHERE w.image_id=i.id AND o.vehicle_id=i.vehicle_id
     AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
     AND (p.id IS NOT NULL OR (o.source_observation_id IS NULL
       AND o.extraction_method IS DISTINCT FROM 'cached_byok_property_projection_v1'))
     AND CASE WHEN o.extraction_method='retained_component_reading_v1'
              THEN component_reading_current(o.id) ELSE true END
 ) obs ON true
 LEFT JOIN LATERAL (
   SELECT r.outcome,r.detail->>'source_observation_id' AS parent FROM image_stage_receipts r WHERE r.image_id=i.id AND r.stage='keyed_values'
   ORDER BY r.observed_at DESC, r.id DESC LIMIT 1
 ) rec ON true
)
SELECT (SELECT count(*) FROM page) AS expected,
  (SELECT count(DISTINCT image_id) FROM ledger) AS classified_states,
  (SELECT count(*) FROM ledger) AS ledger_rows,
  (SELECT jsonb_build_array(created_at,id) FROM page ORDER BY created_at,id LIMIT 1) AS cursor,
  coalesce(jsonb_agg(to_jsonb(m)-'id'-'created_at'),'[]'::jsonb) AS frames
FROM measured m;
