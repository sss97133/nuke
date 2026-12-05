-- Disposable PG17 only. Synthetic rows on live's column shapes (read 2026-12-04), fixed clocks (no assertion depends on
-- the hour the contract runs). Proves 20261204201500_vehicle_work_now.sql:
--   derive_work_sessions makes one work day per vehicle and UTC capture day from capture-class frames with camera time
--   only (an auction-gallery import never makes a day), works on a car whose owner_id is null (the day's uploader is the
--   user), is idempotent, refreshes only its own unconfirmed 'derived' row when a day grows, never touches a completed
--   one, and never writes vehicle_images;
--   derive_work_sessions_due finds vehicles with a missing day (frames filed long after upload included);
--   vehicle_work_now_read gives the owner the live listing (active before a stale URL-less upcoming row), questions
--   paired one-to-one with seller replies (a question @-addressed to another commenter not counted), work days with
--   covers (a derived day with no capture frames hidden) and the newest capture frame time; anon gets listings only; a
--   stranger on a private car and a deleted car are refused; anon and authenticated cannot run the writers.
\set ON_ERROR_STOP on
SET TimeZone = 'UTC';
SET client_min_messages = warning;
DO $$ BEGIN
  IF current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TABLE public.vehicles(id uuid PRIMARY KEY, user_id uuid, owner_id uuid, uploaded_by uuid, is_public boolean,
  deleted_at timestamptz);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, source text,
  taken_at timestamptz, created_at timestamptz DEFAULT now(), is_superseded boolean DEFAULT false,
  image_vehicle_match_status text, is_sensitive boolean DEFAULT false, thumbnail_url text, medium_url text, image_url text,
  work_session_id uuid);
CREATE TABLE public.work_sessions(id uuid PRIMARY KEY, user_id uuid NOT NULL,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), session_date date,
  start_time timestamptz, end_time timestamptz, duration_minutes int, image_count int, status text, session_type text,
  title text, work_description text, owner_confirmed_at timestamptz, metadata jsonb,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX ON public.work_sessions(vehicle_id, start_time);
CREATE TABLE public.vehicle_events(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  source_url text, event_status text, started_at timestamptz, ended_at timestamptz, current_price numeric, high_bid numeric,
  bid_count int, comment_count int, watcher_count int, view_count int, duplicate_of_event_id uuid, updated_at timestamptz);
CREATE TABLE public.auction_events(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), outcome text,
  auction_end_date timestamptz);
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid,
  is_seller boolean, author_username text, posted_at timestamptz, comment_text text);
CREATE TABLE public.work_orders(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  status text, updated_at timestamptz DEFAULT now());
CREATE TABLE public.admin_users(user_id uuid, is_active boolean);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle uuid, p_user uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
-- Live's drafts reader refuses anyone but coalesce(owner_id, user_id); the stub keeps that rule and the item shape.
CREATE FUNCTION public.lot_comment_answer_drafts_v1(p_auction_event_id uuid, p_limit int DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v uuid;
BEGIN
  SELECT coalesce(ve.owner_id, ve.user_id) INTO v FROM auction_events a JOIN vehicles ve ON ve.id = a.vehicle_id
  WHERE a.id = p_auction_event_id;
  IF auth.uid() IS DISTINCT FROM v THEN RAISE EXCEPTION 'drafts are visible to the vehicle owner only' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('items', jsonb_build_array(
    jsonb_build_object('comment_id', 'c1', 'author', 'pontvtt', 'posted_at', '2026-12-01T17:00:00Z', 'question', 'Fitment?'),
    jsonb_build_object('comment_id', 'c2', 'author', 'pontvtt', 'posted_at', '2026-12-01T18:00:00Z', 'question', 'Docs?'),
    jsonb_build_object('comment_id', 'c3', 'author', 'Skunk', 'posted_at', '2026-12-04T14:00:00Z', 'question', 'Gaps?'),
    jsonb_build_object('comment_id', 'c4', 'author', 'Held', 'posted_at', '2026-12-03T21:00:00Z', 'question', '@source1audio July?'),
    jsonb_build_object('comment_id', 'c5', 'author', 'Fan', 'posted_at', '2026-12-03T22:00:00Z', 'question', '@SellerOne miles?')));
END $$;
GRANT EXECUTE ON FUNCTION public.lot_comment_answer_drafts_v1(uuid, int) TO anon, authenticated;

\ir ../migrations/20261204201500_vehicle_work_now.sql

CREATE FUNCTION pg_temp.ok(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE WARNING 'PASS: %', label; END $$;
CREATE FUNCTION pg_temp.state_of(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'ok'; EXCEPTION WHEN others THEN RETURN SQLSTATE; END $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO PUBLIC;

-- U works on car F (owner_id null, user_id U, public); S is a stranger; P is U's private car; D is deleted.
INSERT INTO auth.users VALUES ('00000000-0000-0000-0000-0000000000a1'), ('00000000-0000-0000-0000-0000000000b2');
INSERT INTO public.vehicles VALUES
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', NULL, NULL, true, NULL),
  ('f0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', NULL, NULL, false, NULL),
  ('f0000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000a1', NULL, NULL, true, now());
INSERT INTO public.vehicle_images(vehicle_id, user_id, source, taken_at, created_at, thumbnail_url) VALUES
  -- day A: two relay frames 10 minutes apart, filed weeks after upload
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', '2026-10-28T15:00:00Z', '2026-10-28T16:00:00Z', 'https://img.invalid/1.jpg'),
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', '2026-10-28T15:10:00Z', '2026-10-28T16:00:00Z', 'https://img.invalid/2.jpg'),
  -- day B: a Photos frame
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'iphoto', '2026-08-26T12:00:00Z', '2026-09-28T12:00:00Z', 'https://img.invalid/3.jpg'),
  -- auction gallery: no camera time, and one with a time; neither makes a day
  ('f0000000-0000-0000-0000-000000000001', NULL, 'bat_import', NULL, '2026-12-03T12:00:00Z', 'https://img.invalid/g1.jpg'),
  ('f0000000-0000-0000-0000-000000000001', NULL, 'bat_import', '2026-07-01T12:00:00Z', '2026-12-03T12:00:00Z', 'https://img.invalid/g2.jpg'),
  -- a capture frame judged unrelated to the car
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', '2026-09-01T12:00:00Z', '2026-09-01T13:00:00Z', NULL);
UPDATE public.vehicle_images SET image_vehicle_match_status = 'unrelated' WHERE thumbnail_url IS NULL;
-- A day an older writer made from gallery imports (no capture frames in its window).
INSERT INTO public.work_sessions(id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, image_count, status, session_type) VALUES
  ('5e000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'f0000000-0000-0000-0000-000000000001',
   '2026-07-01', '2026-07-01T12:00:00Z', '2026-07-01T12:00:00Z', 0, 1, 'derived', 'capture_derived');
SELECT pg_temp.ok((SELECT count(*) = 1 FROM public.work_sessions), 'one legacy session before the writer runs');

SELECT public.derive_work_sessions_due(40) AS r1 \gset
SELECT pg_temp.ok((:'r1'::jsonb ->> 'vehicles_due')::int = 1 AND (:'r1'::jsonb ->> 'vehicles_run')::int = 1,
  'driver finds the one vehicle with missing capture days, uploads weeks old included');
SELECT pg_temp.ok((SELECT count(*) = 2 FROM public.work_sessions WHERE id <> '5e000000-0000-0000-0000-000000000001'),
  'two new work days: the relay day and the Photos day; none from bat_import or the unrelated frame');
SELECT pg_temp.ok((SELECT bool_and(user_id = '00000000-0000-0000-0000-0000000000a1') FROM public.work_sessions),
  'owner_id null: the day''s uploader is the session user');
SELECT pg_temp.ok((SELECT image_count = 2 AND duration_minutes = 10 FROM public.work_sessions WHERE session_date = '2026-10-28'),
  'the relay day carries 2 frames over 10 minutes');
SELECT public.derive_work_sessions_due(40) AS r2 \gset
SELECT pg_temp.ok((:'r2'::jsonb ->> 'vehicles_due')::int = 0, 'nothing due on the next run');
SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001') AS r3 \gset
SELECT pg_temp.ok((:'r3'::jsonb ->> 'sessions_created')::int = 0 AND (:'r3'::jsonb ->> 'sessions_refreshed')::int = 0,
  're-running the writer changes nothing');

INSERT INTO public.vehicle_images(vehicle_id, user_id, source, taken_at, thumbnail_url) VALUES
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', '2026-10-28T16:10:00Z', 'https://img.invalid/4.jpg'),
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'iphoto', '2026-08-26T18:00:00Z', 'https://img.invalid/5.jpg');
UPDATE public.work_sessions SET status = 'completed' WHERE session_date = '2026-08-26';
SELECT public.derive_work_sessions_due(40) AS r4 \gset
SELECT pg_temp.ok((:'r4'::jsonb ->> 'vehicles_due')::int = 1, 'a grown derived day makes the vehicle due');
SELECT pg_temp.ok((SELECT image_count = 3 AND duration_minutes = 70 FROM public.work_sessions WHERE session_date = '2026-10-28'),
  'the relay day refreshed: 3 frames over 70 minutes');
SELECT pg_temp.ok((SELECT image_count = 1 FROM public.work_sessions WHERE session_date = '2026-08-26'),
  'a completed day is never refreshed');
SELECT pg_temp.ok((SELECT count(*) = 0 FROM public.vehicle_images WHERE work_session_id IS NOT NULL),
  'the writer makes no in-place write to vehicle_images');

-- Listing: a stale URL-less upcoming row on each of two platforms and the active lot; one seller reply.
INSERT INTO public.vehicle_events VALUES
  ('e0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', 'bat', NULL, 'upcoming',
   now() - interval '30 days', NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, now() - interval '30 days'),
  ('e0000000-0000-0000-0000-000000000002', 'f0000000-0000-0000-0000-000000000001', 'bat', 'https://bringatrailer.com/listing/x', 'active',
   NULL, now() + interval '3 days', 28000, NULL, 5, 50, NULL, NULL, NULL, now()),
  ('e0000000-0000-0000-0000-000000000003', 'f0000000-0000-0000-0000-000000000001', 'carsandbids', NULL, 'upcoming',
   now() - interval '20 days', NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, now() - interval '20 days');
INSERT INTO public.auction_events VALUES ('a0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', 'live', now() + interval '3 days');
INSERT INTO public.auction_comments(auction_event_id, is_seller, author_username, posted_at, comment_text) VALUES
  -- one reply to pontvtt after both questions: answers one of them, not two
  ('a0000000-0000-0000-0000-000000000001', true, 'SellerOne', '2026-12-02T22:49:00Z', '@pontvtt Plenty! 65 documents.'),
  ('a0000000-0000-0000-0000-000000000001', false, 'Skunk', '2026-12-04T14:00:00Z', 'Gaps?');
INSERT INTO public.work_orders(vehicle_id, status) VALUES ('f0000000-0000-0000-0000-000000000001', 'completed');

SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', false);
SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000001') AS own \gset
RESET ROLE;
SELECT pg_temp.ok(:'own'::jsonb ->> 'state' = 'live_listing', 'owner: state is live_listing');
SELECT pg_temp.ok(jsonb_array_length(:'own'::jsonb -> 'listings') = 1
  AND :'own'::jsonb #>> '{listings,0,status}' = 'active' AND (:'own'::jsonb #>> '{listings,0,high_bid}')::numeric = 28000,
  'owner: the active lot with its bid; stale URL-less upcoming rows dropped');
SELECT pg_temp.ok((:'own'::jsonb #>> '{questions,total}')::int = 4 AND (:'own'::jsonb #>> '{questions,answered}')::int = 1,
  'owner: 4 questions asked of the seller (one @-addressed elsewhere is not), 1 answered one-to-one');
SELECT pg_temp.ok((SELECT array_agg(e->>'comment_id' ORDER BY e->>'comment_id') FROM jsonb_array_elements(:'own'::jsonb #> '{questions,open}') e)
  = ARRAY['c1', 'c3', 'c5'], 'owner: open are pontvtt''s earlier question, Skunk''s, and the one @-addressed to the seller');
SELECT pg_temp.ok(jsonb_array_length(:'own'::jsonb -> 'work_days') = 2 AND (:'own'::jsonb ->> 'work_day_total')::int = 2
  AND :'own'::jsonb #>> '{work_days,0,date}' = '2026-10-28' AND jsonb_array_length(:'own'::jsonb #> '{work_days,0,covers}') = 3,
  'owner: two work days newest first with covers; the gallery-only legacy day hidden');
SELECT pg_temp.ok((:'own'::jsonb #>> '{clocks,newest_capture_at}')::timestamptz = '2026-10-28T16:10:00Z',
  'owner: newest capture is the newest frame''s camera time');
SELECT pg_temp.ok((:'own'::jsonb #>> '{work_orders,open}')::int = 0 AND (:'own'::jsonb #>> '{work_orders,total}')::int = 1,
  'owner: work-order counts');

SET ROLE anon;
SELECT set_config('request.jwt.claims', '', false);
SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000001') AS anon_read \gset
RESET ROLE;
SELECT pg_temp.ok(jsonb_typeof(:'anon_read'::jsonb -> 'work_days') = 'null' AND jsonb_typeof(:'anon_read'::jsonb -> 'questions') = 'null'
  AND jsonb_typeof(:'anon_read'::jsonb #> '{clocks,newest_capture_at}') = 'null'
  AND jsonb_array_length(:'anon_read'::jsonb -> 'listings') = 1, 'anon: the listing only; no work days, questions or capture clock');

SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}', false);
SELECT pg_temp.state_of($$SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000002')$$) AS stranger \gset
SELECT pg_temp.state_of($$SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000003')$$) AS deleted \gset
SELECT pg_temp.state_of($$SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001')$$) AS w1 \gset
SELECT pg_temp.state_of($$SELECT public.derive_work_sessions_due()$$) AS w2 \gset
RESET ROLE;
SELECT pg_temp.ok(:'stranger' = '42501', 'a stranger on a private car is refused');
SELECT pg_temp.ok(:'deleted' = 'P0002', 'a deleted car is unavailable');
SELECT pg_temp.ok(:'w1' = '42501' AND :'w2' = '42501', 'authenticated cannot run the writers');
SET ROLE anon;
SELECT pg_temp.state_of($$SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001')$$) AS w3 \gset
RESET ROLE;
SELECT pg_temp.ok(:'w3' = '42501', 'anon cannot run the writer');

\ir ../migrations/20261204201500_vehicle_work_now.sql
SELECT pg_temp.ok((SELECT count(*) = 9 FROM public.work_session_capture_sources), 're-applying the migration is a no-op on the rule rows');
\echo 'test_vehicle_work_now: all assertions passed'
