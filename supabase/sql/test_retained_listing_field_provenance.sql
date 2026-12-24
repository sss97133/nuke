-- PG17, empty disposable dm_refinement_* only. Reuse the production profile
-- reader and its caller/privacy harness. No real listing or ingestion writes.
\set ON_ERROR_STOP on
\ir test_field_provenance_private_shapes.sql

-- Match the live query plan change to the Nov 26 fixture. Keep the guard
-- on the exact deployed function body in the migration.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure),
    'visible_images as materialized (','visible_images as not materialized (');
END $$;

-- Expose a synthetic parent and child through a read-only fixture view.
-- Swap the source or its disposition between calls, without writing evidence.
ALTER TABLE public.vehicle_observations RENAME TO fp_base_rows;
CREATE VIEW public.vehicle_observations AS
  SELECT * FROM public.fp_base_rows
  UNION ALL
  SELECT (jsonb_populate_record(NULL::public.fp_base_rows, jsonb_build_object(
    'id',case when src then parent else child end,
    'source_observation_id',case when not src then parent end,
    'vehicle_id',case when src and scenario='moved' then '22222222-2222-2222-2222-222222222222'
                      else '11111111-1111-1111-1111-111111111111' end,
    'kind',case when not src then 'specification' when bat and scenario<>'other_kind' then 'sale_result'
                when bat then 'bid' else 'listing' end,
    'is_superseded',case when src then scenario='withdrawn' else scenario='retired' end,
    'observed_at','2026-12-01T04:05:06Z',
    'ingested_at','2026-12-01T04:05:06Z',
    'confidence_score',case when src then 0.9 else 0.6 end,
    'source_id',case when bat and scenario<>'other_site' then '4cdc735c-f117-42f2-889f-ba33805639a5'
                     else '11111111-2222-4333-8444-555555555555' end,
    'source_url',case when bat and scenario<>'other_url' then 'https://bringatrailer.com/listing/fixture/'
                      else 'https://fixture.test/lot/example' end,
    'property_id',case when not src then '77777777-7777-7777-7777-000000000022' end,
    'extraction_method',case when not src then 'retained_listing_property_projection_v1'
                          when bat and scenario='other_method' then 'bat_public_live_v1'
                          when bat then 'html_match' else 'next_data_json_parse' end,
    'structured_data',case when src then
        case scenario when 'shape' then '{"analysis_kind":"image_deep_byok"}'::jsonb
                      when 'private' then '{"invoice_number":"withheld"}'::jsonb
                      else '{"engine_size":"V8"}'::jsonb end
      else jsonb_build_object(asked,'fixture label','property_key',asked,
        'source_observation_id',case when scenario='wrong_edge' then child else parent end,
        'source_recorded_at',case when scenario='bad_clock' then 'broken' else '2026-12-01T04:05:06Z' end,
        'claim_role','listing_claim',
        'analysis_kind',case when scenario='private_child' then 'image_deep_byok'
                             else 'retained_listing_property_projection' end) end))).*
  FROM (VALUES (true),(false)) x(src)
  CROSS JOIN (SELECT current_setting('test.listing',true) scenario,
      current_setting('test.route',true)='bat' bat,
      coalesce(nullif(current_setting('test.field',true),''),'engine_configuration') asked,
      'aaaa0000-0000-4000-8000-000000000011'::uuid parent,
      'aaaa0000-0000-4000-8000-000000000022'::uuid child) f;

-- The existing fixture stubs unrelated source classes with SELECT false.
-- Restore those exact stubs for the view's row type.
DO $$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT oid::regprocedure FROM pg_proc WHERE pronamespace='public'::regnamespace
      AND proname LIKE 'retained_%matches' AND proargtypes[0]='public.fp_base_rows'::regtype
  LOOP
    EXECUTE replace(pg_get_functiondef(f),'fp_base_rows','vehicle_observations');
  END LOOP;
END $$;
CREATE FUNCTION public.retained_native_listing_source(p public.vehicle_observations)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT p.kind='listing' AND p.extraction_method='next_data_json_parse'
     AND current_setting('test.listing')<>'disabled' $$;
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT $1='aaaa0000-0000-4000-8000-000000000011' AND $2='77777777-7777-7777-7777-000000000022'
     AND $3='aaaa0000-0000-4000-8000-000000000022' AND current_setting('test.listing')<>'refused' $$;

CREATE FUNCTION pg_temp.has_claim() RETURNS boolean LANGUAGE sql AS $$
  SELECT public.get_field_provenance('11111111-1111-1111-1111-111111111111',
    coalesce(nullif(current_setting('test.field',true),''),'engine_configuration'))
    ->'observations' @> '[{"id":"aaaa0000-0000-4000-8000-000000000022","value":"fixture label",
        "source_observation_id":"aaaa0000-0000-4000-8000-000000000011"}]'::jsonb $$;
SET test.auth_role='anon';
SET test.auth_uid='';
SET test.listing='current';
SET ROLE anon;
DO $$ BEGIN ASSERT pg_temp.has_claim() IS FALSE, 'expected old gap'; END $$;
RESET ROLE;

\ir ../migrations/20261221191900_retained_listing_field_provenance.sql
\ir ../migrations/20261221191900_retained_listing_field_provenance.sql

SET ROLE anon;
DO $$ DECLARE scenario text; BEGIN
  FOREACH scenario IN ARRAY ARRAY['exterior_color','interior_color','engine_displacement_l',
                                  'transmission_type','drivetrain_layout','engine_configuration']
  LOOP
    PERFORM set_config('test.field',scenario,true);
    ASSERT pg_temp.has_claim(), 'current native listing source missing for '||scenario;
  END LOOP;
  FOREACH scenario IN ARRAY ARRAY['withdrawn','retired','moved','disabled','refused','shape',
                                  'private','private_child','wrong_edge','bad_clock']
  LOOP
    PERFORM set_config('test.listing',scenario,true);
    ASSERT pg_temp.has_claim() IS FALSE,'ineligible source leaked: '||scenario;
  END LOOP;
  PERFORM set_config('test.listing','current',true);
  PERFORM set_config('test.field','unrelated_field',true);
  ASSERT pg_temp.has_claim() IS FALSE,'admitted an out-of-scope field';
END $$;
RESET ROLE;
SET test.auth_role='authenticated';
SET test.auth_uid='cccccccc-cccc-cccc-cccc-cccccccccccc';
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT pg_temp.has_claim(), 'missing public listing for signed-in viewer';
  PERFORM set_config('test.listing','shape',true);
  ASSERT pg_temp.has_claim() IS FALSE,'private source visible to unrelated signed-in viewer';
END $$;
RESET ROLE;
SELECT 'PASS: native listing field provenance follows the source and current admission' AS result;

-- Before this change the native and original BaT listing branches both
-- omitted an otherwise accepted html_match sale result from the profile.
SET test.auth_role='anon';
SET test.auth_uid='';
SET test.route='bat';
SET test.listing='current';
SET ROLE anon;
DO $$ BEGIN ASSERT pg_temp.has_claim() IS FALSE, 'expected old BaT sale-result gap'; END $$;
RESET ROLE;

\ir ../migrations/20261221210400_retained_bat_result_field_provenance.sql
\ir ../migrations/20261221210400_retained_bat_result_field_provenance.sql

SET ROLE anon;
DO $$ DECLARE scenario text; BEGIN
  FOREACH scenario IN ARRAY ARRAY['exterior_color','interior_color','engine_displacement_l',
                                  'transmission_type','drivetrain_layout','engine_configuration']
  LOOP
    PERFORM set_config('test.field',scenario,true);
    ASSERT pg_temp.has_claim(), 'missing admitted BaT sale result for '||scenario;
  END LOOP;
  FOREACH scenario IN ARRAY ARRAY['other_site','other_method','other_url','other_kind','withdrawn',
                                'retired','moved','refused','shape','private','private_child','wrong_edge','bad_clock']
  LOOP
    PERFORM set_config('test.listing',scenario,true);
    ASSERT pg_temp.has_claim() IS FALSE, 'ineligible BaT source leaked: '||scenario;
  END LOOP;
  PERFORM set_config('test.listing','current',true);
  PERFORM set_config('test.field','unrelated_field',true);
  ASSERT pg_temp.has_claim() IS FALSE, 'admitted an out-of-scope sale field';
END $$;
RESET ROLE;
SET test.auth_role='authenticated';
SET test.auth_uid='cccccccc-cccc-cccc-cccc-cccccccccccc';
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT pg_temp.has_claim(), 'missing public BaT source for signed-in viewer';
  PERFORM set_config('test.listing','shape',true);
  ASSERT pg_temp.has_claim() IS FALSE, 'private BaT source visible to unrelated signed-in viewer';
  PERFORM set_config('test.route','native',true);
  PERFORM set_config('test.listing','current',true);
  ASSERT pg_temp.has_claim(), 'existing native route regressed';
END $$;
RESET ROLE;
SELECT 'PASS: BaT specification citations survive a public sale result with the same evidence gates' AS result;

\ir fixtures/cab_reviewed_field_readings.sql
