-- PG17, empty disposable dm_refinement_* database only. Proves 20261224234000_garage_photo_branch.sql:
-- get_user_garage gives the owner, other accounts, a stranger, the service role and a caller with no session the rows and order it gave
-- before; so does its source list, which carries the newest photo time the final answer does not show; settings, owner and grants stay;
-- the car list can be read from the covering index alone; a replay changes nothing; an unknown body is refused; the undo restores it.
-- Run: scripts/ci/run-db-contracts.sh test_garage_photo_branch.sql
-- ALLOW_RAW_TESTIMONY_WRITE: invented rows in an empty disposable PG17 database, never production.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' THEN RAISE EXCEPTION 'disposable database only'; END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
  $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;

-- Only the columns the function reads.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, user_id uuid, year integer, make text, model text, trim text, primary_image_url text,
  purchase_price numeric, image_count integer, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles, image_url text, source text,
  ai_processing_status text, created_at timestamptz, taken_at timestamptz, is_superseded boolean, vision_gate_status text);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, role text, revoked_at timestamptz, is_active boolean);
CREATE TABLE public.ownership_verifications (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, status text);
CREATE TABLE public.vehicle_ownerships (vehicle_id uuid REFERENCES public.vehicles, owner_profile_id uuid, is_current boolean);
CREATE TABLE public.discovered_vehicles (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, is_active boolean, relationship_type text);
CREATE TABLE public.work_sessions (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, session_date date);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, status text);
CREATE TABLE public.vehicle_class_price (vehicle_id uuid REFERENCES public.vehicles, value numeric, status text);
CREATE TABLE public.vehicle_activity (vehicle_id uuid REFERENCES public.vehicles, last_activity_at timestamptz);
CREATE INDEX idx_vehicle_images_user_sync ON public.vehicle_images (user_id) INCLUDE (source, ai_processing_status, vehicle_id, created_at, taken_at);
CREATE INDEX idx_vehicle_images_created_at ON public.vehicle_images (vehicle_id, created_at DESC);
-- A stand-in: a hidden photo is a rejected one. What the real gate admits is its own contract.
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS
  $$ SELECT coalesce(($1).vision_gate_status, 'approved') <> 'rejected' $$;
\ir helpers/garage_photo_branch_live_20261224.sql

-- u(1) owns records, u(2) has recent photos and none is filed, u(3) has none, u(4) photographed u(1)'s car, u(5) is a stranger.
CREATE FUNCTION public.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, year, make, purchase_price, is_public, deleted_at, merged_into_vehicle_id)
SELECT public.u(100 + n), 1960 + n, 'car ' || n, 1000 * n, n <> 9, CASE WHEN n = 6 THEN now() END, CASE n WHEN 7 THEN public.u(108) WHEN 14 THEN public.u(107) END
FROM generate_series(1, 16) n;
INSERT INTO public.vehicles (id, is_public) SELECT public.u(5000 + n), true FROM generate_series(0, 899) n; -- the cars in other people's photos
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url, created_at, is_superseded, vision_gate_status)
SELECT public.u(who), public.u(100 + car), 'img ' || car || ' ' || days, now() - days * interval '1 day', sup, gate
FROM (VALUES
  (1, 1, 3, false, NULL), (1, 1, 3, false, NULL), (1, 1, 9, false, NULL), -- two photos share the newest time
  (1, 2, 4, true, NULL), (1, 2, 90, false, NULL),                         -- the recent one is superseded, the valid one is old
  (1, 3, 61, false, NULL),                                                -- only an old photo
  (4, 4, 2, false, NULL), (1, 4, 100, false, NULL),                       -- the recent photo is someone else's
  (1, 5, 1, true, NULL), (1, 5, 8, NULL, NULL), (4, 5, 2, false, NULL),   -- newest superseded, then someone else's, then a valid one
  (1, 6, 5, false, NULL),                                                 -- deleted vehicle
  (1, 7, 6, false, NULL), (1, 8, 7, false, NULL), (1, 14, 2, false, NULL), -- merged into 8, by one and by two hops
  (1, 9, 5, false, NULL),                                                 -- private vehicle
  (1, 10, 5, false, 'rejected'),                                          -- owned by permission, its only photo hidden
  (1, 11, 5, false, 'rejected'),                                          -- a hidden photo still documents the car
  (1, 15, -1, false, NULL)                                                -- a clock ahead of the server
) x(who, car, days, sup, gate);
-- A photo older than the foreign key whose vehicle is gone: production's key is NOT VALID, so such a row can exist.
ALTER TABLE public.vehicle_images DROP CONSTRAINT vehicle_images_vehicle_id_fkey;
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url, created_at, is_superseded) VALUES (public.u(1), public.u(199), 'img 99 5', now() - interval '5 days', false);
ALTER TABLE public.vehicle_images ADD CONSTRAINT vehicle_images_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE RESTRICT NOT VALID;
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url, created_at)
SELECT public.u(who), NULL, 'loose', now() - n * interval '1 hour' FROM generate_series(1, 300) n, unnest(ARRAY[1, 2]) who;
-- Other people's photos, so the planner has the reason it has in production to start from the account.
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url, created_at)
SELECT public.u(1000 + n % 200), public.u(5000 + n % 900), 'other', now() - n % 700 * interval '1 day' FROM generate_series(1, 30000) n;
-- 12 and 13 sit on the 60-day line and just past it; t_record moves them there in its own transaction.
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url) VALUES (public.u(1), public.u(112), 'edge'), (public.u(1), public.u(113), 'past edge');
INSERT INTO public.vehicle_user_permissions VALUES (public.u(110), public.u(1), 'owner', NULL, true), (public.u(109), public.u(1), 'consigned', NULL, true);
INSERT INTO public.vehicle_contributors VALUES (public.u(102), public.u(1), 'active'), (public.u(111), public.u(1), 'active');
INSERT INTO public.work_sessions VALUES (public.u(116), public.u(1), current_date - 5), (public.u(101), public.u(1), current_date - 1);
INSERT INTO public.vehicle_class_price VALUES (public.u(101), 5000, 'priced'), (public.u(110), 7000, 'priced');
INSERT INTO public.vehicle_activity SELECT public.u(100 + n), now() - n * interval '1 day' FROM unnest(ARRAY[1, 5, 8, 9]) n;
ANALYZE;

CREATE TABLE public.t_seen (stage text, who text, answer jsonb, sources jsonb);
CREATE TABLE public.t_shape (stage text, md5 text, rest jsonb);
GRANT ALL ON public.t_seen TO authenticated, service_role;
-- The function's own source list, with the photo time that the final answer drops. NULL when the body no longer has that shape.
CREATE FUNCTION public.t_sources_sql() RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(substring(prosrc FROM '(WITH viewer AS .*)  -- follow merged_into_vehicle_id'), E' \n,') || ' ' FROM pg_proc
    WHERE oid = 'public.get_user_garage(uuid)'::regprocedure $$;
CREATE FUNCTION public.t_record(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; v_sources jsonb;
BEGIN
  UPDATE public.vehicle_images SET created_at = now() - interval '60 days' - CASE image_url WHEN 'edge' THEN interval '0' ELSE interval '1 microsecond' END
    WHERE image_url IN ('edge', 'past edge');
  FOR r IN SELECT * FROM (VALUES ('owner', 1, 1, 'authenticated'), ('nothing filed', 2, 2, 'authenticated'), ('no photos', 3, 3, 'authenticated'),
      ('helper', 4, 4, 'authenticated'), ('stranger', 5, 1, 'authenticated'), ('service', NULL, 1, 'service_role'),
      ('no session', NULL, 1, 'authenticated')) x(who, n, asked, role) LOOP
    PERFORM set_config('request.jwt.claims', CASE WHEN r.who = 'no session' THEN ''
      ELSE jsonb_build_object('sub', public.u(r.n), 'role', r.role)::text END, true);
    EXECUTE 'SELECT jsonb_agg(jsonb_build_array(vehicle_id, prec, now() - act) ORDER BY vehicle_id, prec, act) FROM ('
      || replace(public.t_sources_sql(), 'p_user_id', '$1') || 'SELECT * FROM src) s' INTO v_sources USING public.u(r.asked);
    EXECUTE format('SET LOCAL ROLE %I', r.role);
    INSERT INTO public.t_seen SELECT p_stage, r.who, (SELECT jsonb_agg(to_jsonb(g) - 'ordinality' ORDER BY g.ordinality)
      FROM public.get_user_garage(public.u(r.asked)) WITH ORDINALITY g), v_sources;
    RESET ROLE;
  END LOOP;
  -- Photo times are recorded as ages; a stage runs in its own transaction, so round away the seconds between stages.
  UPDATE public.t_seen SET sources = (SELECT jsonb_agg(jsonb_build_array(e -> 0, e -> 1, round(extract(epoch FROM (e ->> 2)::interval) / 3600)) ORDER BY o)
    FROM jsonb_array_elements(sources) WITH ORDINALITY x(e, o)) WHERE stage = p_stage;
  INSERT INTO public.t_shape SELECT p_stage, md5(prosrc), jsonb_build_array(prolang, provolatile, prosecdef, proisstrict, proparallel, procost, prorows,
      proconfig, proowner, proacl::text, pg_get_function_result(oid), pg_get_function_arguments(oid), obj_description(oid, 'pg_proc'))
    FROM pg_proc WHERE oid = 'public.get_user_garage(uuid)'::regprocedure;
END $$;
CREATE FUNCTION public.t_plan(q text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE l text; o text := '';
BEGIN FOR l IN EXECUTE 'EXPLAIN (COSTS OFF) ' || q LOOP o := o || l || E'\n'; END LOOP; RETURN o; END $$;

SELECT public.t_record('before');
\ir ../migrations/20261224234000_garage_photo_branch.sql
SELECT public.t_record('after');
\ir ../migrations/20261224234000_garage_photo_branch.sql
SELECT public.t_record('replay');

DO $$
DECLARE a jsonb; v text;
BEGIN
  SELECT string_agg(y.stage || ' ' || who, ', ') INTO v FROM public.t_seen x JOIN public.t_seen y USING (who)
    WHERE x.stage = 'before' AND (x.answer IS DISTINCT FROM y.answer OR x.sources IS DISTINCT FROM y.sources);
  IF v IS NOT NULL THEN RAISE EXCEPTION 'an answer changed: %', v; END IF;

  -- The fixture is not vacuous: cars by relationship, in order.
  SELECT string_agg((e ->> 'make') || ' ' || (e ->> 'relationship'), ', ' ORDER BY o) INTO v
    FROM public.t_seen, jsonb_array_elements(answer) WITH ORDINALITY x(e, o) WHERE stage = 'after' AND who = 'owner';
  IF v IS DISTINCT FROM 'car 10 owner, car 9 consigned, car 1 documenting, car 5 documenting, car 8 documenting, car 11 documenting, '
      || 'car 12 documenting, car 15 documenting, car 16 documenting, car 2 contributor' THEN RAISE EXCEPTION 'owner: %', v; END IF;
  -- Photo ages in hours, one row per car: 1 at 3 days (tied), 5 at 8 days, 12 on the 60-day line, 15 ahead of the clock.
  SELECT sources INTO a FROM public.t_seen WHERE stage = 'after' AND who = 'owner';
  SELECT string_agg(right(e ->> 0, 2) || ':' || (e ->> 2), ' ' ORDER BY e ->> 0) INTO v FROM jsonb_array_elements(a) e
    WHERE e ->> 1 = '4' AND right(e ->> 0, 2) IN ('02', '03', '04', '05', '12', '13', '15');
  IF v IS DISTINCT FROM '05:192 12:1440 15:-24' OR (SELECT count(*) FROM jsonb_array_elements(a) e WHERE e = jsonb_build_array(public.u(101), 4, 72)) <> 1 THEN
    RAISE EXCEPTION 'photo sources: % in %', v, a;
  END IF;
  SELECT string_agg(who || '=' || coalesce(jsonb_array_length(answer), 0), ' ' ORDER BY who) INTO v FROM public.t_seen WHERE stage = 'after';
  IF v <> 'helper=2 no photos=0 no session=1 nothing filed=0 owner=10 service=10 stranger=1' THEN RAISE EXCEPTION 'rows per caller: %', v; END IF;

  IF EXISTS (SELECT FROM public.t_shape x JOIN public.t_shape y ON x.stage = 'before' WHERE x.rest IS DISTINCT FROM y.rest) THEN
    RAISE EXCEPTION 'grants, owner, settings, mode or signature changed: %', (SELECT jsonb_object_agg(stage, rest) FROM public.t_shape);
  END IF;
  SELECT string_agg(md5, ' ' ORDER BY stage) INTO v FROM public.t_shape;
  IF v <> '713a093f302de77d7bd3eba70e0d3f94 0846f45c83bb12201ee55d6cd4f6546c 713a093f302de77d7bd3eba70e0d3f94' THEN RAISE EXCEPTION 'bodies: %', v; END IF;
  IF has_function_privilege('anon', 'public.get_user_garage(uuid)', 'EXECUTE') THEN RAISE EXCEPTION 'anon may call it'; END IF;
END $$;

-- The car list needs no column outside the covering index; the newest photo per car starts at the account's own newest and stops at one row.
VACUUM ANALYZE public.vehicle_images;
DO $$
DECLARE p text;
BEGIN
  SET LOCAL enable_seqscan = off; SET LOCAL enable_bitmapscan = off;
  p := public.t_plan(replace(public.t_sources_sql(), 'p_user_id', quote_literal(public.u(1)) || '::uuid') || 'SELECT * FROM src');
  IF p !~ 'Index Only Scan using idx_vehicle_images_user_sync' OR p !~ 'Limit\s+->  Index Scan using idx_vehicle_images_created_at'
     OR p !~ 'Index Cond: \([^\n]*created_at <= r\.newest' THEN
    RAISE EXCEPTION 'photo reads: %', (SELECT string_agg(l, E'\n') FROM regexp_split_to_table(p, E'\n') l WHERE l ~ 'vehicle_images|Limit');
  END IF;
END $$;

\ir revert_20261224234000_garage_photo_branch.sql
\ir revert_20261224234000_garage_photo_branch.sql
SELECT public.t_record('undone');
DO $$ BEGIN
  IF (SELECT (md5, rest) FROM public.t_shape WHERE stage = 'undone') IS DISTINCT FROM (SELECT (md5, rest) FROM public.t_shape WHERE stage = 'before') THEN
    RAISE EXCEPTION 'the undo did not restore the function';
  END IF;
END $$;

-- An unknown body is refused and left alone. The errors printed here are expected.
CREATE OR REPLACE FUNCTION public.get_user_garage(p_user_id uuid) RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, trim_name text,
  image_url text, current_value numeric, purchase_price numeric, image_count bigint, relationship text, last_activity_at timestamptz)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, 1, '', '', '', '', 1::numeric, 1::numeric, 1::bigint, 'someone else''s change', now() $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224234000_garage_photo_branch.sql
ROLLBACK;
\ir revert_20261224234000_garage_photo_branch.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF (SELECT prosrc FROM pg_proc WHERE oid = 'public.get_user_garage(uuid)'::regprocedure) NOT LIKE '%someone else%' THEN
    RAISE EXCEPTION 'a refused run changed the function';
  END IF;
END $$;
\echo 'garage photo branch: pass'
