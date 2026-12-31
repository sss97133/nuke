-- The writer returned an error on these three calls, but their exact child
-- observations subsequently became visible. Restore the original due slots
-- for a single scheduled reconciliation. Only the worker may mark work done.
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

CREATE TEMP TABLE reconcile_timeouts ON COMMIT DROP AS
WITH approved(s,p,v,child,field,original_due,failed_due) AS (VALUES
  ('d9a235b8-3924-4050-994c-9c3d59bd0f50'::uuid,'efcb8c61-1ff5-4790-890e-2e09118e87e3'::uuid,
   '0afbf942-09f9-4d0d-b6a2-ef33744d7340'::uuid,'c947cd71-d0dc-4257-9011-473a51e24601'::uuid,
   'exterior_color','2026-11-15 07:11:54.016174+00'::timestamptz,'2026-12-21 21:57:00.863951+00'::timestamptz),
  ('839d86e8-24ff-4a05-a937-0bcd506eb0da'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,
   '5813d819-18a0-479e-b291-bb3ce06a2d68'::uuid,'d76a2cc7-4ac3-4153-a518-00f4ff2bb1db'::uuid,
   'make','2026-11-16 09:01:57.52787+00'::timestamptz,'2026-12-21 23:32:17.00405+00'::timestamptz),
  ('c8cf6de9-5d34-442b-b5be-c719678735fe'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,
   '0bfcd6af-c68b-4a71-915d-858546a07b9a'::uuid,'ceedbc0f-93d8-4b00-b803-d0af438a2a26'::uuid,
   'make','2026-11-17 18:17:12.920634+00'::timestamptz,'2026-12-22 01:17:17.749584+00'::timestamptz)
)
SELECT a.*, w.last_error AS prior_error, w.attempts AS prior_attempts, c.ingested_at AS recorded_at
  FROM approved a
  JOIN public.retained_listing_property_work w ON w.source_observation_id=a.s AND w.property_id=a.p AND w.vehicle_id=a.v
  JOIN public.observation_properties r ON r.id=a.p AND r.property_key=a.field
  JOIN public.vehicles v ON v.id=a.v
  JOIN public.vehicle_observations o ON o.id=a.s AND o.vehicle_id=a.v
  JOIN public.vehicle_observations c ON c.id=a.child AND c.vehicle_id=a.v
 WHERE w.status='failed' AND w.attempts=3 AND w.last_error='canonical_request_failed'
   AND w.next_attempt_at=a.failed_due AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_at IS NULL AND w.locked_by IS NULL
   AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
   AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND o.kind IN ('listing','sale_result') AND o.property_id IS NULL
   AND o.subject_type='vehicle' AND o.subject_id IS NULL AND o.is_superseded IS FALSE
   AND c.source_observation_id=a.s AND c.property_id=a.p AND c.is_superseded IS FALSE
   AND c.source_identifier='retained_listing_'||a.field||'_v1:'||a.s::text
   AND c.extraction_method='retained_listing_property_projection_v1'
   AND public.observation_is_public(o.kind,o.structured_data)
   AND public.observation_is_public(c.kind,c.structured_data)
   AND NOT EXISTS (SELECT FROM public.vehicle_observation_private_shapes t
                    WHERE t.active AND (coalesce(o.structured_data,'{}'::jsonb) @> t.structured_match
                                     OR coalesce(c.structured_data,'{}'::jsonb) @> t.structured_match))
   AND NOT EXISTS (SELECT FROM public.vehicle_observations alt
                    WHERE alt.source_identifier=c.source_identifier AND alt.id<>a.child
                      AND alt.is_superseded IS FALSE)
   AND public.retained_listing_property_result_matches(a.s,a.p,a.child)
   AND EXISTS (SELECT FROM public.retained_listing_property_replay
                WHERE id AND projection_version='retained_description_year_v1'
                  AND previous_scan_receipt @> '{"expired_lease_replay_20261221":{"prior_error":"lease_expired","retry_attempts":1}}'
                  AND NOT previous_scan_receipt ? 'listing_timeout_retry_20261222')
 FOR UPDATE OF w FOR SHARE OF o,c,v,r;

DO $apply$
DECLARE
  selected integer := (SELECT count(*) FROM reconcile_timeouts);
  changed integer;
BEGIN
  IF selected=0 THEN RETURN; END IF;
  IF selected>3 THEN RAISE EXCEPTION 'Unexpected timeout cohort'; END IF;
  UPDATE public.retained_listing_property_work w
     SET status='pending', attempts=2, next_attempt_at=a.original_due
    FROM reconcile_timeouts a
   WHERE w.source_observation_id=a.s AND w.property_id=a.p AND w.vehicle_id=a.v
     AND w.status='failed' AND w.attempts=a.prior_attempts AND w.last_error=a.prior_error
     AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.next_attempt_at=a.failed_due
     AND w.observation_id IS NULL AND w.completed_at IS NULL;
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during reconciliation'; END IF;

  UPDATE public.retained_listing_property_replay
     SET previous_scan_receipt=previous_scan_receipt ||
         jsonb_build_object('listing_timeout_retry_20261222',jsonb_build_object(
           'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
           'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM reconcile_timeouts k)))
   WHERE id AND projection_version='retained_description_year_v1'
     AND previous_scan_receipt ? 'expired_lease_replay_20261221'
     AND NOT previous_scan_receipt ? 'listing_timeout_retry_20261222';
  IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
END
$apply$;
COMMIT;
