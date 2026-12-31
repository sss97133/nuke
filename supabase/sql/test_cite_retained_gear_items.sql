-- Fresh disposable PG17 only. Exercise the complete item fold, including
-- the anonymous viewer, conflicts and omission of a refused observation.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
\ir test_vehicle_facet_items.sql
-- Adapt the fixture's public auction row via a caller-scoped view. The
-- underlying evidence and its original access policies remain untouched.
UPDATE public.observation_sources SET slug='bat', display_name='Bring a Trailer' WHERE slug='fixture_auction';
UPDATE public.vehicles SET transmission='6-Speed Automatic' WHERE id='10000000-0000-0000-0000-000000000002';
CREATE VIEW public.fixture_gear_rows WITH (security_invoker=true) AS
SELECT o.id, o.vehicle_id, o.kind, o.content_text, 'https://bringatrailer.com/listing/fixture-1/'::text AS source_url,
       'retained_listing_property_projection_v1'::text AS extraction_method, o.observed_at, o.is_superseded,
       jsonb_build_object('property_key',prop,'claim_role','listing_claim',prop,
         CASE WHEN prop='transmission_type' THEN 'automatic' ELSE 'RWD' END,
         'independent_source',false,'source_extraction_method','html_description_capture',
         'factory_configuration_status','unknown','current_configuration_status','unknown',
         'source_capture_sha256',repeat('a',64),'source_observed_at','2026-01-21T12:01:00Z',
         'source_value', CASE current_setting('fixture.scenario',true)
           WHEN 'other' THEN 'Power is sent to the rear wheels via a five-speed automatic transmission.'
           WHEN 'missing' THEN NULL
           ELSE 'Power is sent to the rear wheels via a six-speed automatic transmission.' END) AS structured_data,
       o.confidence_score, o.ingested_at, o.source_id, NULL::uuid AS property_id,
       'f0000000-0000-0000-0000-000000000008'::uuid AS source_observation_id, o.submitted_by_user_id
FROM public.vehicle_observations o CROSS JOIN LATERAL (
  SELECT CASE WHEN current_setting('fixture.scenario',true)='direct' THEN 'transmission_type'
              ELSE 'drivetrain_layout' END AS prop) p
WHERE o.id='60000000-0000-0000-0000-000000000005'
UNION ALL SELECT * FROM public.vehicle_observations WHERE id<>'60000000-0000-0000-0000-000000000005';
GRANT SELECT ON public.fixture_gear_rows TO anon;
CREATE OR REPLACE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT current_setting('fixture.scenario',true) IS DISTINCT FROM 'denied' $$;
DO $$ DECLARE
  d text := pg_get_functiondef('public.vehicle_facet_items(uuid,text)'::regprocedure);
BEGIN
  EXECUTE replace(d,'JOIN public.vehicle_observations o ON o.id = ANY','JOIN public.fixture_gear_rows o ON o.id = ANY');
END $$;

SET ROLE anon;
SET fixture.scenario = 'drive';
CREATE TEMP TABLE pre AS SELECT public.t_item('10000000-0000-0000-0000-000000000002','transmission','transmission.current.type') AS item;
RESET ROLE;
\ir ../migrations/20261222044215_cite_retained_gear_items.sql
\ir ../migrations/20261222044215_cite_retained_gear_items.sql
SET ROLE anon;
DO $test$
DECLARE
  v constant uuid := '10000000-0000-0000-0000-000000000002';
  t jsonb;
  d jsonb;
BEGIN
  d := public.t_item(v,'drivetrain','drivetrain.current.layout');
  PERFORM public.t_assert(d#>>'{sources,0,listing_quote,captured_at}'='2026-01-21T12:01:00Z'
    AND d#>>'{sources,0,listing_quote,property_key}'='drivetrain_layout', 'quote and capture clock from admitted drive claim');
  t := public.t_item(v,'transmission','transmission.current.type');
  PERFORM public.t_assert(t::text LIKE '%"context": true%' AND t::text LIKE '%six-speed automatic transmission.%'
    AND t::text LIKE '%https://bringatrailer.com/listing/fixture-1/%', 'exact gearbox named in the drive quote');
  PERFORM public.t_assert((SELECT item->>'status'=t->>'status' AND item->'agreement' IS NOT DISTINCT FROM t->'agreement'
    AND (SELECT jsonb_agg(z-'sources') FROM jsonb_array_elements(item->'sides') z)
        IS NOT DISTINCT FROM (SELECT jsonb_agg(z-'sources') FROM jsonb_array_elements(t->'sides') z) FROM pre),
    'context does not change witness counts or resolve conflicting testimony');
  SET LOCAL fixture.scenario = 'direct';
  t := public.t_item(v,'transmission','transmission.current.type');
  PERFORM public.t_assert(t::text LIKE '%"listing_quote"%' AND t::text NOT LIKE '%"context": true%'
    AND t->>'status'='conflict', 'direct typed claim stays on its side of a conflict');
  SET LOCAL fixture.scenario = 'other';
  PERFORM public.t_assert(public.vehicle_facet_items(v,'transmission')::text NOT LIKE '%listing_quote%',
    'other gearbox cannot support the vehicle record');
  SET LOCAL fixture.scenario = 'missing';
  PERFORM public.t_assert(public.vehicle_facet_items(v,'drivetrain')::text NOT LIKE '%listing_quote%',
    'no substitute text for a missing sentence');
  SET LOCAL fixture.scenario = 'denied';
  PERFORM public.t_assert(public.vehicle_facet_items(v,NULL)::text NOT LIKE '%listing_quote%',
    'matcher rejection hides the quote on every item');
  PERFORM public.t_assert(public.t_item('10000000-0000-0000-0000-000000000004','transmission','transmission.current.type') IS NULL,
    'private vehicle remains hidden');
END
$test$;
RESET ROLE;

-- Count one publication once, including a URL with no trailing slash.
UPDATE public.field_evidence SET source_type='scraped_listing', proposed_value='automatic',
       extraction_context='https://bringatrailer.com/listing/fixture-1'
WHERE vehicle_id='10000000-0000-0000-0000-000000000002' AND field_name='transmission' AND source_type='fixture_dealer';
SET ROLE anon;
SET fixture.scenario = 'direct';
DO $test$
DECLARE t jsonb := public.t_item('10000000-0000-0000-0000-000000000002','transmission','transmission.current.type');
BEGIN
  PERFORM public.t_assert(t->>'status'='claim' AND t->>'basis' IS NULL
    AND coalesce((t#>>'{agreement,sources}')::int,1)=1, 'a repeated extraction never establishes the listing');
  PERFORM public.t_assert((SELECT count(*) FILTER (WHERE s->>'same_listing'='true' AND s->>'slug'='scraped_listing'
      AND s->>'observed_at' IS NOT NULL AND s->>'url'='https://bringatrailer.com/listing/fixture-1/')=1
    AND count(*) FILTER (WHERE s#>>'{listing_quote,captured_at}'='2026-01-21T12:01:00Z')=1
    FROM jsonb_array_elements(t->'sources') s), 'retain both dates and links without duplicating text');
END
$test$;
RESET ROLE;
UPDATE public.field_evidence SET extraction_context='https://bringatrailer.com/listing/fixture-10/'
WHERE vehicle_id='10000000-0000-0000-0000-000000000002' AND field_name='transmission' AND source_type='scraped_listing';
SET ROLE anon;
DO $test$
DECLARE t jsonb := public.t_item('10000000-0000-0000-0000-000000000002','transmission','transmission.current.type');
BEGIN
  PERFORM public.t_assert(t->>'status'='established'
    AND (SELECT count(*) FROM jsonb_array_elements(t->'sources') s WHERE s->>'class'='claim')=2
    AND t::text NOT LIKE '%same_listing%' AND t::text NOT LIKE '%fixture-10%',
    'other URLs keep their original grouping and private context');
END
$test$;
RESET ROLE;
UPDATE public.field_evidence SET extraction_context='https://bringatrailer.com/listing/fixture-1/', proposed_value='Manual'
WHERE vehicle_id='10000000-0000-0000-0000-000000000002' AND field_name='transmission' AND source_type='scraped_listing';
SET ROLE anon;
DO $test$
DECLARE t jsonb := public.t_item('10000000-0000-0000-0000-000000000002','transmission','transmission.current.type');
BEGIN
  PERFORM public.t_assert(t->>'status'='conflict' AND jsonb_array_length(t->'sides')=2
    AND t::text LIKE '%"same_listing": true%' AND t::text LIKE '%"listing_quote"%',
    'a disagreement on the same listing retains the two dated sides');
END
$test$;
RESET ROLE;
