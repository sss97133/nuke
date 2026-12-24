-- PG17, empty disposable dm_refinement_* database only. Proves 20261224230000_garage_cold_reads.sql:
-- owner corrections, reaction state and the timeline event filter give an owner, a stranger, the service role and a caller with
-- no session what they gave before; grants, owners and security modes stay; the event filter now inlines; the reaction read's
-- date bound reaches an index; a second run changes nothing; an unknown body is refused; the undo restores bodies and settings.
-- Run: scripts/ci/run-db-contracts.sh test_garage_cold_reads.sql
-- ALLOW_RAW_TESTIMONY_WRITE: invented rows in an empty disposable PG17 database, never production.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' THEN RAISE EXCEPTION 'disposable database only'; END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE SCHEMA auth; CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA public, auth, viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
  $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;

-- Only the columns the four functions read.
CREATE TYPE public.vision_gate_status AS ENUM ('approved', 'rejected');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, structured_data jsonb, observed_at timestamptz,
  submitted_by_user_id uuid, subject_type text, subject_id uuid, extraction_method text, is_superseded boolean, content_text text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, user_id uuid, image_url text,
  vision_gate_status public.vision_gate_status, is_superseded boolean, is_duplicate boolean, is_document boolean,
  image_vehicle_match_status text, taken_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.timeline_events (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, user_id uuid, event_type text, source text,
  data_source text, metadata jsonb, merged_from_vehicle_id uuid REFERENCES public.vehicles, event_date date, created_at timestamptz);
CREATE INDEX ON public.timeline_events (user_id);
CREATE INDEX ON public.timeline_events (event_date);
CREATE VIEW public.vehicle_timeline_events AS SELECT id, user_id, event_type, event_date FROM public.timeline_events;
CREATE TABLE public.work_sessions (user_id uuid, session_date date);
CREATE TABLE public.reaction_state_rule (state text, rank smallint, min_active_days_7 smallint, max_days_since_active int);
INSERT INTO public.reaction_state_rule VALUES ('goated', 1, 5, 1), ('active', 2, 0, 7), ('dormant', 3, 0, 30), ('chopped', 4, 0, NULL);
CREATE FUNCTION viewer_text.observation_text(uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS
  $$ SELECT content_text FROM public.vehicle_observations WHERE id = $1 $$;
\ir helpers/garage_cold_reads_live_20261224.sql

-- Row security, so a stranger's empty answer is not only the function's own test.
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY o ON public.vehicle_observations USING (submitted_by_user_id = auth.uid() OR auth.role() = 'service_role');
CREATE POLICY i ON public.vehicle_images USING (user_id = auth.uid() OR auth.role() = 'service_role');
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;

-- u(1) owns records, u(2) worked 20 days ago, u(3) has none.
CREATE FUNCTION public.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles VALUES (public.u(11)), (public.u(12));
-- Twelve images; 2 to 9 each break one part of the cover rule, 1, 10, 11 and 12 are good.
INSERT INTO public.vehicle_images
SELECT public.u(100 + n), public.u(CASE WHEN n = 2 THEN 12 ELSE 11 END), public.u(CASE WHEN n = 3 THEN 2 ELSE 1 END), 'img' || n,
  CASE n WHEN 4 THEN 'rejected' WHEN 11 THEN NULL ELSE 'approved' END::public.vision_gate_status, n = 5, n = 6, n = 7,
  CASE n WHEN 8 THEN 'mismatch' WHEN 9 THEN 'unrelated' WHEN 12 THEN NULL ELSE 'match' END,
  CASE WHEN n IN (1, 2, 10) THEN now() - n * interval '1 day' END, now() - interval '200 days'
FROM generate_series(1, 12) n;
-- One correction per image, then: no image, a missing image, no vehicle, superseded, another method, another subject, another person.
INSERT INTO public.vehicle_observations
SELECT public.u(200 + n), public.u(11), jsonb_build_object('correction', jsonb_build_object('n', n), 'image_id', public.u(100 + n)),
  now(), public.u(1), 'user', public.u(1), 'garage_owner_correction_v1', CASE WHEN n % 2 = 0 THEN false END, 'said ' || n
FROM generate_series(1, 12) n
UNION ALL SELECT public.u(220 + n), CASE WHEN n <> 3 THEN public.u(11) END,
  CASE n WHEN 1 THEN '{"correction": 1}' WHEN 2 THEN jsonb_build_object('image_id', public.u(999)) ELSE jsonb_build_object('image_id', public.u(101)) END,
  now(), public.u(CASE WHEN n = 7 THEN 2 ELSE 1 END), CASE WHEN n = 6 THEN 'vehicle' ELSE 'user' END, public.u(CASE WHEN n = 7 THEN 2 ELSE 1 END),
  CASE WHEN n = 5 THEN 'other' ELSE 'garage_owner_correction_v1' END, n = 4, 'extra ' || n
FROM generate_series(1, 7) n;
-- Every rule of the event filter, on both sides of it.
INSERT INTO public.timeline_events (user_id, event_type, source, data_source, metadata, merged_from_vehicle_id, event_date, created_at)
SELECT public.u(1), t, s, ds, m::jsonb, mf, d, c
FROM unnest(ARRAY[NULL, 'repair', 'photo_session', 'auction_sold']) t, unnest(ARRAY[NULL, 'user', 'VIN_Backfill']) s,
  unnest(ARRAY[NULL, 'owner_request']) ds,
  unnest(ARRAY[NULL, '{}', '{"added_by":"owner_request"}', '{"source":"profile_fix"}', '{"entry_type":"profile_creation"}', '{"upload_date":null}',
    '{"discovery":true}', '{"backfilled":"true"}', '{"start_date":"2026-01-01"}', '{"end_date":""}']) m,
  unnest(ARRAY[NULL, public.u(11)]) mf,
  unnest(ARRAY[NULL, date '1949-12-31', date '1950-01-01', current_date - 400, current_date - 31, current_date - 30, current_date, current_date + 1]) d,
  unnest(ARRAY[NULL, now()]) c;
-- Other people's events, so the planner has a reason to use both indexes.
INSERT INTO public.timeline_events (user_id, event_date) SELECT public.u(50 + n % 200), current_date - n % 3000 FROM generate_series(1, 60000) n;
INSERT INTO public.work_sessions VALUES (public.u(1), current_date - 4), (public.u(1), current_date - 60), (public.u(2), current_date - 20);
ANALYZE;

CREATE TABLE public.t_seen (stage text, who text, answer jsonb);
CREATE TABLE public.t_shape (stage text, shape jsonb);
GRANT ALL ON public.t_seen TO authenticated, service_role;
CREATE FUNCTION public.t_ask(p_stage text, p_who text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.t_seen SELECT p_stage, p_who, jsonb_build_object(
    'identified', (SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM public.get_my_garage_owner_corrections(public.u(1)) c),
    'unresolved', (SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM public.get_my_garage_owner_corrections(public.u(1), true) c),
    'own', (SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM public.get_my_garage_owner_corrections(p_include_unresolved => true) c),
    'reaction', public.get_my_reaction_state()) $$;
CREATE FUNCTION public.t_record(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('owner', 1, 'authenticated'), ('stranger', 2, 'authenticated'), ('newcomer', 3, 'authenticated'),
      ('service', NULL, 'service_role'), ('no session', NULL, 'authenticated')) x(who, n, role) LOOP
    PERFORM set_config('request.jwt.claims', CASE WHEN r.who = 'no session' THEN ''
      ELSE jsonb_build_object('sub', public.u(r.n), 'role', r.role)::text END, true);
    EXECUTE format('SET LOCAL ROLE %I', r.role);
    PERFORM public.t_ask(p_stage, r.who);
    RESET ROLE;
  END LOOP;
  INSERT INTO public.t_seen SELECT p_stage, 'filter', jsonb_agg(jsonb_build_array(id,
      public.timeline_event_is_genuine_activity(event_type, source, data_source, metadata, merged_from_vehicle_id, event_date),
      public.timeline_event_is_genuine_activity(event_type, source, data_source, metadata, merged_from_vehicle_id, event_date, created_at)) ORDER BY id)
    FROM public.timeline_events WHERE user_id = public.u(1);
  INSERT INTO public.t_shape SELECT p_stage, jsonb_object_agg(p.oid::regprocedure::text, jsonb_build_object('md5', md5(prosrc), 'config', proconfig,
      'rest', jsonb_build_array(prosecdef, provolatile, proowner, proacl::text, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid)),
      'comment', obj_description(p.oid, 'pg_proc')))
    FROM pg_proc p WHERE proname IN ('get_my_garage_owner_corrections', 'get_my_reaction_state', 'timeline_event_is_genuine_activity');
END $$;
CREATE FUNCTION public.t_plan(q text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE l text; o text := '';
BEGIN FOR l IN EXECUTE 'EXPLAIN (VERBOSE, COSTS OFF) ' || q LOOP o := o || l || E'\n'; END LOOP; RETURN o; END $$;
CREATE FUNCTION public.t_filter_is_called() RETURNS boolean LANGUAGE sql AS $$
  SELECT public.t_plan('SELECT id FROM public.timeline_events WHERE public.timeline_event_is_genuine_activity(event_type, source, data_source,
    metadata, merged_from_vehicle_id, event_date, created_at)') LIKE '%timeline_event_is_genuine_activity%' $$;

SELECT public.t_record('before');
DO $$ BEGIN IF NOT public.t_filter_is_called() THEN RAISE EXCEPTION 'the live filter was expected not to inline'; END IF; END $$;
\ir ../migrations/20261224230000_garage_cold_reads.sql
SELECT public.t_record('after');
DO $$ BEGIN IF public.t_filter_is_called() THEN RAISE EXCEPTION 'the filter still does not inline'; END IF; END $$;
\ir ../migrations/20261224230000_garage_cold_reads.sql
SELECT public.t_record('replay');

DO $$
DECLARE a jsonb; b jsonb; k text; n int; v text;
BEGIN
  SELECT string_agg(y.stage || ' ' || who, ', ') INTO v FROM public.t_seen x JOIN public.t_seen y USING (who)
    WHERE x.stage = 'before' AND x.answer IS DISTINCT FROM y.answer;
  IF v IS NOT NULL THEN RAISE EXCEPTION 'an answer changed: %', v; END IF;

  -- The fixture is not vacuous.
  SELECT answer INTO a FROM public.t_seen WHERE stage = 'after' AND who = 'owner';
  SELECT count(*) INTO n FROM jsonb_array_elements(a -> 'unresolved') e WHERE e ->> 'cover_image_url' IS NOT NULL;
  IF jsonb_array_length(a -> 'identified') <> 14 OR jsonb_array_length(a -> 'unresolved') <> 15 OR n <> 4
     OR a #>> '{reaction,days_since_active}' <> '0' THEN RAISE EXCEPTION 'owner fixture: % covers, %', n, a; END IF;
  SELECT answer INTO a FROM public.t_seen WHERE stage = 'after' AND who = 'stranger';
  IF a -> 'identified' <> 'null' OR a #>> '{reaction,state}' <> 'dormant' THEN RAISE EXCEPTION 'stranger: %', a; END IF;
  SELECT answer INTO a FROM public.t_seen WHERE stage = 'after' AND who = 'service';
  IF jsonb_array_length(a -> 'unresolved') <> 15 THEN RAISE EXCEPTION 'service: %', a; END IF;
  SELECT count(DISTINCT e -> 1) + count(DISTINCT e -> 2) INTO n
    FROM public.t_seen, jsonb_array_elements(answer) e WHERE stage = 'after' AND who = 'filter';
  IF n <> 4 THEN RAISE EXCEPTION 'the filter fixture does not reach both answers of both forms'; END IF;

  SELECT shape INTO b FROM public.t_shape WHERE stage = 'before';
  SELECT shape INTO a FROM public.t_shape WHERE stage = 'after';
  IF a IS DISTINCT FROM (SELECT shape FROM public.t_shape WHERE stage = 'replay') THEN RAISE EXCEPTION 'a replay changed something'; END IF;
  FOR k IN SELECT jsonb_object_keys(b) LOOP
    IF a -> k -> 'rest' IS DISTINCT FROM b -> k -> 'rest' THEN RAISE EXCEPTION '%: grants, owner, mode or signature changed', k; END IF;
    IF k LIKE 'timeline%' THEN
      IF a -> k -> 'md5' <> b -> k -> 'md5' OR a -> k -> 'config' <> 'null' THEN RAISE EXCEPTION '%: %', k, a -> k; END IF;
    ELSIF a -> k -> 'md5' = b -> k -> 'md5' OR a -> k -> 'config' <> b -> k -> 'config' OR a -> k -> 'comment' <> b -> k -> 'comment' THEN
      RAISE EXCEPTION '%: %', k, a -> k;
    END IF;
  END LOOP;
END $$;

-- The date bound of the reaction read reaches the event_date index.
DO $$
DECLARE body text; p text;
BEGIN
  SELECT prosrc INTO body FROM pg_proc WHERE oid = 'public.get_my_reaction_state()'::regprocedure;
  p := public.t_plan(body);
  IF p !~ 'Index Cond: \(\(timeline_events\.event_date >= ' THEN RAISE EXCEPTION 'no index condition on event_date: %', p; END IF;
END $$;

\ir revert_20261224230000_garage_cold_reads.sql
\ir revert_20261224230000_garage_cold_reads.sql
SELECT public.t_record('undone');
DO $$ BEGIN
  IF (SELECT shape FROM public.t_shape WHERE stage = 'undone') IS DISTINCT FROM (SELECT shape FROM public.t_shape WHERE stage = 'before') THEN
    RAISE EXCEPTION 'the undo did not restore the functions';
  END IF;
END $$;

-- An unknown body is refused and nothing is changed. The errors printed here are expected.
CREATE OR REPLACE FUNCTION public.get_my_reaction_state() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS
  $$ SELECT NULL::jsonb $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224230000_garage_cold_reads.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF (SELECT proconfig FROM pg_proc WHERE oid = 'public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date)'::regprocedure) IS NULL
     OR (SELECT md5(prosrc) FROM pg_proc WHERE proname = 'get_my_garage_owner_corrections') <> '6e4eb2fe9d982a07ca2802a6bea96841' THEN
    RAISE EXCEPTION 'a refused run changed something';
  END IF;
END $$;
\echo 'garage cold reads: pass'
