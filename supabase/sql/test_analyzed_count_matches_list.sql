-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231002600_analyzed_count_matches_list (scripts/ci/run-db-contracts.sh runs it).
-- The bodies of 20261231001800 come from the undo file. Asserts: before, copies are counted and not listed; after, the count is the
-- number of photos the list returns, through insert, update, marking and unmarking a copy, delete and the recount; reading the list
-- page by page gives every photo once, in the order of one long read, where forty share a time; applying twice is safe; a changed
-- body is refused; the undo and a recount give the old number back.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET TimeZone = 'UTC';
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_images (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles, source text, ai_processing_status text,
  created_at timestamptz DEFAULT now(), taken_at timestamptz, updated_at timestamptz DEFAULT now(), is_superseded boolean,
  is_duplicate boolean, ai_scan_metadata jsonb DEFAULT '{}', labels text[], image_url text, thumbnail_url text, file_name text,
  vision_analyzed_at timestamptz, ai_processing_completed_at timestamptz);
CREATE TABLE public.user_image_counts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, user_id uuid NOT NULL, taken_day date, created_day date,
  n_all integer NOT NULL DEFAULT 0, n_owned integer NOT NULL DEFAULT 0, n_capture integer NOT NULL DEFAULT 0,
  n_capture_analyzed integer NOT NULL DEFAULT 0, n_capture_pending integer NOT NULL DEFAULT 0,
  n_capture_filed integer NOT NULL DEFAULT 0, n_capture_taken integer NOT NULL DEFAULT 0, recorded_at timestamptz DEFAULT now());
CREATE TABLE public.user_image_deep_reads (image_id uuid PRIMARY KEY REFERENCES public.vehicle_images ON DELETE CASCADE, user_id uuid NOT NULL, updated_at timestamptz);
\ir revert_20261231002600_analyzed_count_matches_list.sql
CREATE TRIGGER trg_user_image_counts_ins AFTER INSERT ON public.vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_upd AFTER UPDATE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_del AFTER DELETE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE FUNCTION public.t_count() RETURNS bigint LANGUAGE sql AS $$ SELECT coalesce(sum(n_capture_analyzed), 0) FROM public.user_image_counts WHERE user_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$;
CREATE FUNCTION public.t_listed() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1000) $$;
SELECT set_config('test.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);

INSERT INTO public.vehicle_images (user_id, source, file_name, ai_processing_status, taken_at, is_duplicate, ai_scan_metadata)
SELECT 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'capture_relay_ios', 'p' || g, CASE WHEN g % 10 = 0 THEN 'analyzed' ELSE 'completed' END,
       '2024-05-01'::timestamptz + (CASE WHEN g BETWEEN 21 AND 60 THEN 21 ELSE g END) * interval '1 hour',
       (ARRAY[false, NULL, true])[CASE WHEN g % 9 = 0 THEN 3 ELSE 1 + g % 2 END], '{"classification":{"image_type":"engine_bay"}}'
  FROM generate_series(1, 100) g;
DO $$ BEGIN ASSERT public.t_count() = 100 AND public.t_listed() = 89, 'before: eleven copies are counted and not listed'; END $$;

\ir ../migrations/20261231002600_analyzed_count_matches_list.sql
\ir ../migrations/20261231002600_analyzed_count_matches_list.sql
SELECT DISTINCT format('SELECT public.backfill_user_image_counts(%L, %L, %L)', user_id, make_date(y, 1, 1), make_date(y + 1, 1, 1))
  FROM (SELECT user_id, extract(year FROM taken_day)::int AS y FROM public.user_image_counts WHERE n_capture <> 0 AND taken_day IS NOT NULL) d
\gexec
DO $$
DECLARE v_whole text[]; v_paged text[];
BEGIN
  ASSERT public.t_count() = 89 AND public.t_listed() = 89, 'the recount gives the listed number';
  ASSERT (SELECT sum(n_all) FROM public.user_image_counts) = 100 AND (SELECT sum(n_capture) FROM public.user_image_counts) = 100, 'the other counts still have the copies';
  v_whole := ARRAY(SELECT j ->> 'id' FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1000) j);
  FOR p IN 0..12 LOOP
    v_paged := v_paged || ARRAY(SELECT j ->> 'id' FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 7, p * 7) j);
  END LOOP;
  ASSERT v_paged = v_whole AND (SELECT count(DISTINCT x) FROM unnest(v_paged) x) = 89, 'pages of seven give every photo once, in the same order';
  ASSERT v_whole = ARRAY(SELECT id::text FROM public.vehicle_images WHERE is_duplicate IS NOT TRUE ORDER BY taken_at DESC, id), 'newest first, then by id';
END $$;

UPDATE public.vehicle_images SET is_duplicate = true WHERE file_name IN ('p1', 'p2');
DO $$ BEGIN ASSERT public.t_count() = 87 AND public.t_listed() = 87, 'marking a copy takes it out of both'; END $$;
UPDATE public.vehicle_images SET is_duplicate = false WHERE file_name IN ('p1', 'p9');
DO $$ BEGIN ASSERT public.t_count() = 89 AND public.t_listed() = 89, 'and unmarking one puts it back'; END $$;
DELETE FROM public.vehicle_images WHERE file_name IN ('p3', 'p18');
DO $$ BEGIN ASSERT public.t_count() = 88 AND public.t_listed() = 88, 'one photo and one copy deleted'; END $$;
INSERT INTO public.vehicle_images (user_id, source, ai_processing_status, taken_at, is_duplicate, ai_scan_metadata)
SELECT 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'capture_relay_ios', 'completed', '2024-06-01', d, '{"classification":{"image_type":"other"}}' FROM unnest(ARRAY[true, false, NULL]) d;
DO $$ BEGIN ASSERT public.t_count() = 90 AND public.t_listed() = 90, 'three arrive, one a copy'; END $$;

\ir revert_20261231002600_analyzed_count_matches_list.sql
SELECT DISTINCT format('SELECT public.backfill_user_image_counts(%L, %L, %L)', user_id, make_date(y, 1, 1), make_date(y + 1, 1, 1))
  FROM (SELECT user_id, extract(year FROM taken_day)::int AS y FROM public.user_image_counts WHERE n_capture <> 0 AND taken_day IS NOT NULL) d
\gexec
DO $$ BEGIN
  ASSERT (SELECT array_agg(md5(prosrc) ORDER BY proname) FROM pg_proc WHERE proname IN ('get_user_analyzed_photos', 'track_user_image_counts', 'backfill_user_image_counts'))
       = ARRAY['3db5f86ce52d8e537988a493e8fcb16a', '157b304ee745f5bd0b3f24befa2e10f7', 'd04ebdfa5ec783fbde28048b9cc5101a'], 'the bodies of 20261231001800 are back';
  ASSERT public.t_count() = 101, 'and copies count again';
END $$;

CREATE OR REPLACE FUNCTION public.backfill_user_image_counts(p_user_id uuid, p_from date, p_to date) RETURNS integer LANGUAGE sql AS 'SELECT 1';
-- In a transaction the guard's error stops the rest; had it let the file through, COMMIT would keep the replacement.
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20261231002600_analyzed_count_matches_list.sql
COMMIT;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT prosrc FROM pg_proc WHERE proname = 'backfill_user_image_counts') = 'SELECT 1', 'a changed body is refused';
END $$;
