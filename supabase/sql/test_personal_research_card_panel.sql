-- Real PG17 in a disposable, initially empty dm_refinement_* database.
\ir test_feed_signals.sql
BEGIN;
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY,display_name text);
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,canonical_make_id uuid REFERENCES public.canonical_makes(id),make text,model text,year int,is_public bool,
                             deleted_at timestamptz,merged_into_vehicle_id uuid REFERENCES public.vehicles(id),listing_kind text);
GRANT SELECT ON public.vehicles,public.canonical_makes TO authenticated;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible ON public.vehicles FOR SELECT TO authenticated USING (is_public);
-- Minimal production keys; include the six shipped frame names and actual wildcard slots.
CREATE TABLE public.card_frames(key text PRIMARY KEY,retired_at timestamptz);
CREATE TABLE public.card_frame_zones(frame_key text,zone_key text,retired_at timestamptz,PRIMARY KEY(frame_key,zone_key));
CREATE TABLE public.card_zone_datums(datum_key text PRIMARY KEY);
INSERT INTO public.card_frames(key) VALUES ('arcane'),('battle'),('creature'),('house'),('stages'),('tech');
INSERT INTO public.card_frames VALUES ('archived',now());
INSERT INTO public.card_frame_zones VALUES ('*','set',NULL),('creature','set',NULL),('*','imprint',NULL),('*','seller',NULL),('*','title',NULL),('*','cylinders',NULL),('arcane','seller',NULL),
  ('battle','title',now()),('archived','seller',NULL),('arcane','analysis',NULL);
INSERT INTO public.card_zone_datums VALUES ('seller_type'),('title_status'),('watchers'),('design_credit'),('production'),('print_copy');
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION pg_temp.panel(n integer, f text, z text, datum text DEFAULT NULL, vehicle integer DEFAULT 1)
RETURNS jsonb LANGUAGE sql STABLE RETURN jsonb_strip_nulls(jsonb_build_object(
  'id',pg_temp.k(n),'session_id',pg_temp.k(0),'at',to_char(now() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
  'kind','zone_panel_open','item_id','ask:' || pg_temp.k(vehicle)::text,'vehicle_id',pg_temp.k(vehicle),
  'frame_key',f,'zone_key',z,'datum_key',datum));
INSERT INTO public.vehicles(id,make,model,year,is_public,deleted_at,merged_into_vehicle_id,listing_kind)
VALUES (pg_temp.k(1),'Ford','Bronco',1978,true,NULL,NULL,NULL),
       (pg_temp.k(2),'Ford','Bronco',1979,false,NULL,NULL,NULL),
       (pg_temp.k(3),'Ford','Bronco',1980,true,now(),NULL,NULL),
       (pg_temp.k(4),'Ford','Bronco',1981,true,NULL,pg_temp.k(1),NULL),
       (pg_temp.k(5),'Ford','Bronco',1982,true,NULL,NULL,'non_vehicle_item');

COMMIT;
\ir ../migrations/20261204233158_personal_research_activity.sql
\ir ../migrations/20261205023128_personal_research_card_panel.sql
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"role":"authenticated","sub":"00000000-0000-0000-0000-00000000000a"}';
SELECT t_assert(t_refused($q$SELECT public.record_my_research_signals(jsonb_build_array(pg_temp.panel(100,'tech','seller')),
  '00000000-0000-0000-0000-00000000000b')$q$),'panel-only batch rejects a switched capture account');
SELECT t_assert(t_refused('TABLE private.research_card_panels'),'no app access to the private schema');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.panel(100,'tech','seller','seller_type')),auth.uid(),'web','vehicle_profile')->>'skipped')='1',
  'web does not emit iOS card panels');

DO $$
DECLARE ack jsonb;
BEGIN
  ack := public.record_my_research_signals(jsonb_build_array(
    pg_temp.panel(100,'arcane','seller','seller_type'),pg_temp.panel(101,'battle','seller','seller_type'),
    pg_temp.panel(102,'creature','seller','seller_type'),pg_temp.panel(103,'house','seller','seller_type'),
    pg_temp.panel(104,'stages','seller','seller_type'),pg_temp.panel(105,'tech','seller','seller_type'),
    pg_temp.panel(106,'battle','title','title_status'),pg_temp.panel(107,'tech','cylinders'),
    pg_temp.panel(108,'tech','seller')||'{"kind":"open_profile"}',
    pg_temp.panel(109,'tech','seller','watchers'),pg_temp.panel(110,'tech','cylinders','cylinders'),
    pg_temp.panel(111,'tech','seller','missing'),pg_temp.panel(112,'missing','seller'),pg_temp.panel(113,'archived','seller'),
    pg_temp.panel(114,'arcane','analysis'),pg_temp.panel(115,'tech','missing'),
    pg_temp.panel(116,'tech','seller',NULL,2),pg_temp.panel(117,'tech','seller',NULL,3),
    pg_temp.panel(118,'tech','seller',NULL,4),pg_temp.panel(119,'tech','seller',NULL,5),
    pg_temp.panel(120,'tech','seller',NULL,6),pg_temp.panel(121,'tech','seller')-'vehicle_id',
    pg_temp.panel(122,'tech','seller')||'{"at":"2026-11-31T00:00:00Z"}'
  ),auth.uid());
  PERFORM t_assert(ack @> '{"ok":true,"received":23,"accepted":9,"skipped":14}' AND jsonb_array_length(ack->'skipped_ids')=14,
                  'all six frames plus exact, wildcard and no-datum receipts accepted; unknown, unrelated, retired, hidden and malformed cases skipped');
  PERFORM t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.panel(100,'arcane','seller','seller_type')),
                  auth.uid())->>'accepted')='0','retry of a valid panel adds nothing');
END $$;

DO $$
DECLARE s jsonb := public.get_my_research_activity(); d jsonb := public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'->0;
BEGIN
  PERFORM t_assert(s->'topics'->0 @> '{"event_count":9,"zone_panels":8,"other_events":8,"opens":1,"vehicle_count":1}',
                   'each panel counts once in the existing grain; the named panel count is a subset of other events');
  PERFORM t_assert(d @> '{"event_count":9,"zone_panels":8}' AND jsonb_array_length(d->'recent_events')=5 AND
    EXISTS(SELECT FROM jsonb_array_elements(d->'recent_events') e WHERE e @> '{"kind":"zone_panel_open","destination":"panel"}'
           AND e?'frame_key' AND e?'rule_frame_key' AND e?'zone_key'), 'drill includes contextualized bounded events');
  PERFORM t_assert((public.get_my_research_activity_detail('Ford','Bronco')->'panel_focus'->0)
    @> jsonb_build_object('zone_key','seller','vehicle_count',1,'event_count',6,'active_days',1,
                           'latest_vehicle_id',pg_temp.k(1),'latest_vehicle_title','1978 Ford Bronco'),
    'research focus counts six opens across one car, including receipts outside the recent-five list');
  PERFORM t_assert(public.get_my_research_activity_detail('Ford','Unrelated')->'panel_focus'='[]'::jsonb,
    'focus stays inside the selected make/model');
END $$;
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM private.research_card_panels)=8 AND
  (SELECT count(*) FROM private.research_card_panels WHERE zone_key='seller' AND rule_frame_key='*')=5 AND
  EXISTS(SELECT FROM private.research_card_panels WHERE frame_key='arcane' AND rule_frame_key='arcane' AND zone_key='seller') AND
  EXISTS(SELECT FROM private.research_card_panels WHERE frame_key='battle' AND rule_frame_key='*' AND zone_key='title') AND
  EXISTS(SELECT FROM private.research_card_panels WHERE zone_key='cylinders' AND datum_key IS NULL),
  'canonical exact/active wildcard rules retained independently from actual rendered frame');
UPDATE public.card_frame_zones SET retired_at=now() WHERE zone_key='cylinders';
SET LOCAL ROLE authenticated;
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(pg_temp.panel(130,'tech','cylinders')),auth.uid())->>'skipped'='1',
  'new recording excluded when no active exact or wildcard rule exists');
SELECT t_assert(public.get_my_research_activity()->'topics'->0->>'zone_panels'='8','a later retired rule does not erase an earlier valid observation');
SELECT t_assert((public.record_feed_signals(jsonb_build_array(pg_temp.panel(140,'tech','seller')||'{"kind":"press"}'))->>'accepted')='1'
  AND (public.record_feed_signals(jsonb_build_array(pg_temp.panel(141,'tech','seller')))->>'skipped')='1', 'old device writer and vocabulary preserved');
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(pg_temp.panel(140,'tech','seller')),auth.uid())->>'accepted'='0',
  'preexisting legacy ID cannot acquire a panel detail');

SET LOCAL request.jwt.claims = '{"role":"authenticated","sub":"00000000-0000-0000-0000-00000000000b"}';
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb AND
   public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'='[]'::jsonb,'second account cannot see any panels recorded by first');
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(pg_temp.panel(100,'tech','seller','seller_type'),
  pg_temp.panel(100,'battle','title','title_status')),auth.uid())->>'accepted'='1','duplicate IDs counted once inside a batch and scoped to account');
SELECT t_assert(public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'->0->'recent_events'->0
   @> '{"kind":"zone_panel_open","frame_key":"tech","rule_frame_key":"*","zone_key":"seller","datum_key":"seller_type","destination":"panel"}',
   'deterministic first valid payload supplies exact account-specific receipt');
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(
   pg_temp.panel(202,'creature','set'), pg_temp.panel(203,'house','imprint','design_credit'),
   pg_temp.panel(204,'creature','set','production'), pg_temp.panel(205,'house','imprint','print_copy')),auth.uid())
   @> '{"accepted":2,"skipped":2}', 'a production or imprint panel open does not assert a citation view or issuance');
SELECT t_assert((public.get_my_research_activity_detail('Ford','Bronco')->'panel_focus') @>
   '[{"zone_key":"imprint","event_count":1},{"zone_key":"set","event_count":1}]',
   'catalogue and publisher panels appear as independent research subjects');
RESET ROLE;
INSERT INTO public.vehicles(id,make,model,year,is_public)
VALUES (pg_temp.k(29),'Chevrolet','C10',1972,true);
SET LOCAL ROLE authenticated;
SELECT t_assert(public.record_my_research_signals(jsonb_build_array(pg_temp.panel(209,'house','set',NULL,29)),auth.uid())->>'accepted'='1',
  'a different model family contributes an independently admitted catalogue panel');
SELECT t_assert(public.get_my_research_activity()->'panel_focus' @>
  '[{"zone_key":"set","vehicle_count":2,"topic_count":2,"event_count":2}]'
  AND public.get_my_research_activity_detail('Ford','Bronco')->'panel_focus' @>
  '[{"zone_key":"set","vehicle_count":1,"topic_count":1,"event_count":1}]',
  'the overview combines distinct vehicles and families, while topic detail stays scoped');
RESET ROLE;
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.k(29);
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.k(1);
SET LOCAL ROLE authenticated;
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb,'privacy changes hide prior panel details');
SET LOCAL ROLE anon;
SELECT t_assert(t_refused($q$SELECT public.record_my_research_signals('[]',NULL)$q$)
  AND t_refused('SELECT public.get_my_research_activity()'), 'anonymous cannot call either endpoint');
RESET ROLE;
ROLLBACK;
