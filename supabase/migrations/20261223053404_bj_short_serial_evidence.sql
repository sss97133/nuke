-- Five public Barrett-Jackson lots show one short serial next to the style.
-- Each matches the current vehicle and the same reviewed merge and lot URLs.
-- Keep the printed serial out of listing fields and never change either VIN.
-- Rollback: supabase/rollbacks/20261223053404_bj_short_serial_evidence_down.sql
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

DO $patch$
DECLARE
 target constant regprocedure := 'public.retained_native_listing_source(public.vehicle_observations)'::regprocedure;
 definition text := pg_get_functiondef(target);
 current_body text;
 next_body text;
 expected text;
 original_acl aclitem[];
 original_path text[];
 original_owner oid;
BEGIN
 SELECT prosrc,proacl,proconfig,proowner INTO STRICT current_body,original_acl,original_path,original_owner
 FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s' AND prokind='f';
 -- The second pair includes the existing early exit for unrelated sources.
 -- Leave that optimization and the original sixteen reviews exactly as found.
 IF md5(current_body) IN ('90faa9c87dc23c7f02d0ed9abc776582','f39c77a61c29c6d502ce96a847c3dcf5') THEN RETURN; END IF;
 expected := CASE md5(current_body)
    WHEN 'a956a63380fc7722e4171005e8243fcf' THEN '90faa9c87dc23c7f02d0ed9abc776582'
    WHEN '85de3ca1b97a35c0805dd5d004393da5' THEN 'f39c77a61c29c6d502ce96a847c3dcf5' END;
 IF expected IS NULL OR length(definition)-length(replace(definition,current_body,''))<>length(current_body) THEN
   RAISE EXCEPTION 'Native source owner changed, review before proceeding';
 END IF;
 next_body := current_body;
 next_body := replace(next_body,$old$       JOIN (VALUES$old$,$new$       JOIN (
         SELECT earlier.*,NULL::text AS serial_sha,NULL::text AS data_sha
         FROM (VALUES$new$);
 next_body := replace(next_body,$old$       ) proof(source_id,car,proposal,page_sha,observation_hash)$old$,$new$         ) earlier
         UNION ALL VALUES
         -- bj_short_serial_v1. Each archived lot names one pre-1981 serial
         -- below the parser's VIN length. Bind that label to the existing
         -- vehicle and the full reviewed document. Never project a VIN.
        ('0252c6cb-dfa8-479d-bad1-1aff44e97cea'::uuid,'f7580916-6d25-42fb-b3bf-51051a2e8d7b'::uuid,'bf6f0083-03fc-4911-9c98-c6afafa4eb05'::uuid,
         '7f20aa962e9a3869fec9ce47d0d407c7a52a940ebaf194fb31a66811885e6d3e','228b0bb90a1dcb9529eec3aeee0930e56a610d3e6cc22bf4e29a8c8c8f8ccb8b',
         '035d305f79508728ffd6cb726db88c72ea8c369d546933949e56068f65561ac5','e0fe814266534c192ba29501bd17bbbff5915a03670556ba1eafaed97cc81f62'),
        ('7b142ebc-3aa5-4336-bc85-8e5c05505e7c'::uuid,'788f2e61-5292-4baf-8e69-6b214e526d94'::uuid,'714fa166-2f51-4916-b949-954fc73695df'::uuid,
         '47fb5828981f6b35db2910649b80ca95cdc1f92b507938d10bdd07ca4dfeb2d5','ef570010be44a29ff6ab8276e917de54aca11084402d5ed30eb2ee7cf32d1438',
         '9ce96781a0f97bf097fa7956bd391c8b9c8ce526be67f2dfab74344cd2370102','39fbb779c0059ac4d4595504767cf41518c537c51597ab02348e3bf395274a00'),
        ('96badbd0-f725-4049-a6e1-b8622cf696fe'::uuid,'d8c2b6bb-3a0a-4b4d-9822-18596d8fda3d'::uuid,'8ddec466-5ad4-41e0-92d1-e5124c83db15'::uuid,
         '541c996086c83b6a311112ea31fcf228ae4abcfa6fb724e751a217b076e1cdc4','bad35dfa4103ae0d37bf7d27aeaa46f97031b91134c8007d770af898bf383f5f',
         'd28d0472589bb763415d8bb9f6dd88cdb5c2b94e5d8a4439b60f1d7c55f7baf8','3f6c7b5c26993ebce67dd26c7fcf44007cb51e47279a63009e109f1f63b556f7'),
        ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'4ff978ed-7df1-4bd5-85f7-bd163c8a46d9'::uuid,'a75204ae-4abf-4eec-9cb9-701482f6d9ca'::uuid,
         '9ec954964d22af1d8a331587be017b8bf1ae9adf09a630e220528c4000de84e2','282d4169df35853b33207224626ac02643b4a1fb932b29eb42ea524e09063aba',
         'c88385b6438d666db5e981c5b9c3abd4fe3add74f1e183171d088ce762c49173','0156a07bb5d737e441a13284a5758f7837fc57c9f18264c4490038db87c8e469'),
        ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'6dffafb8-ba10-4a52-920d-463ef41f1d3f'::uuid,'d680f9c9-1c86-456f-8fc0-acd49743e966'::uuid,
         '8fc6c8560e259ee8d94c3b3d9d7f9a43417ca120378f21ea28c759d04e46da40','4625022e7a29ee2fdc5354d34fd4422ee40c72d6d62d0908adb724268dd9c1fa',
         '34ff391a09d94b001c84c427978041178e59aee767d48e437c02b99b5b95f4f2','eaeb75158441b77a5a896b8b2e49c29e08cd32cc3eadf38c42cd77a0de59c7b8')
       ) proof(source_id,car,proposal,page_sha,observation_hash,serial_sha,data_sha)$new$);
 next_body := replace(next_body,$old$         AND q.structured_data->>'vin'=v.vin
         AND ((v.year<1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{11,13}$')
           OR (v.year>=1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{17}$'))$old$,$new$         AND CASE WHEN proof.serial_sha IS NULL THEN
              q.structured_data->>'vin'=v.vin
              AND ((v.year<1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{11,13}$')
                OR (v.year>=1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{17}$'))
            ELSE
              v.year<1981 AND v.vin ~ '^[A-Z0-9]{8,9}$'
              AND encode(sha256(convert_to(v.vin,'UTF8')),'hex')=proof.serial_sha
              AND NOT (q.structured_data ? 'vin') AND q.structured_data=p.structured_data
              AND encode(sha256(convert_to(q.structured_data::text,'UTF8')),'hex')=proof.data_sha
            END$new$);
 IF md5(next_body)<>expected THEN RAISE EXCEPTION 'Unexpected serial qualification'; END IF;
 EXECUTE replace(definition,current_body,next_body);
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM original_acl AND proconfig IS NOT DISTINCT FROM original_path
     AND proowner=original_owner AND prosrc=next_body AND md5(prosrc)=expected) THEN
   RAISE EXCEPTION 'Unexpected native source owner';
 END IF;
END
$patch$;

-- Three sets of work keys already follow the current car. Two retain the
-- pre-merge key. Pin each starting state and preserve it in the retry journal.
CREATE TEMP TABLE bj_serial_custody ON COMMIT DROP AS
WITH reviews(parent,reviewed_car,reason,fields) AS (VALUES
  ('0252c6cb-dfa8-479d-bad1-1aff44e97cea'::uuid,'f7580916-6d25-42fb-b3bf-51051a2e8d7b'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('7b142ebc-3aa5-4336-bc85-8e5c05505e7c'::uuid,'788f2e61-5292-4baf-8e69-6b214e526d94'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('96badbd0-f725-4049-a6e1-b8622cf696fe'::uuid,'d8c2b6bb-3a0a-4b4d-9822-18596d8fda3d'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'e0e99f14-328f-4e92-80b1-1b520d91bf2d'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'e88eb931-4969-4665-9528-5c42ca8ec1ab'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year'])
)
SELECT o.id AS s, w.property_id AS p, r.property_key AS field, w.vehicle_id AS old_car,
       v.id AS current_car, w.last_error AS prior_error, w.attempts AS prior_attempts,
       w.next_attempt_at AS due, m.id AS proposal, s.id AS page, s.html_sha256 AS page_sha,
       o.content_hash AS observation_hash
  FROM reviews k
  JOIN public.retained_listing_property_work w ON w.source_observation_id=k.parent
    AND w.vehicle_id=k.reviewed_car AND w.last_error=k.reason
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=ANY(k.fields)
  JOIN public.vehicle_observations o ON o.id=k.parent AND w.vehicle_id IN (o.vehicle_id,o.merged_from_vehicle_id)
  JOIN public.vehicles v ON v.id=o.vehicle_id
  JOIN public.vehicles retired ON retired.id=o.merged_from_vehicle_id
  JOIN public.vehicle_merge_proposals m ON m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=retired.id
  JOIN public.observation_sources src ON src.id=o.source_id AND src.slug='barrett-jackson'
  JOIN public.listing_page_snapshots s ON s.id=CASE WHEN o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                                    THEN substr(o.raw_source_ref,24)::uuid END
 WHERE w.status='failed' AND w.attempts=3 AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_at IS NULL AND w.locked_by IS NULL
   AND w.next_attempt_at BETWEEN timestamptz '2026-11-13 13:42:08.325372+00' AND timestamptz '2026-11-13 13:52:46.541334+00'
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
   AND EXISTS (SELECT FROM public.retained_listing_property_replay
                WHERE id AND projection_version='retained_description_year_v1'
                  AND previous_scan_receipt ? 'listing_custody_retry_20261221'
                  AND previous_scan_receipt ? 'bj_merged_retry_20261223'
                  AND NOT previous_scan_receipt ? 'bj_short_retry_20261223')
 FOR UPDATE OF w FOR SHARE OF o,retired,v,m,r,s,src;

DO $apply$
DECLARE selected int := (SELECT count(*) FROM bj_serial_custody);
        changed int;
BEGIN
 IF selected=0 THEN RETURN; END IF;
 IF selected>33 OR (SELECT count(DISTINCT s) FROM bj_serial_custody)>5 THEN
   RAISE EXCEPTION 'Unexpected Barrett-Jackson cohort';
 END IF;
 -- Keep the original error and due time. Only the scheduled worker may
 -- create a child or report completion after verifying its source.
 UPDATE public.retained_listing_property_work w
    SET status='pending',attempts=2,vehicle_id=c.current_car
   FROM bj_serial_custody c
  WHERE w.source_observation_id=c.s AND w.property_id=c.p AND w.vehicle_id=c.old_car
    AND w.status='failed' AND w.last_error=c.prior_error AND w.attempts=c.prior_attempts
    AND w.next_attempt_at=c.due AND w.locked_at IS NULL AND w.locked_by IS NULL
    AND w.observation_id IS NULL AND w.completed_at IS NULL;
 GET DIAGNOSTICS changed = ROW_COUNT;
 IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during handoff'; END IF;
 UPDATE public.retained_listing_property_replay
    SET previous_scan_receipt=previous_scan_receipt||
      jsonb_build_object('bj_short_retry_20261223',jsonb_build_object(
        'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
        'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM bj_serial_custody k)))
  WHERE id AND projection_version='retained_description_year_v1'
    AND previous_scan_receipt ? 'listing_custody_retry_20261221'
    AND previous_scan_receipt ? 'bj_merged_retry_20261223'
    AND NOT previous_scan_receipt ? 'bj_short_retry_20261223';
 IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
 RAISE NOTICE 'Reviewed short-serial work, % handed back to intake',changed;
END
$apply$;
COMMIT;
