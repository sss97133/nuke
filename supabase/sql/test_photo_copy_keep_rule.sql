-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_photo_copy_keep_rule -f this-file.sql
-- Contract for 20261231234700_photo_copy_keep_rule.sql: of two copies of one shot the one something stands on stays, and the
-- log names the row that kept it; two such copies in one set are returned and nothing is marked; a standing reading that
-- lists components chooses which copy stays but holds none in place; a shot is found across the second and across midnight,
-- a burst and names that disagree are left alone; every mark is one log row and the existing undo takes it back.
-- guardrail-allow(center-key-fk): vehicle_images.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): observation_witnesses.image_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): observation_witnesses.observation_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): evidence_judgment_requests.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): image_observations.image_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): monitored_auctions.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): vehicle_image_byte_mismatches.image_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): activity_calls.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): capture_exact_copy_log.image_id: synthetic fixture table in a disposable test database
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SET timezone = 'UTC';
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- the live shapes these functions read (2026-12-31), cut to the columns they touch
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, image_count int, user_id uuid);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid, user_id uuid, image_url text, file_name text, file_hash text,
  file_size bigint, source text, is_external boolean DEFAULT false, exif_data jsonb, taken_at timestamptz, phash text, dhash text,
  ai_scan_metadata jsonb, vision_gate_status text, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  is_primary boolean DEFAULT false, is_duplicate boolean DEFAULT false, duplicate_of uuid, is_superseded boolean DEFAULT false);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT coalesce(($1).is_duplicate, false) = false AND coalesce(($1).is_superseded, false) = false AND coalesce(($1).vision_gate_status, 'approved') = 'approved' $$;
CREATE FUNCTION public.image_hero_score(meta jsonb, fsize bigint) RETURNS numeric LANGUAGE sql IMMUTABLE AS
$$ SELECT coalesce((meta -> 'byok_deep_analysis' ->> 'hero')::numeric, 0) $$;
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY, slug text, category text);
INSERT INTO public.observation_sources VALUES ('00000000-0000-4000-8000-000000000601', 'reader', 'internal'), ('00000000-0000-4000-8000-000000000602', 'said-by-owner', 'owner');
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, is_superseded boolean DEFAULT false, structured_data jsonb,
  source_id uuid DEFAULT '00000000-0000-4000-8000-000000000601');
CREATE TABLE public.observation_witnesses(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), observation_id uuid NOT NULL, image_id uuid NOT NULL,
  witness_role text NOT NULL DEFAULT 'subject');
CREATE TABLE public.evidence_judgment_requests(id uuid PRIMARY KEY, vehicle_id uuid, status text NOT NULL, params jsonb NOT NULL DEFAULT '{}', answer jsonb);
CREATE TABLE public.image_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid, is_active boolean, agent_version text, confidence_basis jsonb);
CREATE TABLE public.monitored_auctions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, is_live boolean, auction_end_time timestamptz);
CREATE TABLE public.vehicle_image_byte_mismatches(image_id uuid PRIMARY KEY);
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(p_image_id uuid) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM public.vehicle_image_byte_mismatches WHERE image_id = p_image_id) $$;
CREATE TABLE public.activity_calls(vehicle_id uuid, at timestamptz DEFAULT clock_timestamp());
CREATE FUNCTION public.compute_vehicle_activity(p_vehicle uuid) RETURNS timestamptz LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.activity_calls(vehicle_id) VALUES (p_vehicle); RETURN now(); END $$;
CREATE TABLE public.capture_exact_copy_log (run_id uuid NOT NULL, image_id uuid NOT NULL, original_id uuid NOT NULL,
  user_id uuid NOT NULL, file_hash text NOT NULL, prior jsonb NOT NULL, signature text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(), reverted_at timestamptz, PRIMARY KEY (run_id, image_id));
ALTER TABLE public.capture_exact_copy_log ENABLE ROW LEVEL SECURITY;
SET client_min_messages = warning;
\i supabase/migrations/20261122000500_retire_duplicate_vehicle_image.sql
\i supabase/migrations/20261203004700_vehicle_image_near_duplicate_links.sql
-- the state before: the writer as it was live (the down file holds it word for word)
\i supabase/rollbacks/20261231234700_photo_copy_keep_rule_down.sql

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', label; END IF; RAISE NOTICE 'ok: %', label; END $$;
CREATE FUNCTION pg_temp.i(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.n(i uuid) RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT right(i::text, 12)::int $$;
-- photo n of car n/10: time, import, file name, bytes, score of the old scan (null: never scanned)
CREATE FUNCTION pg_temp.photo(n int, at text, src text, name text DEFAULT NULL, bytes bigint DEFAULT 1000, hero numeric DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, vehicle_id, user_id, image_url, file_name, file_size, source, taken_at, ai_scan_metadata) -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
  VALUES (pg_temp.i(n), pg_temp.i(9000 + n / 10), pg_temp.i(800), 'https://s/' || n, name, bytes, src, at::timestamptz,
          CASE WHEN hero IS NOT NULL THEN jsonb_build_object('byok_deep_analysis', jsonb_build_object('hero', hero)) END) $$;
-- a standing observation o on photo n of car n/10
CREATE FUNCTION pg_temp.reading(o int, n int, data jsonb, standing boolean DEFAULT true, car int DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations(id, vehicle_id, is_superseded, structured_data) -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
  VALUES (pg_temp.i(o), pg_temp.i(9000 + coalesce(car, n / 10)), NOT standing, data);
  INSERT INTO public.observation_witnesses(observation_id, image_id) VALUES (pg_temp.i(o), pg_temp.i(n)) $$;
CREATE FUNCTION pg_temp.question(q int, car int, state text, params jsonb, answer jsonb DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.evidence_judgment_requests(id, vehicle_id, status, params, answer) VALUES (pg_temp.i(q), pg_temp.i(9000 + car), state, params, answer) $$;
CREATE FUNCTION pg_temp.run(car int, day date DEFAULT NULL, groups int DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.flag_cross_sweep_moment_duplicates(pg_temp.i(9000 + car), day, false, groups) $$;
-- the marks on a car as 'copy>kept copy>kept'
CREATE FUNCTION pg_temp.marks(car int) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(pg_temp.n(id) || '>' || pg_temp.n(duplicate_of), ' ' ORDER BY id), 'none')
    FROM public.vehicle_images WHERE vehicle_id = pg_temp.i(9000 + car) AND is_duplicate $$;
CREATE FUNCTION pg_temp.why(copy int) RETURNS text LANGUAGE sql AS $$
  SELECT match_value || ' / ' || reason FROM public.capture_exact_copy_log WHERE image_id = pg_temp.i(copy) $$;

SET client_min_messages = notice;
SELECT pg_temp.ok('the down file holds the body this change was made from', (SELECT left(md5(prosrc), 12) = 'b7af48a171af' FROM pg_proc
  WHERE oid = 'public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)'::regprocedure));
SELECT pg_temp.photo(11, '2030-05-01 10:00:00+00', 'archive', 'A1.jpg', 9000, 3), pg_temp.photo(12, '2030-05-01 10:00:00+00', 'upload', 'A1.jpg', 100, 0);
SELECT pg_temp.reading(5001, 12, '{"part_key": "body.floor", "state": "worn"}');
SELECT pg_temp.ok('before: the copy a part reading stands on was the one to be hidden',
  public.flag_cross_sweep_moment_duplicates(pg_temp.i(9001), NULL, true) -> 'moments' -> 0 ->> 'keeper' = pg_temp.i(11)::text);

-- a body nobody recorded is not overwritten
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION public.flag_cross_sweep_moment_duplicates(p_vehicle_id uuid, p_day date DEFAULT NULL, p_dry_run boolean DEFAULT false, p_max_groups integer DEFAULT 25)
 RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RETURN '{"someone": "else"}'; END $$;
\set ON_ERROR_STOP off
\i supabase/migrations/20261231234700_photo_copy_keep_rule.sql
ROLLBACK;
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SELECT pg_temp.ok('a live body this change was not made from stops the migration',
  to_regprocedure('public.vehicle_images_in_use(uuid,uuid[])') IS NULL AND public.flag_cross_sweep_moment_duplicates(NULL) ? 'someone');
SET client_min_messages = warning;
\i supabase/rollbacks/20261231234700_photo_copy_keep_rule_down.sql
\i supabase/migrations/20261231234700_photo_copy_keep_rule.sql
CREATE TEMP TABLE first_body AS SELECT oid, prosrc, proacl::text AS acl FROM pg_proc WHERE proname IN ('flag_cross_sweep_moment_duplicates', 'vehicle_images_in_use', 'revert_duplicate_image_run');
\i supabase/migrations/20261231234700_photo_copy_keep_rule.sql
SET client_min_messages = notice;
SELECT pg_temp.ok('applying it again changes nothing', (SELECT count(*) = 3 AND bool_and(p.prosrc = f.prosrc AND p.proacl::text = f.acl)
  FROM first_body f JOIN pg_proc p USING (oid)));

-- 1. the same shot -------------------------------------------------------------------------------------------------------
SELECT pg_temp.photo(21, '2030-05-02 10:00:10.512345+00', 'library', NULL, 5000), pg_temp.photo(22, '2030-05-02 10:00:10.512345+00', 'disk', 'B1.HEIC', 3000);
SELECT pg_temp.run(2);
SELECT pg_temp.ok('one stored fraction in two imports is one shot; a missing name does not speak against it', pg_temp.marks(2) = '22>21');
SELECT pg_temp.ok('the log says that a name was missing', pg_temp.why(22) LIKE 'moment=2030-05-02T10:00:10.512345Z;gap_ms=0;names=missing / %');

SELECT pg_temp.photo(31, '2030-05-03 10:00:10.700+00', 'library', 'C1.jpg', 5000), pg_temp.photo(32, '2030-05-03 10:00:11+00', 'archive', 'C1.HEIC', 3000);
SELECT pg_temp.run(3);
SELECT pg_temp.ok('a shot stored 0.3 s before the camera''s second is found across the second', pg_temp.marks(3) = '32>31' AND pg_temp.why(32) LIKE '%;gap_ms=300;names=agree / %');

SELECT pg_temp.photo(41, '2030-05-04 10:00:10.400+00', 'library', 'D1.jpg', 5000), pg_temp.photo(42, '2030-05-04 10:00:10+00', 'archive', 'D1.jpg', 3000),
       pg_temp.photo(43, '2030-05-04 10:00:20.100+00', 'library', 'D2.jpg', 5000), pg_temp.photo(44, '2030-05-04 10:00:21+00', 'archive', 'D3.jpg', 3000),
       pg_temp.photo(45, '2030-05-04 10:00:30.100+00', 'library', NULL, 5000), pg_temp.photo(46, '2030-05-04 10:00:31+00', 'archive', NULL, 3000),
       pg_temp.photo(47, '2030-05-04 10:00:50.600+00', 'library', 'D5.jpg', 5000), pg_temp.photo(48, '2030-05-04 10:00:51+00', 'archive', 'D6.jpg', 3000),
       pg_temp.photo(49, '2030-05-04 10:00:51+00', 'upload', 'D6.jpg', 200);
SELECT pg_temp.run(4);
SELECT pg_temp.ok('the second it is stored in counts too; a second out of reach does not, and another shot close by does not stop a pair', pg_temp.marks(4) = '42>41 49>48');

SELECT pg_temp.photo(51, '2030-05-05 10:00:10.200+00', 'library', NULL), pg_temp.photo(52, '2030-05-05 10:00:10.700+00', 'library', NULL),
       pg_temp.photo(53, '2030-05-05 10:00:10+00', 'archive', NULL), pg_temp.photo(54, '2030-05-05 10:00:10+00', 'upload', NULL);
SELECT pg_temp.ok('a burst: one second with two candidates is left alone and counted', (pg_temp.run(5) ->> 'groups_skipped_ambiguous')::int = 1 AND pg_temp.marks(5) = 'none');

SELECT pg_temp.photo(61, '2030-05-06 10:00:10+00', 'archive', 'E1.jpg'), pg_temp.photo(62, '2030-05-06 10:00:10+00', 'upload', 'E1 (1).jpg'),
       pg_temp.photo(63, '2030-05-06 10:00:20.300+00', 'library', 'E2.jpg'), pg_temp.photo(64, '2030-05-06 10:00:20.300+00', 'disk', 'E3.jpg');
SELECT pg_temp.ok('names that disagree are never one shot, at a whole second or at a fraction', (pg_temp.run(6) ->> 'groups_skipped_ambiguous')::int = 2 AND pg_temp.marks(6) = 'none');

SELECT pg_temp.photo(71, '2030-05-07 10:00:10.250+00', 'library', NULL, 700), pg_temp.photo(72, '2030-05-07 10:00:10.250+00', 'library', NULL, 700),
       pg_temp.photo(73, '2030-05-07 10:00:20.250+00', 'library', NULL, 700), pg_temp.photo(74, '2030-05-07 10:00:20.250+00', 'library', NULL, 701),
       pg_temp.photo(75, '2030-05-07 10:00:30.250+00', 'library', NULL, NULL), pg_temp.photo(76, '2030-05-07 10:00:30.250+00', 'library', NULL, NULL),
       pg_temp.photo(77, '2030-05-07 10:00:40.700+00', 'library', 'E4.jpg', 700), pg_temp.photo(78, '2030-05-07 10:00:41+00', 'library', 'E4.jpg', 700);
SELECT pg_temp.ok('one import twice: only the same stored time and the same known size', (pg_temp.run(7) ->> 'groups_skipped_ambiguous')::int = 3 AND pg_temp.marks(7) = '71>72');

-- 2. the one something stands on stays (12, 82 .. are the small, unscored copies; the other one would win on score) -------
SELECT pg_temp.reading(5002, 11, '{"components_seen": ["floor"]}'), pg_temp.reading(5003, 11, '{"scene": "x"}');
SELECT pg_temp.run(1);
SELECT pg_temp.ok('a part reading keeps its photo, whatever the other copy carries, and the log names the reading', pg_temp.marks(1) = '11>12'
  AND pg_temp.why(11) LIKE '%that one stays: part_reading vehicle_observations:' || pg_temp.i(5001));

SELECT pg_temp.photo(c * 10 + 1, '2030-05-08 10:00:00+00', 'archive', 'F.jpg', 9000, 3), pg_temp.photo(c * 10 + 2, '2030-05-08 10:00:00+00', 'upload', 'F.jpg', 100)
  FROM generate_series(8, 26) c;
SELECT pg_temp.question(6008, 8, 'answered', '{}', jsonb_build_object('image_id', pg_temp.i(82))),
       pg_temp.question(6009, 9, 'answered', '{}', jsonb_build_object('image_ids', jsonb_build_array(pg_temp.i(92)))),
       pg_temp.question(6010, 10, 'answered', jsonb_build_object('chosen_because', jsonb_build_array(jsonb_build_object('image_id', pg_temp.i(102), 'day', 1))), '{"outcome": "x"}'),
       pg_temp.question(6011, 11, 'answered', jsonb_build_object('cited_image_ids', jsonb_build_array(pg_temp.i(112))), '{"outcome": "x"}'),
       pg_temp.question(6012, 12, 'pending', jsonb_build_object('candidate_image_ids', jsonb_build_array(pg_temp.i(122), pg_temp.i(7777)))),
       pg_temp.question(6013, 13, 'claimed', jsonb_build_object('candidate_image_ids', '[]'::jsonb, 'chosen_because', jsonb_build_array(jsonb_build_object('image_id', upper(pg_temp.i(132)::text))))),
       pg_temp.question(6014, 14, 'pending', jsonb_build_object('cited_image_ids', jsonb_build_array(pg_temp.i(142)))),
       pg_temp.question(6020, 20, 'answered', jsonb_build_object('candidate_image_ids', jsonb_build_array(pg_temp.i(7777), pg_temp.i(202))), jsonb_build_object('image_id', pg_temp.i(7777)));
INSERT INTO public.image_observations(id, image_id, is_active, agent_version, confidence_basis) VALUES (pg_temp.i(6015), pg_temp.i(152), true, 'reviewed_image_analysis_v1', '{"reviewed_image_analysis_v1": {}}');
UPDATE public.vehicle_images SET is_primary = true WHERE id = pg_temp.i(162); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
SELECT pg_temp.reading(6017, 172, '{"components_seen": ["hood"]}'), pg_temp.reading(6016, 171, '{"scene": "x"}'), pg_temp.reading(6025, 171, '{"scene": "y"}'), pg_temp.reading(6007, 82, '{"components_seen": ["hood"]}');
SELECT pg_temp.run(c) FROM generate_series(8, 17) c;
SELECT pg_temp.run(20);
SELECT pg_temp.ok('the photo a question was answered from stays, named alone or in a list', pg_temp.marks(8) = '81>82' AND pg_temp.marks(9) = '91>92'
  AND pg_temp.why(81) LIKE '%stays: answered_question evidence_judgment_requests:' || pg_temp.i(6008));
SELECT pg_temp.ok('so does the photo an answered question was chosen for, and one it cites', pg_temp.marks(10) = '101>102' AND pg_temp.marks(11) = '111>112');
SELECT pg_temp.ok('and every other photo it was asked on, answered from or not: a reader drops the whole answer when one of them goes', pg_temp.marks(20) = '201>202'
  AND pg_temp.why(201) LIKE '%stays: answered_question evidence_judgment_requests:' || pg_temp.i(6020));
SELECT pg_temp.ok('an open question holds every photo it may be answered from, was chosen for or cites', pg_temp.marks(12) = '121>122' AND pg_temp.marks(13) = '131>132'
  AND pg_temp.marks(14) = '141>142' AND pg_temp.why(121) LIKE '%stays: open_question evidence_judgment_requests:' || pg_temp.i(6012));
SELECT pg_temp.ok('an active reviewed reading and the cover stay', pg_temp.marks(15) = '151>152' AND pg_temp.marks(16) = '161>162'
  AND pg_temp.why(151) LIKE '%reviewed_reading image_observations:' || pg_temp.i(6015) AND pg_temp.why(161) LIKE '%cover vehicle_images:' || pg_temp.i(162));
SELECT pg_temp.ok('with nothing that must stay, the copy that lists components stays', pg_temp.marks(17) = '171>172' AND pg_temp.why(171) LIKE '%components_reading%' || pg_temp.i(6017));

-- 3. what no longer stands, or stands elsewhere, holds nothing: the better scored copy stays -------------------------------
SELECT pg_temp.reading(6018, 182, '{"part_key": "body.floor"}', false), pg_temp.reading(6019, 192, '{"part_key": "body.floor"}', true, 77),
       pg_temp.reading(6022, 222, '{"components_seen": []}'), pg_temp.reading(6023, 221, '{"part_key": " "}');
SELECT pg_temp.question(6021, 21, 'withdrawn', jsonb_build_object('chosen_because', jsonb_build_array(jsonb_build_object('image_id', pg_temp.i(212))))),
       pg_temp.question(6024, 21, 'cancelled', jsonb_build_object('candidate_image_ids', jsonb_build_array(pg_temp.i(212))));
SELECT pg_temp.photo(311, '2030-05-08 10:00:00+00', 'archive', 'F.jpg', 9000, 3), pg_temp.photo(312, '2030-05-08 10:00:00+00', 'upload', 'F.jpg', 100);
INSERT INTO public.image_observations(image_id, is_active, agent_version, confidence_basis) VALUES (pg_temp.i(312), false, 'reviewed_image_analysis_v1', '{"reviewed_image_analysis_v1": {}}'),
  (pg_temp.i(312), true, 'some_other_reader', '{"basis": 1}');
SELECT pg_temp.run(c) FROM unnest(ARRAY[18, 19, 21, 22, 31]) c;
SELECT pg_temp.ok('a reviewed reading that was withdrawn holds nothing', pg_temp.marks(31) = '312>311');
SELECT pg_temp.ok('a superseded reading and a reading of another car hold nothing', pg_temp.marks(18) = '182>181' AND pg_temp.marks(19) = '192>191');
SELECT pg_temp.ok('a question that was taken back holds nothing', pg_temp.marks(21) = '212>211');
SELECT pg_temp.ok('an empty list of components and a blank part key name nothing', pg_temp.marks(22) = '222>221' AND pg_temp.why(222) LIKE '%other_reading%');

-- 4. components never hold a photo in place; two photos that must stay do ---------------------------------------------------
SELECT pg_temp.reading(6231, 231, '{"components_seen": ["hood"]}'), pg_temp.reading(6232, 232, '{"components_seen": ["hood"]}'), pg_temp.reading(6233, 232, '{"scene": "x"}');
SELECT pg_temp.run(23);
SELECT pg_temp.ok('both copies list components: one is marked, and the one more readings stand on stays', pg_temp.marks(23) = '231>232');
SELECT pg_temp.reading(6241, 241, '{"part_key": "body.floor"}'), pg_temp.question(6242, 24, 'pending', jsonb_build_object('candidate_image_ids', jsonb_build_array(pg_temp.i(242))));
SELECT pg_temp.photo(243, '2030-05-08 10:00:00+00', 'disk', 'F.jpg', 50);
SELECT pg_temp.run(24) AS held \gset
SELECT pg_temp.ok('two that must stay: nothing in the set is marked and the set is returned with both reasons', pg_temp.marks(24) = 'none'
  AND (:'held')::jsonb ->> 'rows_marked' = '0' AND (:'held')::jsonb ->> 'groups_held' = '1' AND (:'held')::jsonb -> 'run_id' = 'null'::jsonb
  AND jsonb_array_length((:'held')::jsonb -> 'held' -> 0 -> 'photos') = 3
  AND (:'held')::text LIKE '%part_reading vehicle_observations:' || pg_temp.i(6241) || '%' AND (:'held')::text LIKE '%open_question evidence_judgment_requests:' || pg_temp.i(6242) || '%');

SELECT pg_temp.photo(244, '2030-05-08 10:01:00+00', 'disk', 'F2.jpg', 50), pg_temp.photo(245, '2030-05-08 10:01:00+00', 'upload', 'F2.jpg', 40);
SELECT pg_temp.run(24, NULL, 1);
SELECT pg_temp.ok('a set that is held does not stop the sets behind it', pg_temp.marks(24) = '245>244');

SELECT pg_temp.photo(c * 10 + 1, '2030-05-08 10:00:00+00', 'archive', 'F.jpg', 9000, 3), pg_temp.photo(c * 10 + 2, '2030-05-08 10:00:00+00', 'upload', 'F.jpg', 100)
  FROM generate_series(32, 34) c;
UPDATE public.vehicle_images SET vision_gate_status = 'pending' WHERE id IN (pg_temp.i(321), pg_temp.i(331), pg_temp.i(341), pg_temp.i(342)); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
SELECT pg_temp.reading(6321, 321, '{"components_seen": ["hood"]}'), pg_temp.reading(6331, 331, '{"part_key": "body.floor"}'), pg_temp.reading(6341, 341, '{"part_key": "body.floor"}');
SELECT pg_temp.run(32), pg_temp.run(34);
SELECT pg_temp.ok('the copy a visitor sees stays before one that is not shown', pg_temp.marks(32) = '321>322');
SELECT pg_temp.run(33) AS dark \gset
SELECT pg_temp.ok('the one that must stay is not shown and the other is: nothing is marked, the set is returned', pg_temp.marks(33) = 'none'
  AND (:'dark')::jsonb ->> 'groups_held' = '1' AND (:'dark')::jsonb -> 'held' -> 0 -> 'photos' -> 1 ->> 'shown' = 'true');
SELECT pg_temp.ok('neither is shown: the one that must stay stays', pg_temp.marks(34) = '342>341');

SELECT pg_temp.photo(c * 10 + 1, '2030-05-08 10:00:00+00', 'archive', 'F.jpg', 9000, 3), pg_temp.photo(c * 10 + 2, '2030-05-08 10:00:00+00', 'upload', 'F.jpg', 100)
  FROM generate_series(35, 36) c;
SELECT pg_temp.reading(6351, 351, '{"components_seen": ["hood"]}'), pg_temp.reading(6352, 352, '{"text": "that is the other car"}'),
       pg_temp.reading(6361, 361, '{"part_key": "body.floor"}'), pg_temp.reading(6362, 362, '{"text": "mine"}');
UPDATE public.vehicle_observations SET source_id = '00000000-0000-4000-8000-000000000602' WHERE id IN (pg_temp.i(6352), pg_temp.i(6362)); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
SELECT pg_temp.run(35), pg_temp.run(36);
SELECT pg_temp.ok('what the owner says about a photo keeps it, and beside a part reading nothing is marked', pg_temp.marks(35) = '351>352'
  AND pg_temp.why(351) LIKE '%stays: owner_statement vehicle_observations:' || pg_temp.i(6352) AND pg_temp.marks(36) = 'none');

-- 5. the reasons themselves, for any reader ---------------------------------------------------------------------------------
SELECT pg_temp.reading(6251, 251, '{"part_key": "body.floor", "components_seen": ["floor"]}'), pg_temp.reading(6252, 251, '{"scene": "x"}'),
       pg_temp.question(6253, 25, 'answered', '{"chosen_because": "not a list"}', jsonb_build_object('image_id', pg_temp.i(251)));
INSERT INTO public.observation_witnesses(observation_id, image_id, witness_role) VALUES (pg_temp.i(6251), pg_temp.i(251), 'context');
SELECT pg_temp.ok('one row per reason, each with the row that gives it; a photo nothing stands on returns none',
  (SELECT string_agg(pg_temp.n(image_id) || ' ' || holds || ' ' || pg_temp.n(row_id) || ' ' || must_stay, ', ' ORDER BY holds, row_id)
     FROM public.vehicle_images_in_use(pg_temp.i(9025), ARRAY[pg_temp.i(251), pg_temp.i(252), pg_temp.i(251), NULL]))
  = '251 answered_question 6253 true, 251 other_reading 6252 false, 251 part_reading 6251 true');
SELECT pg_temp.ok('no photos asked, nothing returned', NOT EXISTS (SELECT 1 FROM public.vehicle_images_in_use(pg_temp.i(9025), NULL)));

-- 6. one day, and across midnight -------------------------------------------------------------------------------------------
SELECT pg_temp.photo(271, '2030-06-01 23:59:59.700+00', 'library', 'G1.jpg', 900), pg_temp.photo(272, '2030-06-02 00:00:00+00', 'archive', 'G1.jpg', 100),
       pg_temp.photo(273, '2030-06-02 12:00:00+00', 'library', 'G2.jpg', 900), pg_temp.photo(274, '2030-06-02 12:00:00+00', 'archive', 'G2.jpg', 100),
       pg_temp.photo(275, '2030-06-02 00:00:01+00', 'library', 'G3.jpg', 900), pg_temp.photo(276, '2030-06-02 00:00:01+00', 'archive', 'G3.jpg', 100),
       pg_temp.photo(281, '2030-06-01 23:59:59.700+00', 'library', 'G1.jpg', 900), pg_temp.photo(282, '2030-06-02 00:00:00+00', 'archive', 'G1.jpg', 100),
       pg_temp.photo(283, '2030-06-01 12:00:00+00', 'library', 'G2.jpg', 900), pg_temp.photo(284, '2030-06-01 12:00:00+00', 'archive', 'G2.jpg', 100);
SELECT pg_temp.run(27, '2030-06-01'), pg_temp.run(28, '2030-06-02');
SELECT pg_temp.ok('a shot across midnight is found from either day, and only that day is touched', pg_temp.marks(27) = '272>271' AND pg_temp.marks(28) = '282>281');

-- 7. a dry run writes nothing; a call is bounded; every mark is logged; the undo takes a run back -----------------------------
SELECT pg_temp.photo(290 + g, '2030-07-01 10:00:00+00'::timestamptz + make_interval(mins => g / 2)::interval || '', CASE WHEN g % 2 = 0 THEN 'archive' ELSE 'upload' END, 'H' || g / 2, 1000 - g) FROM generate_series(0, 5) g;
UPDATE public.vehicle_images SET vehicle_id = pg_temp.i(9029) WHERE id IN (SELECT pg_temp.i(290 + g) FROM generate_series(0, 5) g); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
SELECT count(*) AS logged FROM public.capture_exact_copy_log \gset
SELECT public.flag_cross_sweep_moment_duplicates(pg_temp.i(9029), NULL, true, NULL) AS dry \gset
SELECT pg_temp.ok('a dry run names what stays, what goes and why, and writes nothing', (:'dry')::jsonb ->> 'groups_collapsible' = '3'
  AND (:'dry')::jsonb -> 'moments' -> 0 -> 'duplicates' -> 0 ->> 'id' = pg_temp.i(291)::text AND (:'dry')::jsonb -> 'moments' -> 0 ->> 'keeper' = pg_temp.i(290)::text
  AND pg_temp.marks(29) = 'none' AND (SELECT count(*) = :logged FROM public.capture_exact_copy_log));
SELECT pg_temp.run(29, NULL, 2) AS first \gset
SELECT pg_temp.run(29, NULL, 2) AS second \gset
SELECT pg_temp.ok('a call marks at most the sets it is given and the calls end at zero', (:'first')::jsonb ->> 'rows_marked' = '2' AND (:'second')::jsonb ->> 'rows_marked' = '1'
  AND pg_temp.run(29, NULL, 2) ->> 'rows_marked' = '0' AND pg_temp.marks(29) = '291>290 293>292 295>294');
SELECT pg_temp.ok('one log row per mark, with the row as it was', (SELECT count(*) = 2 AND bool_and(writer = 'flag_cross_sweep_moment_duplicates' AND matched_on = 'capture_moment'
    AND before_image ->> 'is_duplicate' = 'false' AND before_image ->> 'id' = image_id::text AND vehicle_id = pg_temp.i(9029) AND kept_vehicle_id = pg_temp.i(9029) AND actor IS NULL)
  FROM public.capture_exact_copy_log WHERE run_id = ((:'first')::jsonb ->> 'run_id')::uuid));
SELECT public.revert_duplicate_image_run(((:'first')::jsonb ->> 'run_id')::uuid, pg_temp.i(700), 200) AS undone \gset
SELECT pg_temp.ok('the undo takes back that run and only that run', (:'undone')::jsonb ->> 'restored' = '2' AND (:'undone')::jsonb ->> 'remaining' = '0' AND pg_temp.marks(29) = '295>294'
  AND (SELECT bool_and(NOT is_duplicate AND duplicate_of IS NULL AND is_primary IS FALSE) FROM public.vehicle_images WHERE id IN (pg_temp.i(291), pg_temp.i(293))));
SELECT pg_temp.ok('and leaves who undid it', (SELECT bool_and(reverted_at IS NOT NULL AND reverted_by = pg_temp.i(700)) FROM public.capture_exact_copy_log WHERE run_id = ((:'first')::jsonb ->> 'run_id')::uuid));

-- 8. which rows are looked at is as before ----------------------------------------------------------------------------------
SELECT pg_temp.photo(300 + g, '2030-08-01 10:00:00+00', 'import' || g, 'J.jpg', 1000 - g) FROM generate_series(0, 6) g;
UPDATE public.vehicle_images SET is_external = true WHERE id = pg_temp.i(300); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
UPDATE public.vehicle_images SET is_superseded = true WHERE id = pg_temp.i(301); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
UPDATE public.vehicle_images SET vision_gate_status = 'rejected' WHERE id = pg_temp.i(302); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
UPDATE public.vehicle_images SET vision_gate_status = 'review_needed' WHERE id = pg_temp.i(303); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
SELECT pg_temp.run(30);
SELECT pg_temp.ok('a listing''s photo, a replaced one and a rejected one take no part', pg_temp.marks(30) = '303>304 305>304 306>304');

-- 9. rights, the log's shape, and the way back --------------------------------------------------------------------------------
SELECT pg_temp.ok('service role only', (SELECT bool_and(has_function_privilege('service_role', f, 'execute') AND NOT has_function_privilege('anon', f, 'execute')
    AND NOT has_function_privilege('authenticated', f, 'execute'))
  FROM unnest(ARRAY['public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)', 'public.vehicle_images_in_use(uuid,uuid[])']) f));
DO $$ BEGIN
  BEGIN
    INSERT INTO public.capture_exact_copy_log(run_id, image_id, original_id, prior, signature, writer, matched_on, match_value, before_image)
    VALUES (gen_random_uuid(), pg_temp.i(1), pg_temp.i(2), '{}', 's', 'flag_cross_sweep_moment_duplicates', 'capture_moment', 'm', '{}');
    RAISE EXCEPTION 'not ok: a mark without a reason was logged';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'ok: a mark without a reason is refused by the log';
  END;
END $$;
SELECT pg_temp.run(26) AS last \gset
SET client_min_messages = warning;
\i supabase/rollbacks/20261231234700_photo_copy_keep_rule_down.sql
SET client_min_messages = notice;
SELECT public.revert_duplicate_image_run(((:'last')::jsonb ->> 'run_id')::uuid, pg_temp.i(700), 200) AS after_down \gset
SELECT pg_temp.ok('the way back restores the earlier writer, drops the helper, and marks stay undoable', to_regprocedure('public.vehicle_images_in_use(uuid,uuid[])') IS NULL
  AND (SELECT left(md5(prosrc), 12) = 'b7af48a171af' FROM pg_proc WHERE oid = 'public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)'::regprocedure)
  AND (:'after_down')::jsonb ->> 'restored' = '1' AND pg_temp.marks(26) = 'none');
\echo 'test_photo_copy_keep_rule: all assertions passed'
