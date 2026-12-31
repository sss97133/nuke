-- After lease expiration the last 27 pending slots in the replay were moved
-- behind a week of newer listings. Restore only their original enqueue times.
-- Preserve attempt counts, per-run budgets and the writer's usual checks.
BEGIN;
SET LOCAL statement_timeout = '6s';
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

CREATE TEMP TABLE restore_mecum_slots ON COMMIT DROP AS
WITH pages(s,v,enqueued,due,fields) AS (VALUES
  ('967539cc-7abf-44e5-9fdb-ee41fa0aa35d'::uuid,'b57e9ce0-da37-487e-a169-cca562c0568c'::uuid,
   '2026-12-09 14:24:11.602692+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['exterior_color','year']),
  ('967f0a01-ef57-4168-89c6-53fd03a8fc21'::uuid,'5c936786-a292-4b66-af96-de9f53452bdf'::uuid,
   '2026-12-09 14:24:15.746008+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','vin','year']),
  ('a9c487fb-df9c-406a-b241-32684972dc6a'::uuid,'7f8989c6-9c6c-486f-90fc-e1a7f7f7b9a1'::uuid,
   '2026-12-09 14:23:55.773534+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_configuration','engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('bf5db00b-7288-4fc1-86eb-2855b2e8874c'::uuid,'267be0b7-021a-48e3-aa99-3610426ea9bf'::uuid,
   '2026-12-09 14:24:27.220783+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','vin']),
  ('bf5db00b-7288-4fc1-86eb-2855b2e8874c'::uuid,'267be0b7-021a-48e3-aa99-3610426ea9bf'::uuid,
   '2026-12-09 14:24:27.220783+00'::timestamptz,'2026-12-16 08:07:23.833847+00'::timestamptz,
   ARRAY['engine_configuration','year'])
)
SELECT a.s,a.v,w.property_id AS p,r.property_key AS field,w.created_at AS original_slot,
       w.next_attempt_at AS prior_due, w.attempts AS prior_attempts,w.last_error AS prior_error
  FROM pages a
  JOIN public.retained_listing_property_work w ON w.source_observation_id=a.s AND w.vehicle_id=a.v
  JOIN public.vehicle_observations o ON o.id=a.s AND o.vehicle_id=a.v
  JOIN public.observation_sources src ON src.id=o.source_id AND src.slug='mecum'
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=ANY(a.fields)
  JOIN public.vehicles v ON v.id=a.v
 WHERE w.status='pending' AND w.last_error='lease_expired' AND w.attempts=2
   AND w.created_at=a.enqueued AND w.created_at<w.next_attempt_at
   AND w.next_attempt_at=a.due
   AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND o.kind='sale_result' AND o.extraction_method='next_data_json_parse' AND o.is_superseded IS FALSE
   AND o.property_id IS NULL AND o.subject_type='vehicle' AND o.subject_id IS NULL
   AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
   AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND public.observation_is_public(o.kind,o.structured_data)
   AND NOT EXISTS (SELECT FROM public.vehicle_observation_private_shapes t
                    WHERE t.active AND coalesce(o.structured_data,'{}'::jsonb) @> t.structured_match)
   AND public.retained_native_listing_source(o)
   AND CASE
     WHEN r.property_key IN ('year','make','model','vin') THEN
       public.retained_listing_identity_value(r.property_key,o.structured_data->r.property_key) IS NOT NULL
     WHEN r.property_key IN ('interior_color','exterior_color') THEN
       btrim(o.structured_data->>(CASE r.property_key WHEN 'interior_color' THEN 'interior_color' ELSE 'color' END))
         !~* '^(unknown|n/a|unspecified|)$'
     WHEN r.property_key IN ('engine_displacement_l','engine_configuration','transmission_type') THEN
       public.retained_powertrain_value(r.property_key,o.structured_data->
         (CASE r.property_key WHEN 'transmission_type' THEN 'transmission' ELSE 'engine_size' END)) IS NOT NULL
   END
   AND NOT EXISTS (SELECT FROM public.vehicle_observations c
                    WHERE c.source_identifier='retained_listing_'||r.property_key||'_v1:'||a.s::text
                      AND c.is_superseded IS FALSE)
   AND EXISTS (SELECT FROM public.retained_listing_property_replay
                WHERE id AND projection_version='retained_description_year_v1'
                  AND previous_scan_receipt @> '{"expired_lease_replay_20261221":{"prior_error":"lease_expired","retry_attempts":1}}'
                  AND NOT previous_scan_receipt ? 'mecum_replay_priority_20261222')
 FOR UPDATE OF w FOR SHARE OF o,v,r;

DO $apply$
DECLARE
  selected integer := (SELECT count(*) FROM restore_mecum_slots);
  changed integer;
BEGIN
  IF selected=0 THEN RETURN; END IF;
  IF selected>27 THEN RAISE EXCEPTION 'Unexpected Mecum lease cohort'; END IF;
  UPDATE public.retained_listing_property_work w
     SET next_attempt_at=a.original_slot
    FROM restore_mecum_slots a
   WHERE w.source_observation_id=a.s AND w.property_id=a.p AND w.vehicle_id=a.v
     AND w.status='pending' AND w.attempts=a.prior_attempts AND w.last_error=a.prior_error
     AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.next_attempt_at=a.prior_due
     AND w.observation_id IS NULL AND w.completed_at IS NULL;
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during reconciliation'; END IF;

  UPDATE public.retained_listing_property_replay
     SET previous_scan_receipt=previous_scan_receipt ||
         jsonb_build_object('mecum_replay_priority_20261222',jsonb_build_object(
           'at',clock_timestamp(),'rescheduled',changed,
           'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM restore_mecum_slots k)))
   WHERE id AND projection_version='retained_description_year_v1'
     AND previous_scan_receipt ? 'expired_lease_replay_20261221'
     AND NOT previous_scan_receipt ? 'mecum_replay_priority_20261222';
  IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
END
$apply$;
COMMIT;
