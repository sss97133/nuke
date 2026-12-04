-- Disposable PG17 only. Synthetic rows on live's column shapes (read 2026-12-04). Proves 20261204201500_vehicle_work_now.sql:
-- derive_work_sessions makes one work day per vehicle and UTC capture day from capture-class frames with camera time only
-- (an auction-gallery import never makes a day), works on a car whose owner_id is null (the day's uploader is the user),
-- is idempotent, refreshes its own unconfirmed row when the day grows and never touches a confirmed one;
-- derive_work_sessions_recent finds the vehicle from the uploader's recent frames; vehicle_work_now_read returns the live
-- listing (active before a stale upcoming), the rep's open questions (answered = a later seller comment that @-mentions
-- the asker), work days with covers and a state word to the owner, listings only to anon, refuses a stranger on a
-- private car and a deleted car; anon and authenticated cannot execute the writers.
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
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, user_id uuid, source text,
  taken_at timestamptz, created_at timestamptz DEFAULT now(), is_superseded boolean DEFAULT false,
  image_vehicle_match_status text, is_sensitive boolean DEFAULT false, thumbnail_url text, medium_url text, image_url text,
  work_session_id uuid);
CREATE TABLE public.work_sessions(id uuid PRIMARY KEY, user_id uuid NOT NULL, vehicle_id uuid NOT NULL, session_date date,
  start_time timestamptz, end_time timestamptz, duration_minutes int, image_count int, status text, session_type text,
  title text, work_description text, owner_confirmed_at timestamptz, metadata jsonb,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX ON public.work_sessions(vehicle_id, start_time);
CREATE TABLE public.vehicle_events(id uuid PRIMARY KEY, vehicle_id uuid, source_platform text, source_url text,
  event_status text, started_at timestamptz, ended_at timestamptz, current_price numeric, high_bid numeric, bid_count int,
  comment_count int, watcher_count int, view_count int, duplicate_of_event_id uuid, updated_at timestamptz);
CREATE TABLE public.auction_events(id uuid PRIMARY KEY, vehicle_id uuid, outcome text, auction_end_date timestamptz);
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid, is_seller boolean,
  posted_at timestamptz, comment_text text);
CREATE TABLE public.work_orders(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, status text,
  updated_at timestamptz DEFAULT now());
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
    jsonb_build_object('comment_id', 'c1', 'author', 'pontvtt', 'posted_at', '2026-12-01T17:00:00Z', 'question', 'Docs?',
      'comment_url', 'https://example.invalid/c1', 'draft', 'Yes', 'confidence', 'needs_owner'),
    jsonb_build_object('comment_id', 'c2', 'author', 'Skunk', 'posted_at', '2026-12-04T14:00:00Z', 'question', 'Gaps?',
      'comment_url', 'https://example.invalid/c2', 'draft', NULL, 'confidence', 'needs_owner')));
END $$;
GRANT EXECUTE ON FUNCTION public.lot_comment_answer_drafts_v1(uuid, int) TO anon, authenticated;

\ir ../migrations/20261204201500_vehicle_work_now.sql

CREATE FUNCTION pg_temp.ok(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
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
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', now() - interval '2 hours 10 minutes', now(), 'https://img.invalid/1.jpg'),
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', now() - interval '2 hours', now(), 'https://img.invalid/2.jpg'),
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'iphoto', now() - interval '3 days', now(), 'https://img.invalid/3.jpg'),
  -- auction gallery: no camera time, and one with a time; neither makes a day
  ('f0000000-0000-0000-0000-000000000001', NULL, 'bat_import', NULL, now() - interval '1 day', 'https://img.invalid/g1.jpg'),
  ('f0000000-0000-0000-0000-000000000001', NULL, 'bat_import', now() - interval '5 days', now() - interval '1 day', 'https://img.invalid/g2.jpg'),
  -- a capture frame judged unrelated to the car
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', now() - interval '9 days', now(), NULL);
UPDATE public.vehicle_images SET image_vehicle_match_status = 'unrelated' WHERE thumbnail_url IS NULL;

SELECT pg_temp.ok((SELECT count(*) = 0 FROM public.work_sessions), 'no sessions before the writer runs');
SELECT public.derive_work_sessions_recent(interval '6 hours', 40) AS r1 \gset
SELECT pg_temp.ok((:'r1'::jsonb ->> 'vehicles')::int = 1, 'driver finds the one vehicle with recent capture frames');
SELECT pg_temp.ok((SELECT count(*) = 2 FROM public.work_sessions WHERE vehicle_id = 'f0000000-0000-0000-0000-000000000001'),
  'two work days: today''s capture and the iphoto day; no day from bat_import or the unrelated frame');
SELECT pg_temp.ok((SELECT bool_and(user_id = '00000000-0000-0000-0000-0000000000a1' AND session_type = 'capture_derived')
  FROM public.work_sessions), 'owner_id null: the day''s uploader is the session user');
SELECT pg_temp.ok((SELECT image_count = 2 AND duration_minutes = 10 FROM public.work_sessions
  WHERE session_date = (now() - interval '2 hours')::date AND image_count >= 2), 'today''s day carries 2 frames over 10 minutes');
SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001') AS r2 \gset
SELECT pg_temp.ok((:'r2'::jsonb ->> 'sessions_created')::int = 0 AND (:'r2'::jsonb ->> 'sessions_refreshed')::int = 0,
  're-running changes nothing');
INSERT INTO public.vehicle_images(vehicle_id, user_id, source, taken_at, thumbnail_url) VALUES
  ('f0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'capture_relay_ios', now() - interval '1 hour', 'https://img.invalid/4.jpg');
UPDATE public.work_sessions SET owner_confirmed_at = now(), image_count = 99 WHERE session_date = (now() - interval '3 days')::date;
SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001') AS r3 \gset
SELECT pg_temp.ok((:'r3'::jsonb ->> 'sessions_refreshed')::int = 1, 'a growing day refreshes its own row');
SELECT pg_temp.ok((SELECT image_count = 3 AND duration_minutes = 70 FROM public.work_sessions
  WHERE session_date = (now() - interval '1 hour')::date AND session_type = 'capture_derived' AND owner_confirmed_at IS NULL),
  'today''s day now 3 frames over 70 minutes');
SELECT pg_temp.ok((SELECT image_count = 99 FROM public.work_sessions WHERE owner_confirmed_at IS NOT NULL),
  'a confirmed day is never refreshed');
SELECT pg_temp.ok((SELECT count(*) = 0 FROM public.vehicle_images WHERE work_session_id IS NOT NULL),
  'the writer makes no in-place write to vehicle_images');

-- Listing: a stale upcoming row and the active lot, plus questions and a seller reply to one asker.
INSERT INTO public.vehicle_events VALUES
  ('e0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', 'bat', NULL, 'upcoming',
   now() - interval '30 days', NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, now() - interval '30 days'),
  ('e0000000-0000-0000-0000-000000000002', 'f0000000-0000-0000-0000-000000000001', 'bat', 'https://bringatrailer.com/listing/x', 'active',
   NULL, now() + interval '3 days', 28000, NULL, 5, 50, NULL, NULL, NULL, now());
INSERT INTO public.auction_events VALUES ('a0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', 'live', now() + interval '3 days');
INSERT INTO public.auction_comments(auction_event_id, is_seller, posted_at, comment_text) VALUES
  ('a0000000-0000-0000-0000-000000000001', true, '2026-12-02T22:49:00Z', '@pontvtt Plenty! 65 documents.'),
  ('a0000000-0000-0000-0000-000000000001', false, '2026-12-04T14:00:00Z', 'Gaps?');
INSERT INTO public.work_orders(vehicle_id, status) VALUES ('f0000000-0000-0000-0000-000000000001', 'completed');

SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', false);
SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000001') AS own \gset
RESET ROLE;
SELECT pg_temp.ok(:'own'::jsonb ->> 'state' = 'live_listing', 'owner: state is live_listing');
SELECT pg_temp.ok(jsonb_array_length(:'own'::jsonb -> 'listings') = 1
  AND :'own'::jsonb #>> '{listings,0,status}' = 'active' AND (:'own'::jsonb #>> '{listings,0,high_bid}')::numeric = 28000,
  'owner: one listing per platform, the active lot with its bid');
SELECT pg_temp.ok((:'own'::jsonb #>> '{questions,total}')::int = 2 AND (:'own'::jsonb #>> '{questions,answered}')::int = 1
  AND :'own'::jsonb #>> '{questions,open,0,author}' = 'Skunk', 'owner: 2 questions, 1 answered, the open one is Skunk''s');
SELECT pg_temp.ok(jsonb_array_length(:'own'::jsonb -> 'work_days') = 2 AND (:'own'::jsonb ->> 'work_day_total')::int = 2
  AND jsonb_array_length(:'own'::jsonb #> '{work_days,0,covers}') = 3, 'owner: two work days, newest first with 3 covers');
SELECT pg_temp.ok((:'own'::jsonb #>> '{work_orders,open}')::int = 0 AND (:'own'::jsonb #>> '{work_orders,total}')::int = 1,
  'owner: work-order counts');

SET ROLE anon;
SELECT set_config('request.jwt.claims', '', false);
SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000001') AS anon_read \gset
RESET ROLE;
SELECT pg_temp.ok(jsonb_typeof(:'anon_read'::jsonb -> 'work_days') = 'null' AND jsonb_typeof(:'anon_read'::jsonb -> 'questions') = 'null'
  AND jsonb_array_length(:'anon_read'::jsonb -> 'listings') = 1, 'anon: the listing only; no work days, no questions');

SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}', false);
SELECT pg_temp.state_of($$SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000002')$$) AS stranger \gset
SELECT pg_temp.state_of($$SELECT public.vehicle_work_now_read('f0000000-0000-0000-0000-000000000003')$$) AS deleted \gset
SELECT pg_temp.state_of($$SELECT public.derive_work_sessions('f0000000-0000-0000-0000-000000000001')$$) AS w1 \gset
SELECT pg_temp.state_of($$SELECT public.derive_work_sessions_recent()$$) AS w2 \gset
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
