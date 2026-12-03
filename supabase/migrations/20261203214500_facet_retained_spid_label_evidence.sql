-- Retained SPID transcriptions belong beside the current trim claims, with their photo.
-- Extend the existing invoker reader; do not write testimony, decode an RPO, choose a
-- factory trim, or infer whether an exterior badge remains installed. A matching VIN
-- here means a match in the retained transcription, not an independently verified VIN.
-- Source relation: vehicle_observations -> canonical vehicle_images (the legacy JSON
-- image_id is the same source key projected into observation_witnesses). Both remain
-- subject to the caller's policies and the existing public image eligibility rules.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $patch$
DECLARE
  d text := pg_get_functiondef('public.vehicle_facet_items(uuid,text)'::regprocedure);
  a text := E'everything_raw AS (\n';
  z text := E'  JOIN defs d ON d.key = e.key\n),\n-- facet_grades_fold_v1:';
  addition text := $addition$
-- facet_retained_spid_label_v1: quoted label evidence, never a canonical trim vote.
spid_label_readings AS MATERIALIZED (
  SELECT o.id AS observation_id, o.observed_at, o.extraction_method,
         i.id AS image_id, coalesce(i.thumbnail_url, i.medium_url, i.image_url) AS thumb,
         btrim(r.region->>'text') AS label,
         lower(regexp_replace(btrim(r.region->>'text'), '\s+', ' ', 'g')) AS normalized
  FROM v
  JOIN public.vehicle_observations o ON o.vehicle_id = v.id
  JOIN public.vehicle_images_public i ON i.id = CASE
    WHEN o.structured_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    THEN (o.structured_data->>'image_id')::uuid END AND i.vehicle_id = v.id
  CROSS JOIN LATERAL jsonb_array_elements(CASE
    WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
    THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) r(region)
  WHERE (p_dimension IS NULL OR p_dimension IN ('trim', 'masthead'))
    AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
    AND o.structured_data->>'scene_type' = 'data_plate'
    AND public.vehicle_image_gallery_eligible(i) IS TRUE
    AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE
    AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
    AND upper(btrim(v.vin)) ~ '^[A-HJ-NPR-Z0-9]{17}$'
    AND (o.observed_at IS NULL OR o.observed_at <= statement_timestamp())
    AND (o.ingested_at IS NULL OR o.ingested_at <= statement_timestamp())
    AND upper(btrim(r.region->>'text')) ~ '^[A-Z0-9 /-]{2,60} EQUIPMENT$'
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
        THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) t(region)
      WHERE upper(btrim(t.region->>'text')) = 'SERVICE PARTS IDENTIFICATION')
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
        THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) t(region)
      WHERE upper(t.region->>'text') ~ ('(^|[^A-Z0-9])' || upper(btrim(v.vin)) || '([^A-Z0-9]|$)'))
),
spid_label_sources AS (
  SELECT DISTINCT ON (observation_id, image_id, normalized)
    observation_id, image_id, normalized, label, observed_at,
    jsonb_build_object('kind', 'image', 'class', 'reading', 'label', 'SPID label transcription',
      'method', extraction_method, 'observed_at', observed_at, 'observation_id', observation_id,
      'witness', jsonb_build_object('kind', 'image', 'id', image_id, 'thumb', thumb),
      'value', label, 'url', NULL,
      'limitation', 'Retained photo transcription; the VIN text matches this record. RPO decoding, originality and installed emblems are not established.') AS source
  FROM spid_label_readings
  ORDER BY observation_id, image_id, normalized, label COLLATE "C"
),
spid_label_values AS (
  SELECT normalized, min(label) AS label
  FROM spid_label_sources GROUP BY normalized
),
spid_label_doc AS (
  SELECT jsonb_build_object('key', 'trim.as_built.equipment_label', 'facet', 'as_built',
    'status', 'reading',
    -- Multiple equipment lines may describe additive packages. Preserve the
    -- quoted set without inventing a disagreement or selecting a trim package.
    'value', string_agg(label, E'\n' ORDER BY normalized),
    'normalized', CASE WHEN count(*) = 1 THEN min(normalized) END,
    'unit', NULL, 'rule', NULL, 'equation', NULL,
    'needed', 'Confirm the label transcription and its factory application; exterior emblem presence is separate.',
    'sources', (SELECT jsonb_agg(source ORDER BY observed_at DESC NULLS LAST, observation_id) FROM spid_label_sources),
    'sides', '[]'::jsonb) AS doc
  FROM spid_label_values HAVING count(*) > 0
),
-- facet_retained_spid_label_v1_end
$addition$;
BEGIN
  IF (SELECT prosecdef FROM pg_proc
      WHERE oid='public.vehicle_facet_items(uuid,text)'::regprocedure) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'vehicle_facet_items must remain SECURITY INVOKER for private SPID testimony';
  END IF;
  IF position('facet_retained_spid_label_v1' IN d) > 0 THEN RETURN; END IF;
  IF (length(d)-length(replace(d,a,'')))/length(a) <> 1
    OR (length(d)-length(replace(d,z,'')))/length(z) <> 1 THEN
    RAISE EXCEPTION 'vehicle_facet_items SPID reader anchors drifted';
  END IF;
  d := replace(d, a, addition || a);
  d := replace(d, z, E'  JOIN defs d ON d.key = e.key\n  UNION ALL SELECT ''trim'', 4, doc FROM spid_label_doc\n),\n-- facet_grades_fold_v1:');
  EXECUTE d;
END $patch$;
COMMIT;
