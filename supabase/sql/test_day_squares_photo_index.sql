-- PG17, empty disposable dm_refinement_* database only. Proves 20261224235930_day_squares_photo_index.sql:
-- the squares are what the old reader gave, for an owner, a stranger, no session and the service role, before and after a photo is
-- moved, superseded, marked duplicate, rejected, mismatched, re-dated or given a camera record; the photo part is an index-only
-- scan; nobody but the owner can run the ungated helper; with the index missing, invalid or different, or on an unknown body, it refuses; the undo restores.
-- Run: scripts/ci/run-db-contracts.sh test_day_squares_photo_index.sql
-- ALLOW_RAW_TESTIMONY_WRITE: invented rows in an empty disposable PG17 database, never production.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
SET timezone = 'UTC';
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

-- Only the columns the reader uses.
CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_personal', 'rejected_misattributed', 'review_needed');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE TABLE public.vehicle_images (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), taken_at timestamptz,
  created_at timestamptz, exif_data jsonb, is_duplicate boolean, is_superseded boolean, vision_gate_status public.vision_gate_status,
  image_vehicle_match_status text, pad text);
CREATE INDEX vehicle_images_taken_date ON public.vehicle_images (vehicle_id, taken_at) WHERE taken_at IS NOT NULL;
CREATE TABLE public.work_sessions (vehicle_id uuid REFERENCES public.vehicles(id), session_date date, status text, session_type text, owner_confirmed_at timestamptz);
CREATE TABLE public.timeline_events (vehicle_id uuid REFERENCES public.vehicles(id), event_date date, event_type text, source text, data_source text, metadata jsonb,
  merged_from_vehicle_id uuid REFERENCES public.vehicles(id), created_at timestamptz);
CREATE TABLE public.receipts (id uuid PRIMARY KEY, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.receipt_vehicle_links (vehicle_id uuid REFERENCES public.vehicles(id), receipt_id uuid REFERENCES public.receipts(id), status text, retired_at timestamptz, page_date date);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE AS
  $$ SELECT false $$;
-- Stand-in: this change does not touch the event rule.
CREATE FUNCTION public.timeline_event_is_genuine_activity(text, text, text, jsonb, uuid, date, timestamptz) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT $1 IS DISTINCT FROM 'photo_session' $$;
-- As live on 2026-12-24; the migration checks the md5.
CREATE OR REPLACE FUNCTION public.vehicle_image_taken_at_is_load_time(p_taken_at timestamp with time zone, p_created_at timestamp with time zone, p_exif jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  select case
    when p_taken_at is null or p_created_at is null then false
    when abs(extract(epoch from (p_taken_at - p_created_at))) < 300
      then not coalesce(p_exif ?| array['Make', 'Model', 'camera_make', 'camera_model', 'DateTimeOriginal',
                                        'CreateDate', 'dateTaken', 'lens_model', 'LensModel'], false)
           or coalesce(p_exif ->> 'date_source', '') = 'created_at_fallback'
    -- a created_at fallback is the row's own clock, so it always falls inside the window above
    else false
  end
$function$;
CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 40 cars: 1-20 public; 21-40 owned by user 900, private, 40 public but deleted (its owner still sees it).
INSERT INTO public.vehicles SELECT pg_temp.v(n), n <= 20 OR n = 40, CASE WHEN n = 40 THEN now() END, CASE WHEN n > 20 THEN pg_temp.v(900) END
  FROM generate_series(1, 40) n;
-- Every combination of the photo rules, on wide rows.
INSERT INTO public.vehicle_images (vehicle_id, taken_at, created_at, exif_data, is_duplicate, is_superseded, vision_gate_status,
  image_vehicle_match_status, pad)
SELECT pg_temp.v(1 + (hashint4(n) & 2147483647) % 40),
       CASE WHEN n % 13 = 0 THEN NULL WHEN n % 97 = 0 THEN timestamptz '1999-06-01' WHEN n % 101 = 0 THEN now() + interval '9 days' ELSE t.at END,
       CASE n % 5 WHEN 0 THEN t.at + interval '299 seconds' WHEN 1 THEN t.at - interval '300 seconds' WHEN 2 THEN NULL ELSE t.at + interval '40 days' END,
       CASE n % 7 WHEN 0 THEN NULL WHEN 1 THEN '{"Make":"X"}' WHEN 2 THEN '{"date_source":"created_at_fallback","Make":"X"}' ELSE '{"tz":1}' END::jsonb,
       (ARRAY[NULL, false, false, true])[1 + n % 4], (ARRAY[NULL, false, false, false, false, true])[1 + n % 6],
       (ARRAY[NULL, 'pending', 'approved', 'rejected_personal', 'rejected_misattributed', 'review_needed'])[1 + n / 6 % 6]::public.vision_gate_status,
       (ARRAY[NULL, NULL, NULL, 'ambiguous', 'confirmed', 'mismatch', 'unrelated'])[1 + n / 36 % 7], repeat('x', 700)
  FROM generate_series(1, 60000) n, LATERAL (SELECT timestamptz '2020-01-01' + n % 1500 * interval '1 day 7 minutes' AS at) t;
INSERT INTO public.work_sessions SELECT pg_temp.v(1 + n % 40), date '2021-01-01' + n FROM generate_series(1, 200) n;
INSERT INTO public.timeline_events (vehicle_id, event_date, event_type) SELECT pg_temp.v(1 + n % 40), date '2022-01-01' + n, 'service' FROM generate_series(1, 200) n;
INSERT INTO public.receipts SELECT pg_temp.v(n), false FROM generate_series(1, 50) n;
INSERT INTO public.receipt_vehicle_links SELECT pg_temp.v(1 + n % 40), pg_temp.v(n), 'linked', NULL, date '2023-01-01' + n FROM generate_series(1, 50) n;
VACUUM (ANALYZE) public.vehicle_images;

-- The old reader, kept beside the new one under another name as the reference.
\ir revert_20261224235930_day_squares_photo_index.sql
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.get_vehicle_contribution_days_batch(uuid[])'::regprocedure), 'get_vehicle_contribution_days_batch', 'squares_before');
  IF (SELECT md5(prosrc) FROM pg_proc WHERE proname = 'squares_before') <> '02c2c4c4bf1c74b19db5a06661595ab3' THEN
    RAISE EXCEPTION 'the undo is not the live body'; END IF;
END $$;
-- Live grants.
REVOKE ALL ON FUNCTION public.get_vehicle_contribution_days_batch(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_vehicle_contribution_days_batch(uuid[]) TO anon, authenticated, service_role;
CREATE TABLE public.before_catalog AS SELECT proacl::text, proowner, prosecdef, proconfig, provolatile FROM pg_proc
  WHERE oid = 'public.get_vehicle_contribution_days_batch(uuid[])'::regprocedure;

-- Without the index it refuses and changes nothing.
\set ON_ERROR_STOP off
\ir ../migrations/20261224235930_day_squares_photo_index.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regprocedure('public.vehicle_photo_activity_days(uuid[])') IS NOT NULL THEN RAISE EXCEPTION 'applied without its index'; END IF;
END $$;

-- Nor over an index of that name with another definition.
CREATE INDEX idx_vehicle_images_activity_day ON public.vehicle_images (vehicle_id, taken_at);
\set ON_ERROR_STOP off
\ir ../migrations/20261224235930_day_squares_photo_index.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regprocedure('public.vehicle_photo_activity_days(uuid[])') IS NOT NULL THEN RAISE EXCEPTION 'applied over another index'; END IF;
END $$;
DROP INDEX public.idx_vehicle_images_activity_day;

\ir ../migrations/20261224235925_vehicle_images_activity_day_index.sql
-- Nor while the index is invalid, as an interrupted concurrent build leaves it. Only that flag differs from the run that applies.
UPDATE pg_index SET indisvalid = false WHERE indexrelid = 'public.idx_vehicle_images_activity_day'::regclass;
\set ON_ERROR_STOP off
\ir ../migrations/20261224235930_day_squares_photo_index.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regprocedure('public.vehicle_photo_activity_days(uuid[])') IS NOT NULL THEN RAISE EXCEPTION 'applied over an invalid index'; END IF;
END $$;
UPDATE pg_index SET indisvalid = true WHERE indexrelid = 'public.idx_vehicle_images_activity_day'::regclass;
VACUUM (ANALYZE) public.vehicle_images;
\ir ../migrations/20261224235930_day_squares_photo_index.sql
\ir ../migrations/20261224235930_day_squares_photo_index.sql

CREATE PROCEDURE pg_temp.same(p_when text) LANGUAGE plpgsql AS $$
DECLARE c text; ids uuid[] := ARRAY(SELECT pg_temp.v(n) FROM generate_series(0, 41) n); d int; k int; want int;
BEGIN
  FOREACH c IN ARRAY ARRAY['owner', 'stranger', 'none', 'service'] LOOP
    PERFORM set_config('request.jwt.claims', CASE c WHEN 'owner' THEN json_build_object('sub', pg_temp.v(900), 'role', 'authenticated')::text
      WHEN 'stranger' THEN json_build_object('sub', pg_temp.v(901), 'role', 'authenticated')::text
      WHEN 'service' THEN '{"role":"service_role"}' ELSE '' END, false);
    SELECT count(*) INTO d FROM ((TABLE pg_temp.none) UNION ALL
      ((SELECT * FROM public.squares_before(ids) EXCEPT ALL SELECT * FROM public.get_vehicle_contribution_days_batch(ids))
       UNION ALL (SELECT * FROM public.get_vehicle_contribution_days_batch(ids) EXCEPT ALL SELECT * FROM public.squares_before(ids)))) x;
    SELECT count(*) INTO k FROM public.get_vehicle_contribution_days_batch(ids) WHERE photos > 0;
    want := CASE c WHEN 'owner' THEN 40 WHEN 'service' THEN 40 ELSE 20 END;
    IF d <> 0 OR k <> want THEN RAISE EXCEPTION '%, %: % rows differ, % cars with photos, expected %', p_when, c, d, k, want; END IF;
  END LOOP;
END $$;
CREATE TEMP TABLE none AS SELECT * FROM public.squares_before('{}');
CALL pg_temp.same('as loaded');

-- The photo part reads no photo row.
CREATE FUNCTION pg_temp.photo_plan() RETURNS text LANGUAGE plpgsql SET enable_indexscan = 'on' SET plan_cache_mode = 'force_generic_plan' AS $$
DECLARE l text; out text := '';
BEGIN
  -- planned with the ids unknown, as a SQL function plans
  EXECUTE 'PREPARE photo_part(uuid[]) AS ' || (SELECT replace(prosrc, 'p_vehicle_ids', '$1') FROM pg_proc
    WHERE oid = 'public.vehicle_photo_activity_days(uuid[])'::regprocedure);
  FOR l IN EXECUTE format('EXPLAIN (ANALYZE, BUFFERS, TIMING OFF) EXECUTE photo_part(%L)', ARRAY(SELECT pg_temp.v(n) FROM generate_series(1, 20) n)) LOOP
    out := out || l || E'\n'; END LOOP;
  DEALLOCATE photo_part;
  RETURN out;
END $$;
DO $$ DECLARE p text := pg_temp.photo_plan(); BEGIN
  IF p NOT LIKE '%Index Only Scan using idx_vehicle_images_activity_day%' OR p NOT LIKE '%Heap Fetches: 0%' THEN
    RAISE EXCEPTION 'the photo part is not index-only: %', p; END IF;
END $$;

-- Each correction shows at the next read. Each touches photos that count, so a stale answer would differ from the old reader.
CREATE TABLE public.counted AS SELECT row_number() OVER (ORDER BY vi.id) AS k, vi.id FROM public.vehicle_images vi
  WHERE vi.taken_at >= '2000-01-01' AND NOT coalesce(vi.is_duplicate, false) AND NOT coalesce(vi.is_superseded, false)
    AND coalesce(vi.vision_gate_status::text, '') NOT LIKE 'rejected%' AND coalesce(vi.image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')
    AND NOT public.vehicle_image_taken_at_is_load_time(vi.taken_at, vi.created_at, vi.exif_data) AND vi.vehicle_id <> pg_temp.v(7);
CREATE PROCEDURE pg_temp.change(p_what text, p_n int, p_set text, p_moves boolean) LANGUAGE plpgsql AS $$
DECLARE a text; b text; n int; q text := 'SELECT md5(string_agg(s::text, '','' ORDER BY s.vehicle_id)) FROM public.get_vehicle_contribution_days_batch(ARRAY(SELECT id FROM public.vehicles)) s';
BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', false);
  EXECUTE q INTO a;
  EXECUTE format('UPDATE public.vehicle_images SET %s WHERE id IN (SELECT id FROM public.counted WHERE k %% 10 = %s)', p_set, p_n);
  GET DIAGNOSTICS n = ROW_COUNT;
  EXECUTE q INTO b;
  IF n = 0 OR (a <> b) <> p_moves THEN RAISE EXCEPTION '%: % rows, squares changed = %', p_what, n, a <> b; END IF;
  CALL pg_temp.same(p_what);
END $$;
CALL pg_temp.change('moved to another car', 0, 'vehicle_id = pg_temp.v(7)', true);
CALL pg_temp.change('superseded', 1, 'is_superseded = true', true);
CALL pg_temp.change('marked duplicate', 2, 'is_duplicate = true', true);
CALL pg_temp.change('hidden by the vision gate', 3, 'vision_gate_status = ''rejected_personal''', true);
CALL pg_temp.change('mismatched', 4, 'image_vehicle_match_status = ''mismatch''', true);
CALL pg_temp.change('date corrected', 5, 'taken_at = taken_at - interval ''3 days''', true);
CALL pg_temp.change('date found to be the load time', 6, 'created_at = taken_at, exif_data = NULL', true);
CALL pg_temp.change('camera record added', 6, 'exif_data = ''{"Model":"Y"}''', true);
CALL pg_temp.change('restored', 1, 'is_superseded = false', true);
CALL pg_temp.change('unrelated column', 8, 'pad = ''y''', false);
DELETE FROM public.vehicle_images WHERE id IN (SELECT id FROM public.counted WHERE k % 10 = 9);
CALL pg_temp.same('deleted');

-- If the load rule changes, the index stops matching: slower, never wrong.
BEGIN;
CREATE OR REPLACE FUNCTION public.vehicle_image_taken_at_is_load_time(p_taken_at timestamptz, p_created_at timestamptz, p_exif jsonb)
  RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$ select false $$;
CALL pg_temp.same('load rule changed');
DO $$ BEGIN
  IF pg_temp.photo_plan() LIKE '%idx_vehicle_images_activity_day%' THEN RAISE EXCEPTION 'the index answers for a rule it was not built on'; END IF;
END $$;
ROLLBACK;

-- The helper is ungated, so no client may run it; the reader's catalog row is as before.
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF has_function_privilege(r, 'public.vehicle_photo_activity_days(uuid[])', 'EXECUTE') THEN RAISE EXCEPTION '% can run the ungated helper', r; END IF;
  END LOOP;
  IF EXISTS (SELECT proacl::text, proowner, prosecdef, proconfig, provolatile FROM pg_proc
              WHERE oid = 'public.get_vehicle_contribution_days_batch(uuid[])'::regprocedure EXCEPT TABLE public.before_catalog) THEN
    RAISE EXCEPTION 'grants, owner, security mode or settings changed'; END IF;
END $$;
SET request.jwt.claims = '';
SET ROLE anon;
DO $$ BEGIN
  IF (SELECT count(*) FROM public.get_vehicle_contribution_days_batch(ARRAY(SELECT pg_temp.v(n) FROM generate_series(1, 40) n))) <> 20 THEN
    RAISE EXCEPTION 'anon does not get the 20 public cars'; END IF;
END $$;
RESET ROLE;

-- An unknown body is refused.
BEGIN;
CREATE OR REPLACE FUNCTION public.vehicle_image_taken_at_is_load_time(p_taken_at timestamptz, p_created_at timestamptz, p_exif jsonb)
  RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$ select false $$;
COMMIT;
\ir revert_20261224235930_day_squares_photo_index.sql
\set ON_ERROR_STOP off
\ir ../migrations/20261224235930_day_squares_photo_index.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regprocedure('public.vehicle_photo_activity_days(uuid[])') IS NOT NULL THEN RAISE EXCEPTION 'applied over an unknown body, or the undo left the helper'; END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_vehicle_contribution_days_batch(uuid[])'::regprocedure) <> '02c2c4c4bf1c74b19db5a06661595ab3' THEN
    RAISE EXCEPTION 'the undo did not restore the reader'; END IF;
END $$;
SELECT 'day squares photo index: ok' AS result;
