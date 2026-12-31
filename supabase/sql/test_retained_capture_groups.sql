-- PG17, empty disposable dm_refinement_* only. Reuse the public caller and
-- privacy harness and all the field gates through the reviewed C&B readings.
\set ON_ERROR_STOP on
\ir test_retained_listing_field_provenance.sql

-- Replace only synthetic inputs in this disposable database. Put both
-- extractor revisions and a dependent property on one public vehicle.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.fp_base_rows') IS NULL
    THEN RAISE EXCEPTION 'Requires the isolated reader fixture'; END IF;
END $$;
ALTER TABLE public.observation_sources RENAME TO capture_sources;
CREATE VIEW public.observation_sources AS
  SELECT * FROM public.capture_sources
  UNION ALL SELECT (jsonb_populate_record(NULL::public.capture_sources,
    '{"id":"755185e3-3d21-4373-b806-ddcbf0d5e39c","slug":"barrett-jackson","base_trust_score":0.8}')).*;

ALTER TABLE public.listing_page_snapshots RENAME TO capture_pages;
CREATE VIEW public.listing_page_snapshots AS
  SELECT *,NULL::jsonb AS metadata,NULL::timestamptz AS created_at FROM public.capture_pages
  UNION ALL
  SELECT snap,'barrett-jackson','https://fixture.test/page','2026-03-30 13:20Z'::timestamptz,
    scenario<>'failed',200,'direct','fixture',repeat('a',64),
    jsonb_build_object('vehicle_matched',scenario<>'unmatched'),'2026-03-30 13:21Z'::timestamptz
  FROM (VALUES ('aaaa0000-0000-4000-8000-000000000033'::uuid),
               ('aaaa0000-0000-4000-8000-000000000044'::uuid)) t(snap)
  CROSS JOIN (SELECT current_setting('test.capture') AS scenario) s;

CREATE OR REPLACE VIEW public.vehicle_observations AS
  SELECT * FROM public.fp_base_rows
  UNION ALL
  SELECT (jsonb_populate_record(NULL::public.fp_base_rows,jsonb_build_object(
    'id',case n when 1 then parent when 2 then 'aaaa0000-0000-4000-8000-000000000055'::uuid
         else 'aaaa0000-0000-4000-8000-000000000022'::uuid end,
    'vehicle_id','11111111-1111-1111-1111-111111111111',
    'source_id','755185e3-3d21-4373-b806-ddcbf0d5e39c',
    'source_identifier','retained-native-fields:'||snap||case n when 2 then ':v1' else ':publisher-style-v2' end,
    'source_url',case when scenario='url' and n=2 then 'https://fixture.test/other' else 'https://fixture.test/page' end,
    'raw_source_ref',case when n=3 then 'vehicle_observations:'||parent else 'listing_page_snapshots:'||snap end,
    'kind',case when n=3 then 'specification' else 'listing' end,
    'is_superseded',n=1 and scenario='withdrawn',
    'confidence_score',case n when 3 then 0.6 when 2 then 0.8 else 0.9 end,
    'content_text',case when n=2 and scenario='quote' then 'Different quotation' else 'Stored listing' end,
    'ingested_at',case n when 1 then recorded when 2 then '2026-10-29T04:05:06Z' else '2026-12-01T04:05:06Z' end,
    'observed_at',case when n=3 then recorded when n=2 and scenario='clock' then '2026-04-02T13:20:00Z' else captured end,
    'source_observation_id',case when n=3 then parent end,
    'property_id',case when n=3 then '77777777-7777-7777-7777-000000000022' end,
    'extraction_method',case when n=3 then 'retained_listing_property_projection_v1' else 'retained_native_fields_v1' end,
    'structured_data',jsonb_build_object('interior_color',case when n=2 and scenario='value' then 'Black' else 'White' end)
       || case when n=3 then jsonb_build_object(
         'source_observation_id',parent,'claim_role','listing_claim','independent_source',scenario='independent',
         'source_extraction_method','retained_native_fields_v1','analysis_kind','retained_listing_property_projection',
         'source_observed_at',case when scenario='later' then recorded else captured end,
         'source_recorded_at',case when scenario='bad_parent' then captured else recorded end,'property_key','interior_color')
       else jsonb_build_object('source_profile','retained_native_fields_v1','extractor','batch-extract-snapshots',
         'claim_role','extractor_claim','source_captured_at',case when scenario='invalid' and n=2 then 'bad' else captured end,
         'source_archive_ingested_at','2026-03-30T13:21:00Z','source_capture_sha256',repeat(case when scenario='digest'
           and n=2 then 'b' else 'a' end,64)) end
       || case when n=1 and scenario='private' then '{"invoice_number":"withheld"}'::jsonb
               when n=3 and scenario='source_value' then '{"source_value":"Black"}'::jsonb else '{}'::jsonb end
  ))).*
  FROM (VALUES (1),(2),(3)) t(n)
  CROSS JOIN (SELECT current_setting('test.capture') AS scenario,
     'aaaa0000-0000-4000-8000-000000000011'::uuid AS parent,
     '2026-03-30T13:20:00Z' AS captured,'2026-10-30T04:05:06Z' AS recorded) f
  CROSS JOIN LATERAL (SELECT case when n=2 and scenario='recapture'
      then 'aaaa0000-0000-4000-8000-000000000044' else 'aaaa0000-0000-4000-8000-000000000033' end AS snap) s
  WHERE NOT (n=2 AND scenario='single');
-- Keep the parent's eligibility and result stubs confined to this fixture.
CREATE OR REPLACE FUNCTION public.retained_native_listing_source(p public.vehicle_observations)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT p.kind='listing' AND p.extraction_method='retained_native_fields_v1' AND p.is_superseded IS FALSE
$$;
SET test.listing='enabled';
SET test.capture='same';
SET test.auth_uid='';
SET test.auth_role='anon';
CREATE FUNCTION pg_temp.capture_read() RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.get_field_provenance('11111111-1111-1111-1111-111111111111','interior_color')
$$;
CREATE TEMP TABLE reader_before AS SELECT oid,proacl,prosecdef,proowner,provolatile,proconfig,md5(prosrc) AS sig
  FROM pg_proc WHERE oid='public.get_field_provenance(uuid,text)'::regprocedure;
SET ROLE anon;
CREATE TEMP TABLE answer_before AS SELECT pg_temp.capture_read() AS obj;
RESET ROLE;

\ir ../migrations/20261223142310_retained_capture_groups.sql
\ir ../migrations/20261223142310_retained_capture_groups.sql
DO $$ BEGIN
  ASSERT (SELECT (p.oid,p.proacl,p.prosecdef,p.proowner,p.provolatile,p.proconfig)
          IS NOT DISTINCT FROM (b.oid,b.proacl,b.prosecdef,b.proowner,b.provolatile,b.proconfig)
          FROM reader_before b JOIN pg_proc p ON p.oid=b.oid), 'caller contract changed';
END $$;
SET ROLE anon;
DO $$
DECLARE
  baseline jsonb := (SELECT obj FROM answer_before);
  answer jsonb := pg_temp.capture_read();
  reports jsonb := answer->'observations';
  n int;
  t text;
BEGIN
  ASSERT jsonb_array_length(reports)=3 AND reports->0->'capture_group' @>
    '{"id":"aaaa0000-0000-4000-8000-000000000011","record_count":3}'::jsonb;
  ASSERT (reports->0->'capture_group'->>'captured_at')::timestamptz='2026-03-30 13:20Z';
  ASSERT reports->2->'capture_group'=reports->0->'capture_group'
     AND reports->1->'capture_group'=reports->0->'capture_group';
  ASSERT jsonb_set(answer,'{observations}',(SELECT jsonb_agg(r-'capture_group' ORDER BY i)
      FROM jsonb_array_elements(reports) WITH ORDINALITY a(r,i)))=baseline,
      'order, saved clocks, values, evidence and all other keys must survive unchanged';
  FOREACH t IN ARRAY ARRAY['url','value','quote','invalid','digest','clock','recapture',
                         'source_value','later','bad_parent','independent','single'] LOOP
    PERFORM set_config('test.capture',t,false);
    reports := pg_temp.capture_read()->'observations';
    SELECT count(*) INTO n FROM jsonb_array_elements(reports) a
      WHERE a->'capture_group'->>'record_count'='2';
    ASSERT n=2 AND jsonb_array_length(reports)=case when t='single' then 2 else 3 end, 'wrong group for '||t;
    IF t<>'single' THEN
      ASSERT (SELECT a->>'id' FROM jsonb_array_elements(reports) a WHERE NOT a?'capture_group')
             =case when t IN ('source_value','later','bad_parent','independent')
                   then 'aaaa0000-0000-4000-8000-000000000022' else 'aaaa0000-0000-4000-8000-000000000055' end,
             'wrong ungrouped row for '||t;
    END IF;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['private','withdrawn','failed','unmatched'] LOOP
    PERFORM set_config('test.capture',t,false);
    reports := pg_temp.capture_read()->'observations';
    ASSERT NOT EXISTS (SELECT FROM jsonb_array_elements(reports) a WHERE a?'capture_group'),t;
    ASSERT jsonb_array_length(reports)=case when t IN ('private','withdrawn') then 1 else 3 end,t;
  END LOOP;
END $$;
RESET ROLE;
SET test.capture='same';
SET test.auth_role='authenticated';
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT pg_temp.capture_read()->'observations'->2->'capture_group'->>'record_count'='3';
END $$;
RESET ROLE;
SET test.auth_role='anon';

\ir ../rollbacks/20261223142310_retained_capture_groups_down.sql
\ir ../rollbacks/20261223142310_retained_capture_groups_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(p.prosrc)=b.sig FROM reader_before b JOIN pg_proc p ON p.oid=b.oid);
END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT (SELECT obj=pg_temp.capture_read() FROM answer_before); END $$;
RESET ROLE;
SELECT 'PASS: one retained capture keeps all readable listing and property records, clocks and links' AS result;
