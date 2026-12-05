-- Disposable PG17. The capability fixture and production job readers run first.
\set ON_ERROR_STOP on
\set research_work_needs_approved_actor true
\ir test_capability_fold.sql
\unset research_work_needs_approved_actor
\ir ../migrations/20261122063000_feed_signals.sql
BEGIN;
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY,display_name text);
ALTER TABLE public.vehicles ADD COLUMN canonical_make_id uuid, ADD COLUMN deleted_at timestamptz, ADD COLUMN listing_kind text;
GRANT SELECT ON public.canonical_makes,public.vehicles TO authenticated;
-- Only the published catalogue entries used by this integration case.
CREATE TABLE public.card_frames(key text PRIMARY KEY,retired_at timestamptz);
CREATE TABLE public.card_frame_zones(frame_key text,zone_key text,retired_at timestamptz,PRIMARY KEY(frame_key,zone_key));
CREATE TABLE public.card_zone_datums(datum_key text PRIMARY KEY);
INSERT INTO public.card_frames VALUES ('battle',NULL);
INSERT INTO public.card_frame_zones VALUES ('*','seller',NULL);
INSERT INTO public.card_zone_datums VALUES ('seller_type');
COMMIT;
\ir ../migrations/20261204233158_personal_research_activity.sql
\ir ../migrations/20261205023128_personal_research_card_panel.sql
\ir ../migrations/20261205025412_research_work_specifications.sql

\set account '10000000-0000-0000-0000-00000000000f'
\set actor '60000000-0000-0000-0000-000000000001'
\set car '40000000-0000-0000-0000-000000000001'
\set job '30000000-0000-0000-0000-000000000001'
\set mig '53000000-0000-0000-0000-000000000002'
\set requested '53000000-0000-0000-0000-000000000003'
\set component '52000000-0000-0000-0000-000000000002'
BEGIN;
UPDATE public.vehicles SET make='Fixture',model='Truck',is_public=true WHERE id=:'car';
CREATE FUNCTION pg_temp.work_read() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT public.get_my_research_activity_detail('Fixture','Truck')->'work_evidence' $$;
SELECT public.as_user(:'account');
SET LOCAL ROLE authenticated;
SELECT t_assert(pg_temp.work_read() = '{"total_witnesses":0,"witnesses":[]}'::jsonb,'no checked attention on the work vehicle means no join');
RESET ROLE;
INSERT INTO public.feed_signals(id,user_id,at,item_id,kind,vehicle_id,capture_account_checked)
VALUES(gen_random_uuid(),:'account',now(),'fixture','open_profile',:'car',true);
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,
 'the real operations reader omits the fixture’s unsnapshotted performed specs; their folded claim and its conflict are withheld');
RESET ROLE;

-- Exercise the positive boundary with the exact published reader shape; leave the original source evidence intact.
-- The standalone job-resource contract exercises the source snapshots producing these projections.
CREATE TABLE public.fixture_job_projection(work_order_id uuid PRIMARY KEY,operations jsonb,resources jsonb);
INSERT INTO public.fixture_job_projection VALUES(:'job',
 '{"operations":[{"id":"51000000-0000-0000-0000-000000000002","specifications":[
 {"id":"53000000-0000-0000-0000-000000000002","specification_stage":"reported_performed","process_key":"welding.mig"},
 {"id":"53000000-0000-0000-0000-000000000003","specification_stage":"requested","process_key":"welding.tig"}]}]}',
 '{"specification_comparisons":[{"requested_id":"53000000-0000-0000-0000-000000000003","compared_id":"53000000-0000-0000-0000-000000000002","compared_stage":"reported_performed","operation_link":"same_operation","process_relation":"different"}]}');
CREATE OR REPLACE FUNCTION public.work_order_operations_read(p_work_order_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,public AS $$ SELECT operations FROM public.fixture_job_projection WHERE work_order_id=p_work_order_id $$;
CREATE OR REPLACE FUNCTION public.work_order_resources_read(p_work_order_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,public AS $$ SELECT resources FROM public.fixture_job_projection WHERE work_order_id=p_work_order_id $$;
SET LOCAL ROLE authenticated;
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(jsonb_build_object(
 'id',gen_random_uuid(),'vehicle_id',:'car','session_id',gen_random_uuid(),'at',now(),'kind','zone_panel_open',
 'item_id','ask:'||:'car','frame_key','battle','zone_key','seller','datum_key','seller_type')),
 auth.uid(),'ios','explore_browse')->>'accepted'='1','valid account-bound seller panel on the same vehicle');
SELECT t_assert(public.get_my_research_activity()->'panel_focus' @> '[{"zone_key":"seller","topic_count":1,"event_count":1}]'
 AND public.get_my_research_activity_detail('Fixture','Truck')->'panel_focus' @> '[{"zone_key":"seller","vehicle_count":1,"event_count":1}]',
 'applying the exact-work wrapper preserves global and topic field activity');
SELECT pg_temp.work_read() AS seen \gset
SELECT t_assert((:'seen'::jsonb->>'total_witnesses')::int=2,'one performed specification and one contradictory request are counted separately');
SELECT t_assert(EXISTS (SELECT FROM jsonb_array_elements(:'seen'::jsonb->'witnesses') w
 WHERE w->>'specification_id'=:'mig' AND w->>'direction'='for' AND w->>'viewer_is_performer'='true' AND w->>'public_job'='true'
 AND w->>'work_order_id'=:'job' AND w->>'vehicle_id'=:'car' AND w->>'demonstrated_on' IS NOT NULL AND w->'capabilities' ? 'welding_mig'),
 'own and public access are distinct; performed work identifies the field and its original date');
SELECT t_assert(EXISTS (SELECT FROM jsonb_array_elements(:'seen'::jsonb->'witnesses') w
 WHERE w->>'specification_id'=:'requested' AND w->>'direction'='against' AND w->'compared_performed' @> jsonb_build_array(jsonb_build_object('specification_id',:'mig'))),
 'requested conflict points to the exact current attributed and published performed record');
SELECT t_assert(NOT public.get_my_research_activity() ? 'work_evidence' AND NOT has_schema_privilege(current_user,'private','USAGE'),
 'summary and private schema access unchanged');
RESET ROLE;
INSERT INTO public.feed_signals(id,user_id,at,item_id,kind,vehicle_id,capture_account_checked)
VALUES(gen_random_uuid(),'10000000-0000-0000-0000-000000000009',now(),'also viewed this vehicle','open_profile',:'car',true);
SELECT public.as_user('10000000-0000-0000-0000-000000000009');
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'another account with a pending claim sees no work');
RESET ROLE;
SELECT public.as_user(:'account');
COMMIT;
BEGIN;
INSERT INTO public.vehicles(id,make,model,is_public)
SELECT md5('research-work-page-'||n)::uuid,'Fixture','Truck',true FROM generate_series(1,50) n;
INSERT INTO public.feed_signals(id,user_id,at,item_id,kind,vehicle_id,capture_account_checked)
SELECT gen_random_uuid(),:'account',now(),'page example','open_profile',md5('research-work-page-'||n)::uuid,true
FROM generate_series(1,50) n;
SET LOCAL ROLE authenticated;
SELECT t_assert(public.get_my_research_activity_detail('Fixture','Truck')->>'total_vehicles'='51'
 AND jsonb_array_length(public.get_my_research_activity_detail('Fixture','Truck')->'vehicles')=50 AND (pg_temp.work_read()->>'total_witnesses')::int=0,
 'the 51st most recently visited vehicle cannot contribute work through a sibling vehicle in the topic');
ROLLBACK;
BEGIN;
UPDATE public.fixture_job_projection SET resources='{"specification_comparisons":[]}';
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=1,'a corrected comparison removes the contrary basis immediately');
ROLLBACK;
BEGIN;
INSERT INTO public.work_order_line_items(id,work_order_id,line_number,task_type,actor_id,component_event_id,status)
VALUES(gen_random_uuid(),:'job',9,'fabricate',:'actor',:'component','complete');
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'ambiguous event-to-operation attribution removes perform and conflict');
ROLLBACK;
BEGIN;
INSERT INTO public.account_link_claims(user_id, platform, handle, actor_id, status, verification_method)
VALUES(:'account','nuke_actor','60000000-0000-0000-0000-000000000002','60000000-0000-0000-0000-000000000002','pending','self_claim');
SELECT public.approve_actor_link_claim(id,'work_evidence','[{"kind":"work_session","id":"54000000-0000-0000-0000-000000000001"}]',
  '10000000-0000-0000-0000-00000000000a',NULL)
FROM public.account_link_claims WHERE user_id=:'account' AND actor_id='60000000-0000-0000-0000-000000000002';
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'an account with two independently approved actors is ambiguous');
ROLLBACK;
BEGIN;
-- Simulate the inverse lookup returning two authorized claimants; the private helper must require exactly this account.
CREATE OR REPLACE FUNCTION public.capability_evidenced_users(p_actor_id uuid) RETURNS uuid[] LANGUAGE sql STABLE SECURITY DEFINER
 SET search_path=pg_catalog AS $$ SELECT ARRAY['10000000-0000-0000-0000-00000000000f'::uuid,'10000000-0000-0000-0000-000000000009'::uuid] $$;
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'an actor linked to a second account is withheld');
ROLLBACK;
BEGIN;
UPDATE public.account_link_claims SET status='rejected' WHERE user_id=:'account' AND actor_id=:'actor';
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'revoked actor link cannot expose work');
ROLLBACK;
BEGIN;
UPDATE public.vehicles SET is_public=false WHERE id=:'car';
SET LOCAL ROLE authenticated;
SELECT t_assert((pg_temp.work_read()->>'total_witnesses')::int=0,'formerly visible vehicle drops out');
ROLLBACK;
BEGIN;
SET LOCAL ROLE anon;
SELECT t_assert(t_refused($q$SELECT public.get_my_research_activity_detail('Fixture','Truck')$q$),'visitor cannot read personal detail');
ROLLBACK;
