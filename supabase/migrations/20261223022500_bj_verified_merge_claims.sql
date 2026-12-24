-- A completed merge moved these original, public listing observations. The
-- dated capture still names its original vehicle. Leave both facts intact.
-- Extend the current source check only for reviewed observation/page pairs.
-- Restore one attempt on the corresponding failed queue keys, never a claim.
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
 before_body text;
 original_acl aclitem[];
 original_path text[];
 marker constant text := $mark$   OR (p.structured_data->>'source_association_basis'='exact_record_url_and_native_labels'$mark$;
 addition constant text := $change$   -- bj_reviewed_merge_v1. Keep the original match on the capture. Only
   -- these re-read pages may follow an existing, reversible merger. An
   -- unmerge, a different observation or a competing assertion fails closed.
   OR CASE WHEN p.source_id='755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid
             AND p.extraction_method='retained_native_fields_v1'
             AND p.merged_from_vehicle_id IS NOT NULL AND p.merged_from_vehicle_id<>p.vehicle_id
             AND p.structured_data->>'source_association_basis' IS NULL
             AND p.structured_data->>'native_field_semantics_version'='publisher_style_label_v2'
             AND p.structured_data->>'publisher_style_source_field'='barrett-jackson.native.style'
             AND p.structured_data->>'factory_configuration_status'='unknown'
             AND p.structured_data->>'current_configuration_status'='unknown'
             AND s.metadata->'vehicle_matched'='true'::jsonb
             AND s.metadata->>'vehicle_id'=p.merged_from_vehicle_id::text
             AND NOT s.metadata ?| ARRAY['withdrawn_at','retired_at','deleted_at','redacted','failed']
             AND s.html_storage_path LIKE 'barrett-jackson/%/'||s.id::text||'.html'
             AND p.source_identifier='retained-native-fields:'||s.id::text||':publisher-style-v2'
      THEN EXISTS (
       SELECT FROM public.vehicle_observations q
       JOIN public.vehicles v ON v.id=q.vehicle_id
       JOIN public.vehicles retired ON retired.id=q.merged_from_vehicle_id
       JOIN public.vehicle_merge_proposals m
         ON m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=retired.id
       JOIN (VALUES
        ('099f687f-1fe2-4208-8d80-1683ab4defa7'::uuid,'b9fe6d12-3f72-4c6b-97b7-764b13e8106d'::uuid,'6e509680-9326-4235-b1e8-cae78da01b33'::uuid,
         '2917194adf759d41a76b0df8a7749fe4dc186cb02df67973c1c6e7c18bcd9c47','d2f4c863a1c831e61230c34f7baf351376678765397823e630caf3c194e61a45'),
        ('41f218c2-2fa7-4037-8860-dd4934e82435'::uuid,'6318c4dc-3964-45ed-9d3c-7fc82fa90d5f'::uuid,'a6728af4-e2a8-441c-9278-35fec1b4e039'::uuid,
         'e8e0053688bd96fda2a0e4e1c09c7768248a05441173e6f69670bf66bd9e039d','1674f7596817fc411121601465b47f42fbf5e4a8932c205d2281ba9a63f327e1'),
        ('568cc23f-ecab-46b4-9fa3-c234db8bb3e8'::uuid,'bdaa21a7-e248-4cb2-9f65-11cbef6b2239'::uuid,'496d1517-971d-45c0-93c0-4244b69cab74'::uuid,
         '58c27bb4530aa7f131118515755710f548582b1d9a2deadceb497a0b700d463c','d06f1f84f27965e50783b51b4a9c0ab1463c25e6d9dcc7b3b713dad8e6ad3254'),
        ('58d2fa67-f572-4efc-941d-5f758246ca48'::uuid,'29fbd5e8-d6db-4824-8d9a-91049e7c2e8e'::uuid,'0237cb4f-ddd0-4593-9198-ebb453bd0943'::uuid,
         'beb5326f1d42a1e8be6623c7e9ea5138a900f5a67c084e41c3d4438f40ce1a26','4174aa6031d8f2c69a0230478bcec786213142c8f0cb6060d1a18925ea4287ad'),
        ('6e3daf75-4323-49a9-bf1c-eff461431ae0'::uuid,'4c20a5e1-8086-44a7-bba4-1ae5e7e3755f'::uuid,'12be57da-7071-465c-ac1b-23f8fbcdaf0e'::uuid,
         '7575307336617675bbec8ae04d35cd85e64c401a099431929ca8d7eb34d7168a','d26e00202cd7f084fede4bab16bbd2adc5ff79efe13aa85d001b9f1ec88aeae7'),
        ('761f32d7-1b63-4740-aa7c-8baaf1d2bdb6'::uuid,'74ff161f-c7eb-49fb-81e1-82a93819cd41'::uuid,'13cccad7-8b81-4aef-a15d-8759834e82ab'::uuid,
         '17ba06ab4b29a0393433326170309101b6e7066ee95ba2b601ee87f158addda2','18e94356bd0dcc34de2bcc0a53732dd13bc664de3c1c88e910150cbeced93764'),
        ('7d8285b9-b84e-463d-920e-841672070301'::uuid,'9e5971f1-976c-49ea-acbc-f01baa5e8fad'::uuid,'67ee3294-936c-47d7-9922-c717f3034fdc'::uuid,
         '07872584064292f1bccd462cb196867b86bef85e4aee85a024623a8bceff288a','772e680f44112868eae1cdaedc66f34992df6a9e29af88f6071d5c5bf9173e35'),
        ('822a572a-4ed4-479d-85fe-7a63197b5b71'::uuid,'8bc12394-e2d0-4493-8e5b-ec3785920d40'::uuid,'065b59a5-12b8-41e4-8101-3e5f73f1d64a'::uuid,
         'c2522aa662c2d93f050e95ed6c57abb6de006613145c35524f165cbdc16339e3','b03c99aaf27d476a4ba902d8a3b0174b3bb98659fa45866f06af3145ba02deb4'),
        ('9b92e89a-49d8-4c6c-b55d-4c84ffdcba35'::uuid,'65ac0068-e3b9-4d57-a7ee-eae5729ce85d'::uuid,'ea1dba62-2571-4cf2-8512-9193a9817808'::uuid,
         'ab6c0a86ba93a53619184728632a166719b52a932d4156dad669ba08318b1ebe','51ff6fb79d0380e5efb75293244509908f6d76d8a47961f85fc5339f54e9f6af'),
        ('ac2337d3-6bf4-4b50-8a82-f433d003ed6c'::uuid,'15a849f5-22d1-40f5-8485-64ad1eaa4013'::uuid,'d50259bb-26d7-4d5d-b85c-f1243ea1ce46'::uuid,
         'd3db81a30106de8daa987b4fe391c918f1dcc61bc813adc01bed4f70070925bd','c6da917a2bb23f7a0bea6b8b36f7ff230e5d668f403391bdc9c41c2d41a26c92'),
        ('af57bcc7-a607-4875-8d80-f238dc59a4e9'::uuid,'9ddc5d14-652e-48bf-b62a-13df0fe25202'::uuid,'ed2517f8-411f-45c2-b87d-748ac04fc050'::uuid,
         '9309f0106bc9bc8fe53d4e68a4b2a81256b3ee4541f9811a7df1a721a26c262f','9e24c710bc6ed920013b98747fbf6e69e311a42313e7534f96a25b98b8ef1dd2'),
        ('c60327c7-6b5a-4dfe-a6a2-cea9060b39dd'::uuid,'21684cea-c0f7-4604-ab49-ffedea5cd16a'::uuid,'f148d615-6c3b-4822-b78c-768c623d8bf8'::uuid,
         '125f941207fd429c4b1691a386b1144c3489626300d4baf4783559e10c6ae4e4','94cbf679f3ee4848c767f9d57e7b0305a2ead6abbdc7cb29f1e7d63d45c45734'),
        ('d1273ad2-b832-4f3e-bb09-9e6040fa8a9f'::uuid,'894805ed-ca5c-4989-89f4-3d42b88b2c3a'::uuid,'57a628ed-6356-4a14-9146-1a36455fbeea'::uuid,
         'c460e6f631a83bc4b28a9be6f5627f33bb5631b0057e810eb498b009ef4de977','66b644d4b4ca598f93554b212009ac573f872df7d37785168529d2671c7eb913'),
        ('e3a0f098-a203-4215-a540-80a50211e967'::uuid,'f4c94f25-12c2-4b1a-bd27-5f60d2888ae1'::uuid,'876c8e41-c8a3-4e3b-88d7-9b09eece1b97'::uuid,
         '1173fbe33fbdbae8ecac61657520f4984e756e22ddabb0524771d71e030982bb','278ac77f79bb7896d1f61c0e0d8535ece1f82729d11b2218750b08057805a57b'),
        ('fad0e104-cf33-457f-8882-c113b84a3410'::uuid,'83007594-6d63-4104-b43b-dc56c37bd35b'::uuid,'92ae09fb-e8fd-4c02-9b45-6dcccd89812c'::uuid,
         '847b67c6554c8ffe06c1c927a226e5666d8bd583e799299e2fb9ce1ee488be85','5a37fdc6ded687fc3b42088122055ed42eb17a13cb4f9c1aba7fb846ada46777'),
        ('fb1f7b18-011a-48ee-9a65-c87b5d35f77c'::uuid,'8d940aff-70df-4e3f-a4af-ce00a83643cb'::uuid,'0f68e83a-cd2e-4b68-b7c1-79a76de75580'::uuid,
         'ccc424b4e7048a71231779c8196e38259c7d1ecdeeda537d30cc31d1d42a2fe8','87588aecd0d174fceef2fd62920273409a260a3616c5ae978a700f24ee37bc4e')
       ) proof(source_id,car,proposal,page_sha,observation_hash)
         ON proof.source_id=q.id AND proof.car=v.id AND proof.proposal=m.id
        AND proof.page_sha=s.html_sha256 AND proof.observation_hash=q.content_hash
       WHERE q.id=p.id AND q.vehicle_id=p.vehicle_id AND q.merged_from_vehicle_id=p.merged_from_vehicle_id
         AND q.source_identifier=p.source_identifier AND q.content_hash=p.content_hash
         AND q.source_observation_id IS NULL AND q.agent_cost_cents=0
         AND NOT EXISTS (SELECT FROM public.vehicle_observation_private_shapes t
                          WHERE t.active AND q.structured_data @> t.structured_match)
         AND m.status='merged' AND m.merged_at BETWEEN q.ingested_at AND statement_timestamp()
         AND m.unmerged_at IS NULL AND NOT (m.merge_journal ? 'unmerge')
         AND m.merge_journal->>'method'='merge_into_primary_batch'
         AND retired.status='merged' AND retired.deleted_at IS NOT NULL AND retired.merged_into_vehicle_id=v.id
         AND retired.is_public AND retired.listing_kind='vehicle'
         AND v.status IN ('active','pending') AND v.listing_kind='vehicle' AND v.merged_into_vehicle_id IS NULL
         AND v.ownership_verified IS NOT TRUE AND retired.ownership_verified IS NOT TRUE
         AND coalesce(v.owner_id,v.user_id,v.uploaded_by,v.created_by_user_id,v.owner_shop_id,
                      retired.owner_id,retired.user_id,retired.uploaded_by,retired.created_by_user_id,retired.owner_shop_id) IS NULL
         AND q.structured_data->>'vin'=v.vin
         AND ((v.year<1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{11,13}$')
           OR (v.year>=1981 AND v.vin ~ '^[A-HJ-NPR-Z0-9]{17}$'))
         AND (nullif(btrim(retired.vin),'') IS NULL OR upper(btrim(retired.vin))=v.vin)
         AND retired.year=v.year AND v.year::text=q.structured_data->>'year'
         AND lower(retired.make)=lower(v.make) AND lower(v.make)=lower(q.structured_data->>'make')
         AND lower(retired.model)=lower(v.model)
         AND regexp_replace(lower(v.model),'[^a-z0-9]','','g')<>''
         AND regexp_replace(lower(v.model),'[^a-z0-9]','','g') IN (
           regexp_replace(lower(q.structured_data->>'model'),'[^a-z0-9]','','g'),
           regexp_replace(lower((q.structured_data->>'model')||' '||(q.structured_data->>'publisher_style_label')),'[^a-z0-9]','','g'))
         -- The two records must independently name the exact native lot.
         AND NOT EXISTS (
           SELECT FROM (VALUES (v.listing_url,v.discovery_url),
                               (retired.listing_url,retired.discovery_url)) links(listing,discovery)
            WHERE NOT EXISTS (SELECT FROM unnest(ARRAY[links.listing,links.discovery]) u(url)
              WHERE regexp_replace(regexp_replace(lower(split_part(split_part(u.url,'?',1),'#',1)),'^https?://(www[.])?',''),'/+$','')
                   =regexp_replace(regexp_replace(lower(q.source_url),'^https?://(www[.])?',''),'/+$','')))
      ) ELSE false END
   -- end_bj_reviewed_merge_v1.
$change$;
BEGIN
 SELECT prosrc,proacl,proconfig INTO STRICT before_body,original_acl,original_path
 FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s' AND prokind='f';
 IF md5(before_body)='a956a63380fc7722e4171005e8243fcf' THEN RETURN; END IF;
 IF md5(before_body)<>'40586ff30a45b0da0d5a0af24ba53639'
    OR length(before_body)-length(replace(before_body,marker,''))<>length(marker)
    OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
   RAISE EXCEPTION 'Native source owner changed, review before applying';
 END IF;
 EXECUTE replace(definition,before_body,replace(before_body,marker,addition||marker));
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM original_acl AND proconfig IS NOT DISTINCT FROM original_path
     AND md5(prosrc)='a956a63380fc7722e4171005e8243fcf') THEN
   RAISE EXCEPTION 'Unexpected native source owner';
 END IF;
END
$patch$;

CREATE TEMP TABLE bj_queue_custody ON COMMIT DROP AS
WITH reviews(parent,reason,fields) AS (VALUES
  ('099f687f-1fe2-4208-8d80-1683ab4defa7'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('41f218c2-2fa7-4037-8860-dd4934e82435'::uuid,'lease_expired',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('568cc23f-ecab-46b4-9fa3-c234db8bb3e8'::uuid,'lease_expired',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('58d2fa67-f572-4efc-941d-5f758246ca48'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','make','model','year']),
  ('58d2fa67-f572-4efc-941d-5f758246ca48'::uuid,'lease_expired',
   ARRAY['engine_displacement_l','interior_color','transmission_type']),
  ('6e3daf75-4323-49a9-bf1c-eff461431ae0'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('761f32d7-1b63-4740-aa7c-8baaf1d2bdb6'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('7d8285b9-b84e-463d-920e-841672070301'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('822a572a-4ed4-479d-85fe-7a63197b5b71'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('9b92e89a-49d8-4c6c-b55d-4c84ffdcba35'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('ac2337d3-6bf4-4b50-8a82-f433d003ed6c'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('af57bcc7-a607-4875-8d80-f238dc59a4e9'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','vin','year']),
  ('c60327c7-6b5a-4dfe-a6a2-cea9060b39dd'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('d1273ad2-b832-4f3e-bb09-9e6040fa8a9f'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','vin','year']),
  ('e3a0f098-a203-4215-a540-80a50211e967'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('fad0e104-cf33-457f-8882-c113b84a3410'::uuid,'canonical_request_failed',
   ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
  ('fb1f7b18-011a-48ee-9a65-c87b5d35f77c'::uuid,'canonical_request_failed',
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year'])
)
SELECT o.id AS s, w.property_id AS p, r.property_key AS field, w.vehicle_id AS old_car,
       v.id AS current_car, w.last_error AS prior_error, w.attempts AS prior_attempts,
       w.next_attempt_at AS due, m.id AS proposal, s.id AS page, s.html_sha256 AS page_sha,
       o.content_hash AS observation_hash
  FROM reviews k
  JOIN public.retained_listing_property_work w ON w.source_observation_id=k.parent AND w.last_error=k.reason
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=ANY(k.fields)
  JOIN public.vehicle_observations o ON o.id=k.parent AND o.merged_from_vehicle_id=w.vehicle_id
  JOIN public.vehicles v ON v.id=o.vehicle_id
  JOIN public.vehicles retired ON retired.id=w.vehicle_id
  JOIN public.vehicle_merge_proposals m ON m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=retired.id
  JOIN public.observation_sources src ON src.id=o.source_id AND src.slug='barrett-jackson'
  JOIN public.listing_page_snapshots s ON s.id=CASE WHEN o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                                    THEN substr(o.raw_source_ref,24)::uuid END
 WHERE w.status='failed' AND w.attempts=3 AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_at IS NULL AND w.locked_by IS NULL
   AND w.next_attempt_at BETWEEN timestamptz '2026-11-13 13:42:08.325372+00' AND timestamptz '2026-11-13 13:52:46.541334+00'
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
     WHEN r.property_key IN ('year','make','model','vin') THEN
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
                  AND NOT previous_scan_receipt ? 'bj_merged_retry_20261223')
 FOR UPDATE OF w FOR SHARE OF o,retired,v,m,r,s,src;

DO $apply$
DECLARE selected int := (SELECT count(*) FROM bj_queue_custody);
        changed int;
BEGIN
 IF selected=0 THEN RETURN; END IF;
 IF selected>102 OR (SELECT count(DISTINCT s) FROM bj_queue_custody)>16 THEN
   RAISE EXCEPTION 'Unexpected Barrett-Jackson cohort';
 END IF;
 -- Keep the original error and due time. Only the scheduled worker may
 -- create a child or report completion after verifying its source.
 UPDATE public.retained_listing_property_work w
    SET status='pending',attempts=2,vehicle_id=c.current_car
   FROM bj_queue_custody c
  WHERE w.source_observation_id=c.s AND w.property_id=c.p AND w.vehicle_id=c.old_car
    AND w.status='failed' AND w.last_error=c.prior_error AND w.attempts=c.prior_attempts
    AND w.next_attempt_at=c.due AND w.locked_at IS NULL AND w.locked_by IS NULL
    AND w.observation_id IS NULL AND w.completed_at IS NULL;
 GET DIAGNOSTICS changed = ROW_COUNT;
 IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during handoff'; END IF;
 UPDATE public.retained_listing_property_replay
    SET previous_scan_receipt=previous_scan_receipt||
      jsonb_build_object('bj_merged_retry_20261223',jsonb_build_object(
        'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
        'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM bj_queue_custody k)))
  WHERE id AND projection_version='retained_description_year_v1'
    AND previous_scan_receipt ? 'listing_custody_retry_20261221'
    AND NOT previous_scan_receipt ? 'bj_merged_retry_20261223';
 IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
 RAISE NOTICE 'Reviewed Barrett-Jackson work, % handed back to intake',changed;
END
$apply$;
COMMIT;
