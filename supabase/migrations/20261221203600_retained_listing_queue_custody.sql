-- Retry 35 exhausted work keys through the normal listing intake. An old
-- vehicle_id cannot finish after a merge, even with a valid new projection.
-- Only change that queue pointer when the current parent, retired vehicle,
-- survivor and completed merge agree. Never move or invent testimony.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM cron.job j JOIN public.job_registry g USING (jobname)
     WHERE j.jobname='project-retained-listing-properties' AND j.active AND g.status='active'
       AND j.schedule='1-59/5 * * * *' AND j.command LIKE '%retained_listing_property_drain_v1%'
  ) THEN RAISE EXCEPTION 'Retained listing worker paused or changed'; END IF;
END
$guard$;

-- The keys are public parent observations, not vehicle identity guesses.
-- Failed calls need an already-current result. The Craigslist year and
-- Mecum fields require their source-specific witnesses and validation.
CREATE TEMP TABLE custody_retry ON COMMIT DROP AS
WITH candidates(s, error, fields) AS (VALUES
    ('16a85910-fb94-4b11-aeb8-af42036f9133'::uuid,'lease_expired',
     ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
    ('1c23634d-706b-4b85-adc4-5f8649016691'::uuid,'lease_expired',
     ARRAY['make']),
    ('4490c655-b109-4f8e-a47d-69d59b848ac9'::uuid,'lease_expired',
     ARRAY['make','model','year']),
    ('62946e74-d43f-40f0-a9c7-569c9dc6d801'::uuid,'lease_expired',
     ARRAY['exterior_color','model','year']),
    ('8c80b150-b6ac-4856-9811-6fb089db5e51'::uuid,'lease_expired',
     ARRAY['make','model','year']),
    ('bc99fd3f-f93c-45f4-9d1b-8b42c87d9f76'::uuid,'canonical_request_failed',
     ARRAY['interior_color']),
    ('c1bce562-f3dd-4f72-844f-a9260d0fe087'::uuid,'canonical_request_failed',
     ARRAY['engine_displacement_l']),
    ('c7091efb-228c-4551-8283-03c9515eb857'::uuid,'lease_expired',
     ARRAY['engine_displacement_l','exterior_color','make','model','year']),
    ('c83e86ac-34d3-4daf-aa4c-e298f5b42293'::uuid,'canonical_request_failed',
     ARRAY['make']),
    ('c85114e5-0cb1-4ace-898a-aae166da0e9b'::uuid,'canonical_request_failed',
     ARRAY['model']),
    ('dcbf1ddc-bb09-4504-a8dd-8a32db6f8a22'::uuid,'lease_expired',
     ARRAY['exterior_color','interior_color','make','model','year']),
    ('de5bc2b2-97b3-4c97-a453-01c8a629992d'::uuid,'stale_claim_recovery',
     ARRAY['year']),
    ('f3a57c64-0e40-40fe-8877-661f8684dcc4'::uuid,'lease_expired',
     ARRAY['engine_displacement_l','exterior_color','make','model'])
)
SELECT w.source_observation_id AS s, w.property_id AS p, w.vehicle_id AS old_car,
       o.vehicle_id AS current_car, w.last_error AS prior_error, w.next_attempt_at AS due,
       r.property_key AS field, w.attempts AS prior_attempts
  FROM candidates c
  JOIN public.retained_listing_property_work w ON w.source_observation_id=c.s AND w.last_error=c.error
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=ANY(c.fields)
  JOIN public.vehicle_observations o ON o.id=w.source_observation_id
  JOIN public.vehicles v ON v.id=o.vehicle_id
  JOIN public.vehicles old ON old.id=w.vehicle_id
  JOIN public.observation_sources src ON src.id=o.source_id
 WHERE w.status='failed' AND w.attempts=3 AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_by IS NULL AND w.locked_at IS NULL
   AND w.next_attempt_at BETWEEN timestamptz '2026-11-12 13:47:02.882501+00'
                             AND timestamptz '2026-11-18 23:57:04.927209+00'
   AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
   AND o.is_superseded IS FALSE AND o.kind IN ('listing','sale_result') AND o.property_id IS NULL
   AND o.subject_type='vehicle' AND o.subject_id IS NULL
   AND public.observation_is_public(o.kind,o.structured_data)
   AND NOT EXISTS (SELECT FROM public.vehicle_observation_private_shapes sh
                    WHERE sh.active AND coalesce(o.structured_data,'{}'::jsonb) @> sh.structured_match)
   AND v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND v.merged_into_vehicle_id IS NULL
   AND CASE c.error
     WHEN 'canonical_request_failed' THEN
       w.vehicle_id=o.vehicle_id AND EXISTS (
         SELECT FROM public.vehicle_observations a
          WHERE a.source_identifier='retained_listing_'||r.property_key||'_v1:'||o.id::text
            AND a.extraction_method='retained_listing_property_projection_v1'
            AND a.source_observation_id=o.id AND a.property_id=r.id AND a.vehicle_id=o.vehicle_id
            AND a.is_superseded IS FALSE AND public.retained_listing_property_result_matches(o.id,r.id,a.id)
          FOR SHARE OF a)
     WHEN 'stale_claim_recovery' THEN
       w.vehicle_id=o.vehicle_id AND src.slug='craigslist' AND r.property_key='year'
       AND 'listing'=ANY(src.supported_observations) AND public.retained_craigslist_year_witness(o) IS NOT NULL
     WHEN 'lease_expired' THEN
       src.slug='mecum' AND o.extraction_method='next_data_json_parse'
       AND w.vehicle_id<>o.vehicle_id AND o.merged_from_vehicle_id=w.vehicle_id
       AND old.deleted_at IS NOT NULL AND old.merged_into_vehicle_id=o.vehicle_id
       AND old.year=v.year AND lower(old.make)=lower(v.make) AND lower(old.model)=lower(v.model)
       AND (nullif(btrim(old.vin),'') IS NULL OR nullif(btrim(v.vin),'') IS NULL
            OR upper(btrim(old.vin))=upper(btrim(v.vin)))
       AND EXISTS (SELECT FROM public.vehicle_merge_proposals m
                    WHERE m.primary_vehicle_id=o.vehicle_id AND m.duplicate_vehicle_id=w.vehicle_id
                      AND m.status='merged' AND m.merged_at IS NOT NULL AND m.unmerged_at IS NULL
                      AND NOT coalesce(m.merge_journal ? 'unmerge',false)
                    FOR SHARE OF m)
       AND public.retained_native_listing_source(o)
       AND CASE
         WHEN r.property_key IN ('year','make','model') THEN
           public.retained_listing_identity_value(r.property_key,o.structured_data->r.property_key) IS NOT NULL
         WHEN r.property_key IN ('interior_color','exterior_color') THEN
           btrim(o.structured_data->>(CASE r.property_key WHEN 'interior_color' THEN 'interior_color' ELSE 'color' END))
             !~* '^(unknown|n/a|unspecified|)$'
         WHEN r.property_key IN ('engine_displacement_l','transmission_type') THEN
           public.retained_powertrain_value(r.property_key,o.structured_data->
             (CASE r.property_key WHEN 'transmission_type' THEN 'transmission' ELSE 'engine_size' END)) IS NOT NULL
         ELSE false
       END
     ELSE false
   END
   AND NOT EXISTS (SELECT FROM public.retained_listing_property_replay
                    WHERE id AND previous_scan_receipt ? 'listing_custody_retry_20261221')
 FOR UPDATE OF w FOR SHARE OF o, v, old, r, src;

DO $apply$
DECLARE
  selected integer := (SELECT count(*) FROM custody_retry);
  changed integer;
BEGIN
  IF selected=0 THEN RETURN; END IF;
  IF selected>35 OR (SELECT count(*) FROM custody_retry WHERE current_car<>old_car)>30 THEN
    RAISE EXCEPTION 'Listing custody retry exceeds the inspected cohort';
  END IF;
  UPDATE public.retained_listing_property_work w
     SET vehicle_id=c.current_car, status='pending', attempts=2
    FROM custody_retry c
   WHERE w.source_observation_id=c.s AND w.property_id=c.p AND w.vehicle_id=c.old_car
     AND w.status='failed' AND w.last_error=c.prior_error AND w.attempts=c.prior_attempts
     AND w.next_attempt_at=c.due AND w.locked_by IS NULL AND w.locked_at IS NULL
     AND w.observation_id IS NULL AND w.completed_at IS NULL;
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during recovery'; END IF;

  -- Retain the exact old and new queue pointers and prior state. The original
  -- clock and error stay on the work row until the scheduled worker acts.
  UPDATE public.retained_listing_property_replay
     SET previous_scan_receipt=coalesce(previous_scan_receipt,'{}'::jsonb) ||
         jsonb_build_object('listing_custody_retry_20261221',jsonb_build_object(
           'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
           'work',(SELECT jsonb_agg(to_jsonb(c) ORDER BY s,p) FROM custody_retry c)))
   WHERE id AND projection_version='retained_description_year_v1'
     AND NOT coalesce(previous_scan_receipt ? 'listing_custody_retry_20261221',false);
  IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
  PERFORM pg_stat_clear_snapshot();
  IF EXISTS (SELECT FROM pg_stat_activity WHERE wait_event_type='Lock') THEN
    RAISE EXCEPTION 'Lock wait during listing custody retry';
  END IF;
END
$apply$;
COMMIT;
