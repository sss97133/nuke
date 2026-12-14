-- The registry discriminates component_visible_present by component_subject_id.
-- Multiple parts on one day can share the same property, value and null legacy part
-- keys. Preserve both typed positions and the old part/side dimensions. This only
-- repairs the per-vehicle progress reader. The library flow counters do not change.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='10s';

DO $guard$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.image_stage_coverage(uuid)'::regprocedure)
      IS DISTINCT FROM 'bd8b5c1961a5ba17c2a38983afceb980'
    OR to_regprocedure('public.component_reading_current(uuid)') IS NULL THEN
  RAISE EXCEPTION 'coverage or component reader drifted, review the live definitions';
 END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.image_stage_coverage(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 WITH wo AS MATERIALIZED (
  SELECT o.id,o.descriptor_id,o.property_id,o.extraction_method,o.component_subject_id,
   -- The fold's day is the photo's capture day, read from the witnessed photo. An observation's own
   -- observed_at mixes capture, review and recording clocks (a projected property carries the time
   -- its source reading was recorded), so it is never used as the capture day. Unknown stays unknown.
   (SELECT (min(i.taken_at) AT TIME ZONE 'UTC')::date FROM public.observation_witnesses w
     JOIN public.vehicle_images i ON i.id=w.image_id
     WHERE w.observation_id=o.id AND i.taken_at IS NOT NULL AND isfinite(i.taken_at)) AS capture_day,
   CASE WHEN o.descriptor_id IS NOT NULL OR o.property_id IS NOT NULL THEN o.structured_data->>'part_key' END AS part_key,
   CASE WHEN o.descriptor_id IS NOT NULL OR o.property_id IS NOT NULL THEN o.structured_data->>'part_side' END AS part_side,
   CASE WHEN o.property_id IS NOT NULL THEN o.structured_data->>p.property_key END AS val
  FROM public.vehicle_observations o
  LEFT JOIN public.observation_properties p ON p.id=o.property_id
  WHERE o.vehicle_id=p_vehicle_id AND o.is_superseded IS NOT TRUE
   -- A retained child can outlive its source or image. Match the component reader.
   AND CASE WHEN o.extraction_method='retained_component_reading_v1'
            THEN public.component_reading_current(o.id) ELSE true END
   AND EXISTS(SELECT 1 FROM public.observation_witnesses w WHERE w.observation_id=o.id)),
 keyed AS MATERIALIZED (SELECT * FROM wo WHERE descriptor_id IS NOT NULL OR property_id IS NOT NULL),
 folds AS (
  -- A keyed row whose photo has no capture time folds with nothing: it is its own claim.
  SELECT coalesce(descriptor_id,property_id) AS key_id,part_key,part_side,component_subject_id,val,capture_day,count(*) AS n,array_agg(id) AS ids
  FROM keyed WHERE capture_day IS NOT NULL GROUP BY 1,2,3,4,5,6
  UNION ALL
  SELECT coalesce(descriptor_id,property_id),part_key,part_side,component_subject_id,val,NULL::date,1,ARRAY[id]
  FROM keyed WHERE capture_day IS NULL),
 in_fold AS (SELECT unnest(ids) AS id FROM folds WHERE n>=2),
 cited AS (
  SELECT DISTINCT c.value#>>'{}' AS id
  FROM public.vehicle_observations r
  CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(r.structured_data->'visual_sources')='array'
     THEN r.structured_data->'visual_sources' ELSE '[]'::jsonb END) v
  CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(v.value->'keyed_claim_ids')='array'
     THEN v.value->'keyed_claim_ids' ELSE '[]'::jsonb END) c
  WHERE r.vehicle_id=p_vehicle_id AND r.kind='work_record' AND r.is_superseded IS FALSE
   AND r.structured_data->>'contract'='visual_work_v1'),
 connected AS (
  SELECT k.id,k.id::text IN (SELECT id FROM cited) AS is_cited FROM keyed k
  WHERE k.id IN (SELECT id FROM in_fold) OR k.id::text IN (SELECT id FROM cited))
 SELECT jsonb_build_object(
  'checked_at',statement_timestamp(),'vehicle_id',p_vehicle_id,
  'logic_version','image_stage_coverage(vehicle)/20261214060200',
  'levels',public.image_stage_levels_json(p_vehicle_id),
  'model_gain',jsonb_build_object(
   'measure','photo direction rule 7: keyed, connected, proven, repeats folded',
   'photos',(SELECT count(*) FROM public.vehicle_images i WHERE i.vehicle_id=p_vehicle_id),
   'photos_witnessed',(SELECT count(DISTINCT w.image_id) FROM public.observation_witnesses w JOIN wo ON wo.id=w.observation_id),
   'witnessed_observations',(SELECT count(*) FROM wo),
   'keyed',(SELECT count(*) FROM keyed),
   'unkeyed',(SELECT count(*) FROM wo)-(SELECT count(*) FROM keyed),
   'keyed_with_unknown_capture_day',(SELECT count(*) FROM keyed WHERE capture_day IS NULL),
   'folded_claims',(SELECT count(*) FROM folds),
   'claims_carried_by_2plus_rows',(SELECT count(*) FROM folds WHERE n>=2),
   'connected_rows',(SELECT count(*) FROM connected),
   'cited_by_a_work_record',(SELECT count(*) FROM connected WHERE is_cited),
   'proven',0,
   'proven_basis','no store records reader agreement, receipt support or an owner decision on a claim',
   'unkeyed_by_method',coalesce((SELECT jsonb_object_agg(m,n) FROM (
      SELECT coalesce(extraction_method,'(none)') AS m,count(*) AS n FROM wo
      WHERE descriptor_id IS NULL AND property_id IS NULL GROUP BY 1 ORDER BY 2 DESC LIMIT 12) x),'{}'::jsonb),
   'open_proposals_citing_a_witnessed_reading',(SELECT count(*) FROM public.schema_proposals sp
      WHERE sp.status IN ('open','under_review','needs_changes')
       AND EXISTS(SELECT 1 FROM wo WHERE wo.id=ANY(sp.motivating_observation_ids)))));
$function$;

COMMIT;
