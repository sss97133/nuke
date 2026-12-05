-- Empty disposable PG17. Reuse the gallery owner's real predicates, RLS and
-- synthetic photos. The seven original photo facts remain intact.
\ir test_gallery_plate_privacy_rule.sql
\ir ../migrations/20261125135000_gallery_plate_privacy_rule.sql
BEGIN;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY,display_name text);
ALTER TABLE public.vehicles ADD COLUMN canonical_make_id uuid REFERENCES public.canonical_makes(id),
  ADD COLUMN make text DEFAULT 'Ford',ADD COLUMN model text DEFAULT 'Bronco',ADD COLUMN year int DEFAULT 1978,
  ADD COLUMN merged_into_vehicle_id uuid REFERENCES public.vehicles(id),ADD COLUMN listing_kind text;
GRANT SELECT ON public.canonical_makes TO authenticated;
GRANT SELECT(canonical_make_id,make,model,year,merged_into_vehicle_id,listing_kind) ON public.vehicles TO authenticated;
CREATE TABLE public.card_frames(key text PRIMARY KEY,retired_at timestamptz);
CREATE TABLE public.card_frame_zones(frame_key text,zone_key text,retired_at timestamptz,PRIMARY KEY(frame_key,zone_key));
CREATE TABLE public.card_zone_datums(datum_key text PRIMARY KEY);
INSERT INTO public.card_frames VALUES ('battle',NULL);
INSERT INTO public.card_frame_zones VALUES ('*','seller',NULL);
INSERT INTO public.card_zone_datums VALUES ('seller_type');
COMMIT;
\ir ../migrations/20261122063000_feed_signals.sql
\ir ../migrations/20261204233158_personal_research_activity.sql
\ir ../migrations/20261205023128_personal_research_card_panel.sql
\ir ../migrations/20261205031102_personal_research_photo_opens.sql

-- Leave the clean fixture for browser integration. Test activity rolls back.
BEGIN;
CREATE FUNCTION pg_temp.photo(n integer, photo integer, car uuid DEFAULT 'a0000000-0000-0000-0000-00000000000a')
RETURNS jsonb LANGUAGE sql STABLE RETURN jsonb_build_object(
 'id',md5(n::text)::uuid,'session_id',md5('session')::uuid,'at',to_char(now() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
 'vehicle_id',car,'image_id','10000000-0000-0000-0000-'||lpad(photo::text,12,'0'),
 'item_id','image:10000000-0000-0000-0000-'||lpad(photo::text,12,'0'),'source','untrusted','kind','photo_open');
CREATE FUNCTION pg_temp.send(payload jsonb) RETURNS jsonb LANGUAGE sql VOLATILE RETURN
 public.record_my_research_signals(payload,auth.uid(),'web','vehicle_profile');
CREATE FUNCTION pg_temp.denied(sql text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE sql; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.photo(integer,integer,uuid),pg_temp.send(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.denied(text) TO anon,authenticated;
SET LOCAL ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(pg_temp.denied($q$SELECT public.record_my_research_signals(jsonb_build_array(pg_temp.photo(1,2)),
 '00000000-0000-0000-0000-000000000002','web','vehicle_profile')$q$),'photo batch enforces capture-time identity');
SELECT t_assert(pg_temp.denied($q$INSERT INTO public.feed_signals(id,user_id,at,item_id,kind)
  VALUES(md5('unchecked-photo')::uuid,auth.uid(),now(),'vehicle:a0000000-0000-0000-0000-00000000000a','photo_open')$q$)
  AND pg_temp.denied($q$INSERT INTO public.feed_signals(id,user_id,at,item_id,kind,image_id)
  VALUES(md5('unchecked-key')::uuid,auth.uid(),now(),'forged','photo','10000000-0000-0000-0000-000000000004')$q$),
  'authenticated direct inserts cannot write the exact photo key or manufacture a checked photo open');
SELECT t_assert(public.record_feed_signals(jsonb_build_array(pg_temp.photo(99,4))) @> '{"accepted":0,"skipped":1}',
  'old writer skips new photo opens');
SELECT t_assert(public.record_feed_signals(jsonb_build_array(pg_temp.photo(99,4)||'{"kind":"photo","item_id":"legacy-position","photo_index":2}')) @> '{"accepted":1,"skipped":0}',
  'legacy photo positions remain accepted');
SELECT t_assert(pg_temp.send(jsonb_build_array(pg_temp.photo(99,4))) @> '{"accepted":0,"skipped":0}',
  'a verified id replay never upgrades a legacy row');
SELECT t_assert(pg_temp.send(jsonb_build_array(pg_temp.photo(1,2),pg_temp.photo(2,2),pg_temp.photo(3,4),pg_temp.photo(4,1),
 pg_temp.photo(5,6),pg_temp.photo(6,123),pg_temp.photo(7,2,md5('wrong')::uuid),pg_temp.photo(8,2)||'{"item_id":"wrong"}',
 pg_temp.photo(9,2)||'{"at":"2026-02-31T00:00:00Z"}',pg_temp.photo(10,4)||'{"image_id":"bad"}')) @>
 '{"accepted":3,"received":10,"skipped":7}','distinct opens admitted; private custody, foreign, absent and malformed siblings skipped');
SELECT t_assert(pg_temp.send(jsonb_build_array(pg_temp.photo(1,2))) @> '{"accepted":0,"skipped":0}','event ID retry cannot inflate photo history');
SELECT t_assert((SELECT count(*)=3 AND count(DISTINCT image_id)=2 AND bool_and(source='nuke_web' AND item_id='vehicle:'||vehicle_id::text AND capture_account_checked)
  FROM public.feed_signals WHERE kind='photo_open'),
  'owner raw feed and ordinary row exports include exactly the admitted public keys and server-stamped context');
SELECT t_assert(public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'->0 @>
 '{"event_count":3,"photo_opens":3,"photo_views":3,"distinct_photos":2,"other_events":0,"photos":[{"image_id":"10000000-0000-0000-0000-000000000002","opens":2}],"recent_events":[{"destination":"photo","image_id":"10000000-0000-0000-0000-000000000004"}]}',
 'two distinct photos, three opens, exact image drill, no unrelated action count');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.photo(11,2)),auth.uid(),'ios','explore_browse')->>'skipped')='1',
 'an iOS historical photo position cannot become an explicit image open');
SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb AND NOT EXISTS(SELECT FROM public.feed_signals),
  'switching accounts hides every raw and summarized event from the original viewer');
SELECT t_assert(pg_temp.send(jsonb_build_array(pg_temp.photo(3,4))) @> '{"accepted":1,"skipped":0}',
  'another viewer may independently open the same currently public photo with the same client event id');
SELECT t_assert((SELECT count(*)=1 AND min(id::text)=md5('3')::uuid::text AND bool_and(user_id=auth.uid()) FROM public.feed_signals)
  AND public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'->0 @> '{"event_count":1,"distinct_photos":1}',
  'second viewer only sees its independent raw event and aggregate');
RESET ROLE;
-- Introduce a privacy rule for the fixture's previously public custody reading.
INSERT INTO public.image_privacy_rules(field_name,min_alnum,applies_to,reason) VALUES('paint_code',1,'custody','Test public-audience recheck');
SET LOCAL ROLE authenticated;SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'->0 @> '{"event_count":2,"photo_opens":2,"distinct_photos":1}'
  AND (SELECT count(*)=2 AND bool_and(image_id='10000000-0000-0000-0000-000000000002'::uuid)
       FROM public.feed_signals WHERE kind='photo_open')
  AND NOT EXISTS(SELECT FROM public.feed_signals WHERE id=md5('3')::uuid)
  AND pg_temp.send(jsonb_build_array(pg_temp.photo(12,4))) @> '{"accepted":0,"skipped":1}',
  'custody withdrawal hides the exact owner/uploader row from raw exports and totals, and prevents readmission');
SELECT t_assert((SELECT kind='photo' AND image_id IS NULL AND photo_index=2 AND NOT capture_account_checked
       FROM public.feed_signals WHERE id=md5('99')::uuid),
  'historical unverified photo positions remain in the owner raw feed across withdrawals');
SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(NOT EXISTS(SELECT FROM public.feed_signals) AND public.get_my_research_activity()->'topics'='[]'::jsonb
  AND pg_temp.send(jsonb_build_array(pg_temp.photo(12,4))) @> '{"accepted":0,"skipped":1}',
  'second signed-in viewer also loses the withdrawn raw event, map topic, and write eligibility');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
-- The topic list is capped at 50, while the field focus covers the entire window.
RESET ROLE;
INSERT INTO public.vehicles(id,make,model,is_public)
SELECT md5('photo-subject-'||n)::uuid,'Other fixture',n::text,true FROM generate_series(1,51) n;
SET LOCAL ROLE authenticated;
SELECT t_assert(public.record_my_research_signals(
  (SELECT jsonb_agg(jsonb_build_object('id',md5('photo-panel-'||n)::uuid,'session_id',md5('session')::uuid,
    'at',now(),'kind','zone_panel_open','item_id','ask:'||md5('photo-subject-'||n)::uuid,
    'vehicle_id',md5('photo-subject-'||n)::uuid,'frame_key','battle','zone_key','seller','datum_key','seller_type'))
   FROM generate_series(1,51) n),auth.uid(),'ios','explore_browse') @> '{"accepted":51,"skipped":0}', 'existing iOS panel admission still accepts checked panels after the photo migration');
SELECT t_assert((SELECT doc->>'total_topics'='52' AND jsonb_array_length(doc->'topics')=50
  AND doc->'panel_focus' @> '[{"zone_key":"seller","topic_count":51,"vehicle_count":51,"event_count":51}]'
  FROM (SELECT public.get_my_research_activity() AS doc) summary), 'global panel focus includes topics outside the latest 50 alongside gallery activity');
SET LOCAL ROLE anon;
SELECT t_assert(pg_temp.denied($q$SELECT public.record_my_research_signals('[]',NULL,'web','vehicle_profile')$q$),'anonymous cannot submit');
SELECT t_assert(pg_temp.denied('SELECT image_id FROM public.feed_signals')
  AND pg_temp.denied($q$INSERT INTO public.feed_signals(id,user_id,at,item_id,kind)
    VALUES(md5('anon-photo')::uuid,'00000000-0000-0000-0000-000000000001',now(),'forged','photo_open')$q$),
  'anonymous raw photo reads and writes are denied');
RESET ROLE;
SELECT t_assert(EXISTS(SELECT FROM pg_constraint c JOIN pg_attribute a
   ON a.attrelid=c.conrelid AND c.conkey=ARRAY[a.attnum]
   WHERE c.conrelid='public.feed_signals'::regclass AND c.confrelid='public.vehicle_images'::regclass
     AND a.attname='image_id' AND c.contype='f' AND c.confdeltype='n'),
  'the canonical image key has an enforced ON DELETE SET NULL foreign key');
\ir measure_personal_research_activity.sql
ROLLBACK;
