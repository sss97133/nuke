-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231001800_read_photos_counted (scripts/ci/run-db-contracts.sh runs it).
-- Production's bodies come from the undo file. Asserts: before, a completed photo is neither counted nor listed; after, both states
-- are counted by the trigger on insert, update and delete and by the recount, which corrects what was stored under the old rule;
-- the list shows a scene the app knows, writes other types out, drops the Apple ML tail, keeps labels where there are any, never
-- returns a blank card, and leaves out a read photo that says nothing; another account and no account get nothing; keys are
-- unchanged; applying twice is safe; a changed body is refused; the undo and a recount give the old numbers back.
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
\ir revert_20261231001800_read_photos_counted.sql
CREATE TRIGGER trg_user_image_counts_ins AFTER INSERT ON public.vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_upd AFTER UPDATE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_del AFTER DELETE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE FUNCTION public.t_count() RETURNS bigint LANGUAGE sql AS $$ SELECT coalesce(sum(n_capture_analyzed), 0) FROM public.user_image_counts WHERE user_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$;
CREATE FUNCTION public.t_row(p_file text) RETURNS jsonb LANGUAGE sql AS $$ SELECT j FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500) j WHERE j ->> 'file_name' = p_file $$;

INSERT INTO public.vehicle_images (user_id, source, file_name, ai_processing_status, taken_at, labels, is_duplicate, ai_scan_metadata)
SELECT 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'capture_relay_ios', f, st, '2024-05-01'::timestamptz + n * interval '1 day', lab, dup, meta
  FROM (VALUES
    (1, 'labelled', 'analyzed', ARRAY['scene:shop_context', 'phase:teardown', 'intent:labor', 'steel wheel'], false, '{"classification":{"image_type":"other","description":"Not used."}}'::jsonb),
    (2, 'engine', 'completed', NULL, false, '{"classification":{"image_type":"engine_bay","description":"A V8 with a chrome alternator. [Apple ML: machine, cord]"}}'),
    (3, 'outside', 'completed', '{}', NULL, '{"classification":{"image_type":"vehicle_exterior","description":"A green pickup."}}'),
    (4, 'part', 'completed', NULL, false, '{"classification":{"image_type":"part_closeup","description":"A brake caliper."}}'),
    (5, 'other', 'completed', NULL, false, '{"classification":{"image_type":"other","description":"A dog on a couch."}}'),
    (6, 'other-silent', 'completed', NULL, false, '{"classification":{"image_type":"other","description":" [Apple ML: dog]"}}'),
    (7, 'type-only', 'completed', NULL, false, '{"classification":{"image_type":"undercarriage"}}'),
    (8, 'said-only', 'completed', NULL, false, '{"classification":{"description":"A bench."}}'),
    (9, 'silent', 'completed', NULL, false, '{"classification":{"image_type":"","description":"[Apple ML: x]"}}'),
    (10, 'nothing', 'completed', NULL, false, '{}'),
    (11, 'copy', 'completed', NULL, true, '{"classification":{"image_type":"engine_bay","description":"Same."}}'),
    (12, 'waiting', 'pending', NULL, false, '{}'),
    (13, 'no-pixels', 'skipped', NULL, false, '{}')) v(n, f, st, lab, dup, meta);
SELECT set_config('test.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
DO $$ BEGIN
  ASSERT public.t_count() = 1 AND (SELECT count(*) FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500)) = 1, 'before: only the photo at analyzed';
END $$;
CREATE TABLE public.t_keys AS SELECT (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(public.t_row('labelled')) k) AS keys, public.t_row('labelled') AS labelled;

\ir ../migrations/20261231001800_read_photos_counted.sql
\ir ../migrations/20261231001800_read_photos_counted.sql
DO $$
DECLARE r jsonb;
BEGIN
  -- the list
  ASSERT (SELECT count(*) FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500)) = 8, 'eight listed: not the copy, the two silent ones, the waiting or the skipped one';
  ASSERT NOT EXISTS (SELECT 1 FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500) j
                      WHERE j ->> 'scene' IS NULL AND j ->> 'phase' IS NULL AND j ->> 'intent' IS NULL AND jsonb_typeof(j -> 'components') <> 'array'), 'no blank card';
  ASSERT (SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(j) k) = (SELECT keys FROM public.t_keys)) FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500) j), 'same keys';
  ASSERT public.t_row('labelled') = (SELECT labelled FROM public.t_keys), 'a labelled photo is unchanged';
  r := public.t_row('engine');
  ASSERT r ->> 'scene' = 'engine_bay' AND r -> 'components' = '["A V8 with a chrome alternator."]', 'scene and description, no Apple ML tail';
  ASSERT public.t_row('outside') ->> 'scene' = 'body_exterior', 'the app''s word for the outside';
  r := public.t_row('part');
  ASSERT r ->> 'scene' IS NULL AND r -> 'components' = '["Part closeup", "A brake caliper."]', 'a type without a scene is written out';
  ASSERT public.t_row('other') -> 'components' = '["A dog on a couch."]' AND public.t_row('other-silent') -> 'components' = '["Other"]', 'other only when nothing else is known';
  ASSERT public.t_row('type-only') ->> 'scene' = 'undercarriage' AND public.t_row('said-only') -> 'components' = '["A bench."]', 'one of the two is enough';
  ASSERT (SELECT array_agg(j ->> 'file_name') FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 2) j) = ARRAY['said-only', 'type-only'], 'newest first, limit kept';
  PERFORM set_config('test.uid', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', true);
  ASSERT NOT EXISTS (SELECT 1 FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500)), 'another account sees nothing';
  PERFORM set_config('test.uid', '', true);
  ASSERT NOT EXISTS (SELECT 1 FROM public.get_user_analyzed_photos('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 500)), 'nor does a visitor';
END $$;

-- the count: a photo finishing now is counted at once; the recount brings in the old ones
UPDATE public.vehicle_images SET ai_processing_status = 'completed' WHERE file_name = 'waiting';
DO $$ BEGIN ASSERT public.t_count() = 2, 'one more after a read finishes'; END $$;
SELECT DISTINCT format('SELECT public.backfill_user_image_counts(%L, %L, %L)', user_id, make_date(y, 1, 1), make_date(y + 1, 1, 1))
  FROM (SELECT user_id, extract(year FROM taken_day)::int AS y FROM public.user_image_counts WHERE n_capture <> 0 AND taken_day IS NOT NULL) d
\gexec
DO $$ BEGIN
  ASSERT public.t_count() = 12 AND public.t_count() = (SELECT count(*) FROM public.vehicle_images WHERE ai_processing_status IN ('analyzed', 'completed')), 'recount: every read photo, silent ones and the copy too';
  ASSERT (SELECT sum(n_all) FROM public.user_image_counts) = 13, 'the other counts are kept';
END $$;
INSERT INTO public.vehicles VALUES ('dddddddd-dddd-4ddd-8ddd-dddddddddddd');
UPDATE public.vehicle_images SET vehicle_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd' WHERE file_name = 'engine';
DO $$ BEGIN ASSERT public.t_count() = 12, 'a change that is not about reading moves nothing'; END $$;
DELETE FROM public.vehicle_images WHERE file_name IN ('copy', 'labelled');
INSERT INTO public.vehicle_images (user_id, source, ai_processing_status, taken_at) VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'capture_relay_ios', 'completed', '2024-06-01'), ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'user_upload', 'completed', '2024-06-01');
DO $$ BEGIN ASSERT public.t_count() = 11, 'two deleted, one phone photo in, an upload from elsewhere not counted'; END $$;

\ir revert_20261231001800_read_photos_counted.sql
SELECT DISTINCT format('SELECT public.backfill_user_image_counts(%L, %L, %L)', user_id, make_date(y, 1, 1), make_date(y + 1, 1, 1))
  FROM (SELECT user_id, extract(year FROM taken_day)::int AS y FROM public.user_image_counts WHERE n_capture <> 0 AND taken_day IS NOT NULL) d
\gexec
DO $$ BEGIN
  ASSERT (SELECT array_agg(md5(prosrc) ORDER BY proname) FROM pg_proc WHERE proname IN ('get_user_analyzed_photos', 'track_user_image_counts', 'backfill_user_image_counts'))
       = ARRAY['54ecb8c412ceba02614bc2aeaaa9f750', '3c5d091b26a7b869a38643728eb81799', '2208d3ed3e0cbab4e1a4d96399c58b2c'], 'production''s bodies are back';
  ASSERT public.t_count() = 0, 'and the old rule counts again';
END $$;

CREATE OR REPLACE FUNCTION public.backfill_user_image_counts(p_user_id uuid, p_from date, p_to date) RETURNS integer LANGUAGE sql AS 'SELECT 1';
-- In a transaction the guard's error stops the rest; had it let the file through, COMMIT would keep the replacement.
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20261231001800_read_photos_counted.sql
COMMIT;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT prosrc FROM pg_proc WHERE proname = 'backfill_user_image_counts') = 'SELECT 1', 'a changed body is refused';
END $$;
