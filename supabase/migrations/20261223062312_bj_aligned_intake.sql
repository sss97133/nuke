-- A merge follow-up moved 14 unfinished work rows to the same vehicle as
-- their source before the earlier 19-key handoff. Preserve that alignment.
-- No source, observation, qualification, queue priority or job changes.
-- Rollback: supabase/rollbacks/20261223062312_bj_aligned_intake_down.sql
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

-- Serialize with earlier recovery receipts. Skip work if the earlier
-- handoff is absent, covers the same source, or has been rolled back.
SELECT 1 FROM public.retained_listing_property_replay WHERE id FOR UPDATE;
CREATE TEMP TABLE bj_aligned_intake ON COMMIT DROP AS
WITH reviewed(source_id,car,retired,proposal,snapshot,page_hash,source_hash) AS (VALUES
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'4ff978ed-7df1-4bd5-85f7-bd163c8a46d9'::uuid,'e0e99f14-328f-4e92-80b1-1b520d91bf2d'::uuid,
   'a75204ae-4abf-4eec-9cb9-701482f6d9ca'::uuid,'4110f5e6-d6a3-4b48-a5c6-dd0b8effe0f7'::uuid,
   '9ec954964d22af1d8a331587be017b8bf1ae9adf09a630e220528c4000de84e2',
   '282d4169df35853b33207224626ac02643b4a1fb932b29eb42ea524e09063aba'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'6dffafb8-ba10-4a52-920d-463ef41f1d3f'::uuid,'e88eb931-4969-4665-9528-5c42ca8ec1ab'::uuid,
   'd680f9c9-1c86-456f-8fc0-acd49743e966'::uuid,'4a501de6-256e-4b3c-8770-92fc033dcf0f'::uuid,
   '8fc6c8560e259ee8d94c3b3d9d7f9a43417ca120378f21ea28c759d04e46da40',
   '4625022e7a29ee2fdc5354d34fd4422ee40c72d6d62d0908adb724268dd9c1fa')
), intended(source_id,property_id,field,due) AS (VALUES
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'235aed17-9bd3-4886-90be-9b1a8e2d1844'::uuid,'transmission_type',timestamptz '2026-11-13 13:52:45.98417+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'514cacd3-82b4-4330-b3df-e292612ee718'::uuid,'interior_color',timestamptz '2026-11-13 13:46:57.924848+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'66b2f1f6-b714-4ac0-85b6-60ba89529c1a'::uuid,'engine_displacement_l',timestamptz '2026-11-13 13:52:45.938939+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,'make',timestamptz '2026-11-13 13:52:46.107189+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'a79b528f-7d9d-46ca-96f9-96d899e81d10'::uuid,'model',timestamptz '2026-11-13 13:52:46.088514+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'ece619f7-c49a-44f7-999f-a41acf5d4dc3'::uuid,'year',timestamptz '2026-11-13 13:52:46.237621+00'),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'efcb8c61-1ff5-4790-890e-2e09118e87e3'::uuid,'exterior_color',timestamptz '2026-11-13 13:46:57.940116+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'235aed17-9bd3-4886-90be-9b1a8e2d1844'::uuid,'transmission_type',timestamptz '2026-11-13 13:42:19.919653+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'514cacd3-82b4-4330-b3df-e292612ee718'::uuid,'interior_color',timestamptz '2026-11-13 13:46:57.063832+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'66b2f1f6-b714-4ac0-85b6-60ba89529c1a'::uuid,'engine_displacement_l',timestamptz '2026-11-13 13:46:57.137943+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,'make',timestamptz '2026-11-13 13:46:57.033663+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'a79b528f-7d9d-46ca-96f9-96d899e81d10'::uuid,'model',timestamptz '2026-11-13 13:46:57.214783+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'ece619f7-c49a-44f7-999f-a41acf5d4dc3'::uuid,'year',timestamptz '2026-11-13 13:46:57.280128+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'efcb8c61-1ff5-4790-890e-2e09118e87e3'::uuid,'exterior_color',timestamptz '2026-11-13 13:46:57.327403+00')
)
SELECT o.id AS s, w.property_id AS p, r.property_key AS field, w.vehicle_id AS car,
       retired.id AS previous_car, w.last_error AS prior_error, w.attempts AS prior_attempts,
       w.next_attempt_at AS due, m.id AS proposal, s.id AS page, s.html_sha256 AS page_sha,
       o.content_hash AS observation_hash
  FROM reviewed k JOIN intended i ON i.source_id=k.source_id
  JOIN public.retained_listing_property_work w ON w.source_observation_id=k.source_id
    AND w.property_id=i.property_id AND w.next_attempt_at=i.due
    AND w.vehicle_id=k.car AND w.last_error='canonical_request_failed'
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=i.field
  JOIN public.vehicle_observations o ON o.id=k.source_id AND o.vehicle_id=k.car
    AND o.merged_from_vehicle_id=k.retired AND o.content_hash=k.source_hash
  JOIN public.vehicles v ON v.id=o.vehicle_id
  JOIN public.vehicles retired ON retired.id=o.merged_from_vehicle_id
  JOIN public.vehicle_merge_proposals m ON m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=retired.id AND m.id=k.proposal
  JOIN public.observation_sources src ON src.id=o.source_id AND src.slug='barrett-jackson'
  JOIN public.listing_page_snapshots s ON s.id=CASE WHEN o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                                    THEN substr(o.raw_source_ref,24)::uuid END
 WHERE w.status='failed' AND w.attempts=3 AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_at IS NULL AND w.locked_by IS NULL
   AND r.property_key<>'vin' AND NOT (o.structured_data ? 'vin')
   AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
   AND 'specification'=ANY(src.supported_observations) AND 'specification'=ANY(r.applies_to_kinds)
   AND o.is_superseded IS FALSE AND o.kind='listing' AND o.extraction_method='retained_native_fields_v1'
   AND o.subject_type='vehicle' AND o.subject_id IS NULL AND o.property_id IS NULL
   AND s.metadata->>'vehicle_id'=retired.id::text AND s.metadata->'vehicle_matched'='true'::jsonb
   AND retired.id<>v.id AND retired.merged_into_vehicle_id=v.id AND retired.deleted_at IS NOT NULL
   AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   AND m.status='merged' AND m.merged_at IS NOT NULL AND m.unmerged_at IS NULL
   AND NOT (m.merge_journal ? 'unmerge') AND public.retained_native_listing_source(o)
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
   AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                    WHERE child.source_identifier='retained_listing_'||r.property_key||'_v1:'||o.id::text)
   AND s.id=k.snapshot AND s.html_sha256=k.page_hash
   AND EXISTS (
     SELECT FROM public.retained_listing_property_replay a
      WHERE a.id AND a.projection_version='retained_description_year_v1'
        AND a.previous_scan_receipt#>>'{bj_short_retry_20261223,requeued}'='19'
        AND jsonb_array_length(a.previous_scan_receipt#>'{bj_short_retry_20261223,work}')=19
        AND NOT a.previous_scan_receipt#>'{bj_short_retry_20261223}' ? 'rolled_back_at'
        AND NOT a.previous_scan_receipt ? 'bj_aligned_retry_20261223'
        AND NOT EXISTS (
          SELECT FROM jsonb_array_elements(a.previous_scan_receipt#>'{bj_short_retry_20261223,work}') z
          WHERE z->>'s'=k.source_id::text))
 FOR UPDATE OF w FOR SHARE OF o,retired,v,m,r,s,src;

DO $apply$
DECLARE selected int := (SELECT count(*) FROM bj_aligned_intake);
        changed int;
BEGIN
 IF selected=0 THEN RETURN; END IF;
 IF selected>14 OR (SELECT count(DISTINCT s) FROM bj_aligned_intake)>2 THEN
   RAISE EXCEPTION 'Unexpected aligned Barrett-Jackson work';
 END IF;
 -- One attempt through the existing worker. Leave the old error, due date,
 -- source and car untouched. Only the worker may report completion.
 UPDATE public.retained_listing_property_work w
    SET status='pending',attempts=2
   FROM bj_aligned_intake c
  WHERE w.source_observation_id=c.s AND w.property_id=c.p AND w.vehicle_id=c.car
    AND w.status='failed' AND w.last_error=c.prior_error AND w.attempts=c.prior_attempts
    AND w.next_attempt_at=c.due AND w.locked_at IS NULL AND w.locked_by IS NULL
    AND w.observation_id IS NULL AND w.completed_at IS NULL;
 GET DIAGNOSTICS changed = ROW_COUNT;
 IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during handoff'; END IF;
 UPDATE public.retained_listing_property_replay
    SET previous_scan_receipt=previous_scan_receipt||
      jsonb_build_object('bj_aligned_retry_20261223',jsonb_build_object(
        'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
        'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM bj_aligned_intake k)))
  WHERE id AND projection_version='retained_description_year_v1'
    AND previous_scan_receipt ? 'bj_short_retry_20261223'
    AND NOT previous_scan_receipt ? 'bj_aligned_retry_20261223';
 IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
 RAISE NOTICE 'Reviewed aligned work, % handed back to intake',changed;
END
$apply$;
COMMIT;
