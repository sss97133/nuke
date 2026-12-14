-- The real component fixture includes repeated positions, competing values,
-- a second photographed position with the same value.
\set ON_ERROR_STOP on
\ir test_component_supersession_currentness.sql
ALTER TABLE public.schema_proposals ADD COLUMN motivating_observation_ids uuid[];
CREATE FUNCTION public.image_stage_coverage() RETURNS jsonb
 LANGUAGE sql AS $$ SELECT '{"flow":1}'::jsonb $$;
CREATE FUNCTION public.image_stage_levels_json(uuid) RETURNS jsonb
 LANGUAGE sql AS $$ SELECT '{"levels":1}'::jsonb $$;
\ir ../migrations/20261116042000_image_stage_coverage_model_gain.sql

-- Install the two lines changed in the prior stages migration. Its other sections
-- need the full stage queue. The migration under test checks this exact body hash.
DO $fixture$
BEGIN
 EXECUTE replace(pg_get_functiondef('public.image_stage_coverage(uuid)'::regprocedure),
    $old$'image_stage_coverage(vehicle)/20261116042000',$old$,
    $new$'image_stage_coverage(vehicle)/20261120130000',
  'levels',public.image_stage_levels_json(p_vehicle_id),$new$);
END $fixture$;
\set vehicle '10000000-0000-4000-8000-000000000001'
SELECT public.image_stage_coverage(:'vehicle')->'model_gain' AS old_gain \gset
\ir ../migrations/20261214060200_image_stage_component_subject.sql
SET ROLE service_role;
SELECT public.image_stage_coverage(:'vehicle') AS result \gset
RESET ROLE;
SELECT test_assert(:'old_gain'::jsonb @> '{"keyed":6,"folded_claims":3,"connected_rows":4}',
 'fixture reproduces same-day cross-position collision');
SELECT test_assert(:'result'::jsonb->'model_gain' @>
 '{"keyed":6,"folded_claims":5,"connected_rows":2,"claims_carried_by_2plus_rows":1,
   "proven":0,"cited_by_a_work_record":0,"witnessed_observations":9,"photos_witnessed":3}',
 'distinct positions remain separate and only the true repeat connects');
SELECT test_assert(((:'result'::jsonb->'model_gain') - 'folded_claims' - 'connected_rows')
  = (:'old_gain'::jsonb - 'folded_claims' - 'connected_rows'), 'other measures stable');
SELECT test_assert(:'result'::jsonb->'levels' = '{"levels":1}'::jsonb
  AND public.image_stage_coverage() = '{"flow":1}'::jsonb, 'levels and global flow preserved');
SELECT test_assert(NOT has_function_privilege('anon','public.image_stage_coverage(uuid)','execute')
 AND NOT has_function_privilege('authenticated','public.image_stage_coverage(uuid)','execute'),
 'service-only ACL retained');

-- Present a superseded copy of one image to the actual matcher. Only the fixture
-- function changes in this transaction. No observations, witnesses or images change.
BEGIN;
CREATE OR REPLACE FUNCTION public.component_reading_current(p_observation uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $test$
 SELECT EXISTS(
   SELECT 1 FROM public.vehicle_observations c
   JOIN public.vehicle_observations p ON p.id=c.source_observation_id
   JOIN public.observation_witnesses w ON w.observation_id=c.id
   JOIN public.vehicle_images i ON i.id=w.image_id
   WHERE c.id=p_observation AND public.component_reading_matches(p,c,
     CASE WHEN i.id='20000000-0000-4000-8000-000000000001' THEN
       jsonb_populate_record(i,'{"superseded_by":"20000000-0000-4000-8000-000000000099"}')
       ELSE i END))
$test$;
SELECT test_assert((SELECT count(*) FROM public.vehicle_observations c
 JOIN public.observation_witnesses w ON w.observation_id=c.id
 WHERE w.image_id='20000000-0000-4000-8000-000000000001'
   AND c.extraction_method='retained_component_reading_v1') = 2,
 'two typed sightings depend on this image');
SELECT test_assert(public.image_stage_coverage(:'vehicle')->'model_gain' @>
 '{"keyed":4,"witnessed_observations":7,"connected_rows":0}', 'no credit for children of a superseded source');
ROLLBACK;
SELECT test_assert(public.image_stage_coverage(:'vehicle')->'model_gain' = (:'result'::jsonb->'model_gain'),
 'replay from unchanged witnesses');
