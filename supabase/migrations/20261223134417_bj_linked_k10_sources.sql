-- Two Barrett-Jackson lots share the same printed serial as their trucks'
-- other retained appearances. The surviving profiles now link to those
-- other auctions. Require the exact kept event and its merged duplicate,
-- both archived pages, the reviewed proposal and the full source document.
-- No VIN, vehicle, event, price or date is changed.
-- Rollback: supabase/rollbacks/20261223134417_bj_linked_k10_sources_down.sql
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
 -- Accept only the reviewed version, with or without the earlier fast path.
 IF md5(current_body) IN ('ab2cdc099ebb2152bed5ab27f938da47','37a3361bcbe4bde04fe93f03f894873d') THEN RETURN; END IF;
 expected := CASE md5(current_body)
    WHEN '90faa9c87dc23c7f02d0ed9abc776582' THEN 'ab2cdc099ebb2152bed5ab27f938da47'
    WHEN 'f39c77a61c29c6d502ce96a847c3dcf5' THEN '37a3361bcbe4bde04fe93f03f894873d' END;
 IF expected IS NULL OR length(definition)-length(replace(definition,current_body,''))<>length(current_body) THEN
   RAISE EXCEPTION 'Native source owner changed, review before proceeding';
 END IF;
 next_body := current_body;
 next_body := replace(next_body,$old$       ) proof(source_id,car,proposal,page_sha,observation_hash,serial_sha,data_sha)$old$,$new$         -- bj_k10_documents_v1. Bind both full documents without adding
         -- short serials. The retained VIN still has to match the car.
         UNION ALL VALUES
        ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'48afc59a-9db7-4003-b824-7aa4f2ec4013'::uuid,'85731e04-d675-48f0-bb60-cfc756cfac44'::uuid,
         '0a3cf17199a2d5c6f2731b1242f36a8f7408f0b73c3c8fd59ffb6eef5d0500f8','e9e87a64862fbe968dad1fa45befb126eb2cb8ebf451406483e26ea35717fb53',
         NULL::text,'64f544f1c71cda0cc6d147cf74e624f17a40a18827300ffcdf3a1f56f6a96be7'),
        ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'d0b1f4f7-e453-49c1-a562-77388601145b'::uuid,'04b22fa5-d4ba-4342-b69e-efd6cc696ac6'::uuid,
         '94db431df2a6762a6094a3ef2ef5ce93e9813cc7203f66621426bd2c641d4387','ab70575f2a392444b064a1eb9959505c4679cd18be28aac4834131c7d7ee499c',
         NULL::text,'765163012e9a4fc8dbcfb77a5f0877ae0aac943654cff9d883ef00b6a63e0a6c')
       ) proof(source_id,car,proposal,page_sha,observation_hash,serial_sha,data_sha)$new$);
 next_body := replace(next_body,$old$         -- The two records must independently name the exact native lot.
         AND NOT EXISTS ($old$,$new$         -- bj_k10_appearances_v1. Only the two additional reviewed keys
         -- can use the survivor's exact event in place of its current URL.
         -- That URL must still name the separately archived matching truck.
         AND CASE WHEN proof.serial_sha IS NULL AND proof.data_sha IS NOT NULL THEN
          q.structured_data=p.structured_data AND q.source_url=p.source_url
          AND encode(sha256(convert_to(q.structured_data::text,'UTF8')),'hex')=proof.data_sha
          AND retired.vin IS NULL AND v.is_public AND v.deleted_at IS NULL
          AND retired.discovery_url=replace(q.source_url,'https://','https://www.')
          AND (retired.listing_url IS NULL OR retired.listing_url=retired.discovery_url)
          AND EXISTS (
           SELECT FROM (VALUES
             ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'51a16113-5945-4cb4-b1a6-7f636850191b'::uuid,'4f8a60fd-ac82-4177-91fb-966af70b2289'::uuid,
              '1134',106700,'9df606ba-bf54-4be7-a949-8ae871b05142'::uuid,'mecum',
              '7dee42266f17ba68ccc930b36743430c53e238110c03492a25072008233f5a23',timestamptz '2026-02-18 09:36:11.87+00',
              'https://mecum.com/lots/1158153/1967-chevrolet-k10-pickup'),
             ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'a271d71f-f59b-4337-9927-13f04a226b41'::uuid,'34c18581-ed25-47e3-8f9f-d590eca66159'::uuid,
              '1681',33000,'78672ba8-4c6b-4c52-80b7-94d2fb4d06a9'::uuid,'bat',
              '6673d16cba569d4cc1bdb661b734775cf0e4a9809dd57721343566ecfe106404',timestamptz '2026-02-06 05:12:10.62517+00',
              'https://bringatrailer.com/listing/1980-chevrolet-k10-pickup/')
           ) pinned(src,kept,moved,lot,amount,page,venue,page_sha,captured_at,page_url)
           JOIN public.vehicle_events e ON e.id=pinned.kept
           JOIN public.vehicle_events d ON d.id=pinned.moved
           JOIN public.listing_page_snapshots other_page ON other_page.id=pinned.page
           WHERE pinned.src=q.id
             AND e.vehicle_id=v.id AND d.vehicle_id=v.id
             AND e.merged_from_vehicle_id IS NULL AND d.merged_from_vehicle_id=retired.id
             AND e.duplicate_of_event_id IS NULL AND d.duplicate_of_event_id=e.id
             AND e.sale_truth_role IS NULL AND d.sale_truth_role='duplicate'
             AND e.source_url=q.source_url AND d.source_url=retired.discovery_url
             AND e.source_platform='barrettjackson' AND d.source_platform=e.source_platform
             AND e.lot_number=pinned.lot AND d.lot_number=pinned.lot
             AND e.final_price=pinned.amount AND d.final_price=pinned.amount
             AND e.currency_code='USD' AND d.currency_code='USD'
             AND e.event_status='sold' AND d.event_status='sold'
             AND e.sale_outcome='sold' AND d.sale_outcome='sold'
             AND e.source_suspect IS NULL AND d.source_suspect IS NULL
             AND e.identity_check IS NULL AND d.identity_check IS NULL
             AND other_page.success IS TRUE AND other_page.http_status=200
             AND other_page.html_sha256=pinned.page_sha AND other_page.fetched_at=pinned.captured_at
             AND other_page.platform=pinned.venue AND other_page.listing_url=pinned.page_url
             AND other_page.html_storage_path LIKE pinned.venue||'/%/'||other_page.id::text||'.html'
             AND NOT other_page.metadata ?| ARRAY['withdrawn_at','retired_at','deleted_at','redacted','failed']
             AND CASE WHEN pinned.venue='bat' THEN
               other_page.metadata->'vehicle_matched'='true'::jsonb AND other_page.metadata->>'vehicle_id'=v.id::text
             ELSE pinned.venue='mecum' AND NOT other_page.metadata ?| ARRAY['vehicle_matched','vehicle_id'] END
             AND rtrim(pinned.page_url,'/')=v.discovery_url
             AND rtrim(replace(v.listing_url,'https://www.','https://'),'/')=v.discovery_url
          )
         ELSE
          -- The original 21 reviews still require both vehicle URLs.
          NOT EXISTS ($new$);
 next_body := replace(next_body,$old$      ) ELSE false END
   -- end_bj_reviewed_merge_v1.$old$,$new$         END -- bj_k10_end.
      ) ELSE false END
   -- end_bj_reviewed_merge_v1.$new$);
 IF md5(next_body)<>expected THEN RAISE EXCEPTION 'Unexpected K10 qualification'; END IF;
 EXECUTE replace(definition,current_body,next_body);
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM original_acl AND proconfig IS NOT DISTINCT FROM original_path
     AND proowner=original_owner AND prosrc=next_body AND md5(prosrc)=expected) THEN
   RAISE EXCEPTION 'Unexpected native source owner';
 END IF;
END
$patch$;

-- Only the original claims with these failed keys may run once more.
CREATE TEMP TABLE bj_k10_custody ON COMMIT DROP AS
WITH reviews(parent,reviewed_car,kept,moved,other_page) AS (VALUES
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'48afc59a-9db7-4003-b824-7aa4f2ec4013'::uuid,
   '51a16113-5945-4cb4-b1a6-7f636850191b'::uuid,'4f8a60fd-ac82-4177-91fb-966af70b2289'::uuid,'9df606ba-bf54-4be7-a949-8ae871b05142'::uuid),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'d0b1f4f7-e453-49c1-a562-77388601145b'::uuid,
   'a271d71f-f59b-4337-9927-13f04a226b41'::uuid,'34c18581-ed25-47e3-8f9f-d590eca66159'::uuid,'78672ba8-4c6b-4c52-80b7-94d2fb4d06a9'::uuid)
), failed(parent,field,due) AS (VALUES
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'exterior_color',timestamptz '2026-11-13 13:46:59.091782+00'),
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'interior_color',timestamptz '2026-11-13 13:46:58.985303+00'),
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'make',timestamptz '2026-11-13 13:52:46.789481+00'),
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'model',timestamptz '2026-11-13 13:46:59.0564+00'),
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'transmission_type',timestamptz '2026-11-13 13:46:59.007263+00'),
  ('b31f560c-4dae-4120-88f6-5712c7c5826e'::uuid,'year',timestamptz '2026-11-13 13:52:46.781061+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'exterior_color',timestamptz '2026-11-13 13:42:18.137074+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'interior_color',timestamptz '2026-11-13 13:42:17.90584+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'make',timestamptz '2026-11-13 13:42:17.99848+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'model',timestamptz '2026-11-13 13:42:18.008657+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'transmission_type',timestamptz '2026-11-13 13:42:17.903288+00'),
  ('da169a2e-b169-47c0-bf71-97e5cda15838'::uuid,'year',timestamptz '2026-11-13 13:42:18.10992+00')
)
SELECT o.id AS s, w.property_id AS p, r.property_key AS field, w.vehicle_id AS old_car,
       v.id AS current_car, w.last_error AS prior_error, w.attempts AS prior_attempts,
       w.next_attempt_at AS due, m.id AS proposal, s.id AS page, s.html_sha256 AS page_sha,
       o.content_hash AS observation_hash, k.kept, k.moved, k.other_page
  FROM reviews k
  JOIN failed under_review ON under_review.parent=k.parent
  JOIN public.vehicle_events e ON e.id=k.kept AND e.vehicle_id=k.reviewed_car
  JOIN public.vehicle_events d ON d.id=k.moved AND d.duplicate_of_event_id=e.id
  JOIN public.listing_page_snapshots x ON x.id=k.other_page
  JOIN public.retained_listing_property_work w ON w.source_observation_id=k.parent
    AND w.vehicle_id=k.reviewed_car AND w.last_error='canonical_request_failed'
  JOIN public.observation_properties r ON r.id=w.property_id AND r.property_key=under_review.field
  JOIN public.vehicle_observations o ON o.id=k.parent AND w.vehicle_id=o.vehicle_id
  JOIN public.vehicles v ON v.id=o.vehicle_id
  JOIN public.vehicles retired ON retired.id=o.merged_from_vehicle_id
  JOIN public.vehicle_merge_proposals m ON m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=retired.id
  JOIN public.observation_sources src ON src.id=o.source_id AND src.slug='barrett-jackson'
  JOIN public.listing_page_snapshots s ON s.id=CASE WHEN o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                                    THEN substr(o.raw_source_ref,24)::uuid END
 WHERE w.status='failed' AND w.attempts=3 AND w.observation_id IS NULL AND w.completed_at IS NULL
   AND w.locked_at IS NULL AND w.locked_by IS NULL
   AND w.next_attempt_at=under_review.due
   AND r.property_key IN ('year','make','model','interior_color','exterior_color','transmission_type')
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
     WHEN r.property_key='transmission_type' THEN
       public.retained_powertrain_value(r.property_key,o.structured_data->'transmission') IS NOT NULL
     ELSE false
   END
   AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                    WHERE child.source_identifier='retained_listing_'||r.property_key||'_v1:'||o.id::text)
   AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                    WHERE child.vehicle_id=v.id AND child.property_id=r.id AND child.source_id=o.source_id
                      AND child.is_superseded IS FALSE
                      AND (child.source_url=o.source_url OR child.source_observation_id=o.id))
   AND EXISTS (SELECT FROM public.retained_listing_property_replay
                WHERE id AND projection_version='retained_description_year_v1'
                  AND previous_scan_receipt ? 'listing_custody_retry_20261221'
                  AND previous_scan_receipt ? 'bj_merged_retry_20261223'
                  AND NOT previous_scan_receipt ? 'bj_k10_retry_20261223')
 FOR UPDATE OF w FOR SHARE OF o,retired,v,m,r,s,src,e,d,x;

DO $apply$
DECLARE selected int := (SELECT count(*) FROM bj_k10_custody);
        changed int;
BEGIN
 IF selected=0 THEN RETURN; END IF;
 IF selected>12 OR (SELECT count(DISTINCT s) FROM bj_k10_custody)>2 THEN
   RAISE EXCEPTION 'Unexpected Barrett-Jackson cohort';
 END IF;
 -- Keep the original error and due time. Only the scheduled worker may
 -- create a child or report completion after verifying its source.
 UPDATE public.retained_listing_property_work w
    SET status='pending',attempts=2
   FROM bj_k10_custody c
  WHERE w.source_observation_id=c.s AND w.property_id=c.p AND w.vehicle_id=c.old_car
    AND w.status='failed' AND w.last_error=c.prior_error AND w.attempts=c.prior_attempts
    AND w.next_attempt_at=c.due AND w.locked_at IS NULL AND w.locked_by IS NULL
    AND w.observation_id IS NULL AND w.completed_at IS NULL;
 GET DIAGNOSTICS changed = ROW_COUNT;
 IF changed<>selected THEN RAISE EXCEPTION 'Listing work changed during handoff'; END IF;
 UPDATE public.retained_listing_property_replay
    SET previous_scan_receipt=previous_scan_receipt||
      jsonb_build_object('bj_k10_retry_20261223',jsonb_build_object(
        'at',clock_timestamp(),'requeued',changed,'retry_attempts',1,
        'work',(SELECT jsonb_agg(to_jsonb(k) ORDER BY s,p) FROM bj_k10_custody k)))
  WHERE id AND projection_version='retained_description_year_v1'
    AND previous_scan_receipt ? 'listing_custody_retry_20261221'
    AND previous_scan_receipt ? 'bj_merged_retry_20261223'
    AND NOT previous_scan_receipt ? 'bj_k10_retry_20261223';
 IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
 RAISE NOTICE 'Reviewed K10 work, % handed back to intake',changed;
END
$apply$;
COMMIT;
