-- Run with psql in an empty disposable dm_refinement_* database on PG17.
-- Reuse the feed contract's guarded bootstrap, actual parser, grants and RLS.
\ir test_feed_signals.sql
BEGIN;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY, display_name text);
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, canonical_make_id uuid REFERENCES public.canonical_makes,
  make text, model text, year int, is_public boolean, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id), listing_kind text
);
GRANT SELECT ON public.vehicles, public.canonical_makes TO authenticated;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
-- The reader must apply all product gates even with wider underlying access.
CREATE POLICY fixture_read ON public.vehicles FOR SELECT TO authenticated USING (true);

CREATE FUNCTION pg_temp.key(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION pg_temp.event(n integer, vehicle integer, kind text, age interval)
RETURNS jsonb LANGUAGE sql STABLE RETURN jsonb_build_object(
  'id', pg_temp.key(n), 'vehicle_id', pg_temp.key(vehicle), 'item_id', 'vehicle:' || pg_temp.key(vehicle)::text,
  'at', to_char((now()-age) AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), 'kind', kind);
INSERT INTO public.canonical_makes VALUES (pg_temp.key(1000),'Ford');
INSERT INTO public.vehicles(id,canonical_make_id, make,model,year,is_public,deleted_at,merged_into_vehicle_id,listing_kind)
VALUES (pg_temp.key(1),pg_temp.key(1000),'FORD','Bronco',1977,true,NULL,NULL,NULL),
       (pg_temp.key(2),NULL,'Ford','Bronco',1979,true,NULL,NULL,NULL),
       (pg_temp.key(3),NULL,'Private','Vehicle',2000,false,NULL,NULL,NULL),
       (pg_temp.key(4),NULL,'Deleted','Vehicle',2000,true,now(),NULL,NULL),
       (pg_temp.key(5),NULL,'Merged','Vehicle',2000,true,NULL,pg_temp.key(2),NULL),
       (pg_temp.key(6),NULL,'Not','Vehicle',2000,true,NULL,NULL,'non_vehicle_item');

COMMIT;
\ir ../migrations/20261204233158_personal_research_activity.sql
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"role":"authenticated","sub":"00000000-0000-0000-0000-00000000000a"}';
SELECT t_assert(NOT has_schema_privilege(current_user,'private','USAGE'), 'the app has no general access to private');
SELECT t_assert(t_refused($q$SELECT public.record_my_research_signals('[]','00000000-0000-0000-0000-00000000000b')$q$),
                'capture-time B cannot upload as A');
SELECT t_assert(t_refused($q$SELECT public.record_my_research_signals('[]',NULL)$q$), 'unbound capture refused');
SELECT t_assert(t_refused($q$INSERT INTO public.feed_signals(id,user_id,at,item_id,kind,capture_account_checked)
  VALUES (gen_random_uuid(), auth.uid(), now(), 'raw','impression',true)$q$), 'direct marker insert refused');

SELECT t_assert((public.record_feed_signals(jsonb_build_array(pg_temp.event(100,1,'impression','1 hour')))->>'accepted')::int=1,
                'older RPC still accepts an event');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.event(100,1,'impression','1 hour')),auth.uid())->>'accepted')::int=0,
                'a retry cannot upgrade the legacy row');
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb, 'legacy history excluded');
SELECT t_assert((public.record_my_research_signals(
  jsonb_build_array(pg_temp.event(101,1,'impression','2 days'), pg_temp.event(102,1,'open_listing','50 minutes'),
                    pg_temp.event(103,1,'photo','49 minutes'), pg_temp.event(104,2,'dwell','48 minutes') || '{"dwell_ms":1122}',
                    pg_temp.event(105,1,'comment_open','47 minutes'), pg_temp.event(106,3,'open_profile','42 minutes'),
                    pg_temp.event(107,4,'open_profile','41 minutes'), pg_temp.event(108,5,'open_profile','40 minutes'),
                    pg_temp.event(109,6,'open_profile','39 minutes'), pg_temp.event(110,7,'open_profile','38 minutes'),
                    pg_temp.event(111,1,'open_profile','31 days')), auth.uid())->>'accepted')::int=11, 'signed iOS batch');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.event(112,1,'open_profile','10 minutes')),
                auth.uid(),'web','vehicle_profile')->>'accepted')::int=1,'web capture with declared client and surface');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.event(112,1,'open_profile','10 minutes')),
                auth.uid(),'web','vehicle_profile')->>'accepted')::int=0, 'web retry idempotent');
DO $$
DECLARE ack jsonb;
BEGIN
  ack := public.record_my_research_signals(jsonb_build_array(
    pg_temp.event(200,1,'photo','32 days'), pg_temp.event(201,2,'open_profile','32 days') || '{"item_id":"vehicle:mismatch"}',
    pg_temp.event(202,3,'open_profile','32 days'), pg_temp.event(203,4,'open_profile','32 days'),
    pg_temp.event(204,5,'open_profile','32 days'), pg_temp.event(205,6,'open_profile','32 days'),
    pg_temp.event(206,7,'open_profile','32 days'),
    pg_temp.event(207,1,'open_profile','32 days') || '{"source":"free form","page_kind":"photos","choice":"more","dwell_ms":43}',
    'not an event'::text), auth.uid(),'web','vehicle_profile');
  PERFORM t_assert(ack @> '{"ok":true,"received":9,"accepted":1,"skipped":8}' AND jsonb_array_length(ack->'skipped_ids')=7,
    'web admission requires a matching public surviving vehicle and profile-open kind; malformed peers do not stall batch');
  PERFORM t_assert((SELECT source='nuke_web' AND page_kind IS NULL AND dwell_ms IS NULL AND choice IS NULL
                    FROM public.feed_signals WHERE id=pg_temp.key(207)), 'web source and field scope set at admission');
  ack := public.record_my_research_signals(jsonb_build_array(pg_temp.event(208,1,'dwell','15 minutes') || '{"dwell_ms":"bogus"}'),
                                           auth.uid());
  PERFORM t_assert(ack->>'accepted'='1', 'iOS evidence with a missing duration remains in the existing event store');
END $$;
SELECT t_assert((public.record_my_research_signals('[]',auth.uid(),'web', 'explore_browse')->>'error')='unknown_surface',
                'mismatched client and surface refused');
SELECT t_assert((public.record_my_research_signals((SELECT jsonb_agg('{}'::jsonb) FROM generate_series(1,201)),
                auth.uid())->>'error')='too_many','201 events refused');

DO $$
DECLARE ack jsonb;
BEGIN
  ack := public.record_my_research_signals(jsonb_build_array(
    pg_temp.event(113,1,'press','9 minutes'), pg_temp.event(114,1,'open_profile','8 minutes') || '{"at":"2026-02-31T03:10:01Z"}',
    pg_temp.event(115,1,'unspecified','7 minutes')), auth.uid());
  PERFORM t_assert(ack->>'accepted'='1' AND ack->>'received'='3' AND ack->>'skipped'='2'
    AND ack->'skipped_ids'=jsonb_build_array(pg_temp.key(114),pg_temp.key(115)), 'valid rows land and bad event IDs return in order');
END $$;
DO $$
DECLARE summary jsonb := public.get_my_research_activity(); topic jsonb := summary->'topics'->0;
        detail jsonb := public.get_my_research_activity_detail('Ford','Bronco'); v jsonb := detail->'vehicles'->0;
        expected_days integer;
BEGIN
  SELECT count(DISTINCT ((now()-age) AT TIME ZONE 'UTC')::date) INTO expected_days
  FROM unnest(ARRAY[interval '2 days','50 minutes','49 minutes','48 minutes','47 minutes','10 minutes','9 minutes']) age;
  PERFORM t_assert(summary->>'account_id'=auth.uid()::text AND detail->>'account_id'=auth.uid()::text,'receipts name requesting account');
  PERFORM t_assert(summary->>'total_topics'='1' AND jsonb_array_length(summary->'topics')=1 AND
    (topic->>'active_days')::integer=expected_days AND
    topic @> '{"make":"Ford","model":"Bronco","event_count":7,"vehicle_count":2,"impressions":1,"opens":2,"photo_views":1,"dwell_events":1,"dwell_ms":1122,"other_events":2}',
    'current public canonical make groups two vehicles, sums typed actions and distinct UTC days');
  PERFORM t_assert((summary->>'window_end')::timestamptz-(summary->>'window_start')::timestamptz=interval '30 days','30-day window');
  PERFORM t_assert(detail->>'total_vehicles'='2' AND v->>'vehicle_id'=pg_temp.key(1)::text AND v->>'title'='1977 Ford Bronco'
    AND v->>'event_count'='6' AND jsonb_array_length(v->'recent_events')=5 AND v->'recent_events'->0->>'kind'='press'
    AND v->'recent_events'->1 @> '{"client":"web","surface":"vehicle_profile","kind":"open_profile"}',
    'drill returns current vehicle ID, title, chronological bounded actual events and channel');
END $$;

SET LOCAL request.jwt.claims = '{"role":"authenticated","sub":"00000000-0000-0000-0000-00000000000b"}';
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb AND public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'='[]'::jsonb
  AND public.get_my_research_activity()->>'account_id'=auth.uid()::text,'owner B cannot read owner A through either RPC');
SELECT t_assert((public.record_my_research_signals(jsonb_build_array(pg_temp.event(112,1,'photo','2 minutes')),auth.uid())->>'accepted')::int=1,
                'separate accounts may safely reuse a client event id');
SELECT t_assert(public.get_my_research_activity()->'topics'->0->>'event_count'='1','B sees only their own contribution');

RESET ROLE;
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.key(1);
SET LOCAL ROLE authenticated;
SELECT t_assert(public.get_my_research_activity()->'topics'='[]'::jsonb AND public.get_my_research_activity_detail('Ford','Bronco')->'vehicles'='[]'::jsonb,
                'vehicle disappearing from public view disappears from both projections');

RESET ROLE;
INSERT INTO public.vehicles (id,make,model,is_public)
SELECT pg_temp.key(2000+i),'Fixture','Model '||i,true FROM generate_series(1,54) i;
SET LOCAL ROLE authenticated;
SELECT public.record_my_research_signals((SELECT jsonb_agg(pg_temp.event(3000+i,2000+i,'impression',i*interval '1 minute'))
                                          FROM generate_series(1,54) i),auth.uid());
SELECT t_assert(public.get_my_research_activity()->>'total_topics'='54' AND jsonb_array_length(public.get_my_research_activity()->'topics')=50,
                'full eligible topic count accompanies a 50-row page');

SET LOCAL ROLE anon;
SET LOCAL request.jwt.claims = '{"role":"anon"}';
SELECT t_assert(t_refused('SELECT public.get_my_research_activity()') AND t_refused($q$SELECT public.get_my_research_activity_detail('Ford','Bronco')$q$)
  AND t_refused($q$SELECT public.record_my_research_signals('[]',NULL)$q$),'public clients cannot read or append');
SET LOCAL ROLE service_role;
SELECT t_assert(t_refused('SELECT public.get_my_research_activity()') AND t_refused($q$SELECT public.record_my_research_signals('[]',NULL)$q$),
                'service role has no direct grant to the personal RPCs');

RESET ROLE;
\ir measure_personal_research_activity.sql
ROLLBACK;
