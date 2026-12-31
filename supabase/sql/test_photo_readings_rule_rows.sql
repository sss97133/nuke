-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_photo_readings_rule_rows.sql
-- Proves 20261231104500_photo_readings_rule_rows.sql, on the fixtures of test_deep_reading_feed.sql: before it a visitor reads the pipeline's reading of every photo of a public car
-- from vehicle_observations; after it nobody but the people of the car, an admin and the service role does, for each of the six routes, and a reading that came another way reads as
-- before; a rule row that is already there, or was switched off by hand, stays as it is; the watch is quiet, rings for a route without a rule row, for each of the six when its row
-- is off, and for part numbers of any age when the rule itself is gone; the daily count counts the rows that are off; the file runs twice; the undo leaves the rule rows.
-- Every id here is invented. Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
\ir test_deep_reading_feed.sql
\ir ../migrations/20261126103500_deep_reading_feed.sql
\ir ../migrations/20261126105000_vehicle_observation_private_shapes.sql
INSERT INTO public.admin_users VALUES ('00000000-0000-0000-0000-000000000009', true);

-- The watch and the daily counts as live (2026-12-30).
CREATE TABLE IF NOT EXISTS public.private_row_probes (
  rank integer NOT NULL, relation text NOT NULL, row_key text NOT NULL DEFAULT 'id', subject_kind text NOT NULL, subject_column text NOT NULL, owner_lane text NOT NULL, note text NOT NULL CHECK (length(btrim(note)) >= 12),
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size integer NOT NULL DEFAULT 50 CHECK (sample_size BETWEEN 1 AND 500), active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now(),
  reader text NOT NULL DEFAULT '', reader_args text, reader_ids text, sample_filter text CHECK (position(';' IN sample_filter) = 0), reader_tail text, PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);
\ir ../migrations/20261209233100_private_row_probe_sample_cap.sql

CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text UNIQUE NOT NULL);
INSERT INTO public.observation_sources VALUES ('50000000-0000-0000-0000-000000000001', 'photo_pipeline'), ('50000000-0000-0000-0000-000000000002', 'part_number_ocr'), ('50000000-0000-0000-0000-000000000003', 'another');
ALTER TABLE public.vehicle_observations ADD COLUMN source_id uuid REFERENCES public.observation_sources (id), ADD COLUMN source_url text, ADD COLUMN source_identifier text;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, content_text, structured_data, ingested_at, observed_at, source_id, source_url, source_identifier)
SELECT ('7000000' || x.n || '-0000-0000-0000-000000000000')::uuid, 'a0000000-0000-0000-0000-00000000000a', x.kind::public.observation_kind, 'a photo of a part',
       jsonb_strip_nulls(jsonb_build_object('image_id', '10000000-0000-0000-0000-0000000000e8', 'image_type', 'exterior', 'route_handler', x.route)), now(), now(),
       ('50000000-0000-0000-0000-00000000000' || x.source)::uuid, 'https://x.invalid/' || x.n || '.jpg', 'reading ' || x.n
  FROM (VALUES (1, 'media', 'analyze-image', 1), (2, 'media', 'analyze-image + analyze-engine-bay', 1), (3, 'condition', 'analyze-engine-bay', 1), (4, 'media', 'gemini-flash', 1), (5, 'media', 'byok-deep-enqueue', 1),
               (6, 'specification', 'part-number-ocr', 2), (7, 'condition', NULL, 1), (8, 'media', NULL, 3)) x (n, kind, route, source);

CREATE FUNCTION public.t_reads(p_uid text, p_role text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text; BEGIN
  PERFORM public.t_claims(p_uid); EXECUTE format('SET LOCAL ROLE %I', p_role);
  SELECT string_agg(left(id::text, 8), ' ' ORDER BY id) INTO r FROM public.vehicle_observations WHERE id::text LIKE '7000000%';
  RESET ROLE; PERFORM set_config('request.jwt.claims', '', true); RETURN r; END $$;
CREATE FUNCTION public.t_watch() RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(x, ' + ' ORDER BY x COLLATE "C"), 'quiet') FROM jsonb_array_elements_text(public.assay_private_row_exposure() -> 'exposed') x $$;
CREATE FUNCTION public.t_left() RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE (SELECT 'SELECT left_n || '' of '' || of_n FROM (' || count_sql || ') q' FROM public.done_checks WHERE key = 'photo-readings-follow-photo') INTO v; RETURN v; END $$;
\set all '70000001 70000002 70000003 70000004 70000005 70000006 70000007 70000008'
SELECT public.t_assert(public.t_reads('', 'anon') = :'all', 'before: a visitor reads every reading of the public car');

-- One of the six stands already, worded otherwise, as on production.
INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
VALUES ('photo_reading_gemini_flash', '{"route_handler": "gemini-flash"}', 'public.vehicle_image_scan_metadata(uuid)', 'set by hand before the file');
\ir ../migrations/20261231104500_photo_readings_rule_rows.sql
\ir ../migrations/20261231104500_photo_readings_rule_rows.sql
SELECT public.t_assert(public.t_reads(u, r) = CASE WHEN tied THEN :'all' ELSE '70000007 70000008' END, 'after: ' || who || ' reads ' || coalesce(public.t_reads(u, r), 'nothing'))
  FROM (VALUES ('a visitor', '', 'anon', false), ('a stranger', '00000000-0000-0000-0000-000000000002', 'authenticated', false), ('the owner', '00000000-0000-0000-0000-000000000001', 'authenticated', true),
               ('an admin', '00000000-0000-0000-0000-000000000009', 'authenticated', true), ('the service role', 'service', 'service_role', true)) x (who, u, r, tied);
SELECT public.t_assert(count(*) = 6 AND count(*) FILTER (WHERE reason = 'set by hand before the file') = 1 AND bool_and(active), 'six rule rows, the one that stood kept its words')
  FROM public.vehicle_observation_private_shapes WHERE shape_key LIKE 'photo\_reading\_%';
SELECT public.t_assert(public.t_watch() = 'quiet' AND public.t_left() = '0 of 6', 'the watch is quiet and nothing is left: ' || public.t_watch() || ', ' || public.t_left());
SELECT public.t_assert(string_agg(r ->> 'private_sampled', ' ' ORDER BY (r ->> 'private_sampled')::int) = '1 6', 'and it has the six readings, and the part number, to look at')
  FROM jsonb_array_elements(public.assay_private_row_exposure() -> 'relations') r WHERE r ->> 'owner' = 'photo-readings';

-- Any of the six switched off: a visitor reads it, the watch rings, the count says so, and the file does not switch it on again behind somebody's back.
CREATE FUNCTION public.t_off(p_key text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  UPDATE public.vehicle_observation_private_shapes SET active = false WHERE shape_key = p_key;
  v := concat_ws(' ', cardinality(string_to_array(public.t_reads('', 'anon'), ' ')), public.t_watch(), public.t_left());
  UPDATE public.vehicle_observation_private_shapes SET active = true WHERE shape_key = p_key; RETURN v; END $$;
SELECT public.t_assert(public.t_off(shape_key) = '3 vehicle_observations 1 of 6', shape_key || ' off: ' || public.t_off(shape_key)) FROM public.vehicle_observation_private_shapes WHERE shape_key LIKE 'photo\_reading\_%';
UPDATE public.vehicle_observation_private_shapes SET active = false WHERE shape_key = 'photo_reading_gemini_flash';
\ir ../migrations/20261231104500_photo_readings_rule_rows.sql
SELECT public.t_assert(public.t_left() = '1 of 6', 'a row somebody switched off stays off');
UPDATE public.vehicle_observation_private_shapes SET active = true WHERE shape_key = 'photo_reading_gemini_flash';

-- With the rule itself gone the part numbers on file ring, however old they are.
BEGIN;
UPDATE public.vehicle_observations SET ingested_at = now() - interval '30 days' WHERE id::text LIKE '7000000%';
SELECT public.t_assert(public.t_watch() = 'quiet', 'old readings are quiet under the rule');
DROP POLICY vo_private_shape_read ON public.vehicle_observations;
SELECT public.t_assert(public.t_watch() = 'vehicle_observations' AND public.t_left() = '0 of 6', 'without it they ring: ' || public.t_watch());
ROLLBACK;

-- A route the pipeline learns later rings until it has its row.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data, ingested_at, observed_at, source_id, source_url)
VALUES ('70000009-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000a', 'media', '{"route_handler": "a route of next year"}', now(), now(), '50000000-0000-0000-0000-000000000001', 'https://x.invalid/9.jpg');
SELECT public.t_assert(public.t_watch() = 'vehicle_observations', 'a new route rings: ' || public.t_watch());
INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
VALUES ('photo_reading_next_year', '{"route_handler": "a route of next year"}', 'public.vehicle_image_scan_metadata(uuid)', 'the fixture''s row for a new route');
SELECT public.t_assert(public.t_watch() = 'quiet', 'until it has its rule row: ' || public.t_watch());

-- The undo takes out what the file added and leaves the rule rows, which were live before it.
\ir ../rollbacks/20261231104500_photo_readings_rule_rows_down.sql
\ir ../rollbacks/20261231104500_photo_readings_rule_rows_down.sql
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.private_row_probes WHERE owner_lane = 'photo-readings') AND NOT EXISTS (SELECT 1 FROM public.done_checks)
  AND public.t_reads('', 'anon') = '70000007 70000008', 'undone: no watch line, no count, and the readings stay closed');
DELETE FROM public.vehicle_observation_private_shapes WHERE shape_key LIKE 'photo\_reading\_%' AND shape_key <> 'photo_reading_next_year';
\ir ../migrations/20261231104500_photo_readings_rule_rows.sql
SELECT public.t_assert(public.t_watch() = 'quiet' AND public.t_left() = '0 of 6' AND public.t_reads('', 'anon') = '70000007 70000008', 'and the file goes on again, also where none of the six was there');

-- Without the rule table the file refuses before it changes anything.
DROP POLICY vo_private_shape_read ON public.vehicle_observations;
DELETE FROM public.done_checks;
BEGIN;
\set ON_ERROR_STOP off
\ir ../migrations/20261231104500_photo_readings_rule_rows.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.done_checks), 'refused without the policy');
SELECT 'photo_readings_rule_rows contract: PASS' AS result;
