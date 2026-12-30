-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261230234600_builder_history_evidence_once (empty disposable PG17; scripts/ci/run-db-contracts.sh runs it).
-- Starts from the people, cars and evidence of test_profile_read_functions_v1.sql and production's two bodies (from the undo file).
-- Asserts, for every person in the fixture and one with nothing: the reader returns the same jsonb before and after, to the account,
-- to a visitor and to the service role; so does the ownership class; the reader names the evidence function once; the new function is
-- closed to anon and authenticated and the reader's grants are kept; applying twice is safe; a body someone changed is refused; the
-- undo restores the three bodies. One account has 5,200 filed photos and another 78, so both sides of the 5,000 line are compared, with and without a
-- position, copies and replaced ones.
\set ON_ERROR_STOP on
\ir test_profile_read_functions_v1.sql
CREATE TYPE public.profile_evidence_key AS (x integer);  -- the undo file drops both; this only gives it something to drop
CREATE FUNCTION public._profile_ownership_class_of_v1(public.profile_evidence_key[]) RETURNS integer LANGUAGE sql AS 'SELECT 1';
\ir revert_20261230234600_builder_history_evidence_once.sql

ALTER TABLE public.vehicle_images ADD COLUMN IF NOT EXISTS latitude numeric, ADD COLUMN IF NOT EXISTS longitude numeric,
  ADD COLUMN IF NOT EXISTS image_url text, ADD COLUMN IF NOT EXISTS is_duplicate boolean;
-- 5,200 more filed photos for one account and 78 for a second, over the same vehicles: a third without a position, some copies, some replaced, some unfiled.
INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at, created_at, latitude, longitude, image_url, is_duplicate, is_superseded)
SELECT coalesce(n.id, u.id), CASE WHEN g <= n.total * 26 / 27 THEN u.cars[1 + g % cardinality(u.cars)] END, CASE WHEN g % 5 > 0 THEN '2026-01-01'::timestamptz + g * interval '1 minute' END,
       '2026-02-01'::timestamptz + g * interval '1 minute', CASE WHEN g % 3 > 0 THEN 36 END, CASE WHEN g % 3 > 0 THEN -115 END,
       CASE WHEN g % 7 > 0 THEN 'https://example.test/' || g ELSE ' ' END,
       (ARRAY[true, false, NULL])[1 + g % 11 % 3], CASE WHEN g % 13 = 0 THEN true END
  FROM (SELECT user_id AS id, array_agg(DISTINCT vehicle_id) AS cars FROM public.vehicle_images WHERE vehicle_id IS NOT NULL
         GROUP BY 1 ORDER BY count(DISTINCT vehicle_id) DESC, 1 LIMIT 1) u,
       (VALUES (NULL::uuid, 5400), ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', 81)) n(id, total), generate_series(1, n.total) g;
CREATE TABLE public.bh_people AS
  SELECT id FROM public.profiles UNION SELECT user_id FROM public.vehicle_images WHERE user_id IS NOT NULL
  UNION SELECT '99999999-9999-4999-8999-999999999999'::uuid;
CREATE FUNCTION public.bh_read(p_id uuid, p_view text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('test.auth_uid', CASE p_view WHEN 'own' THEN p_id::text ELSE '' END, true);
  PERFORM set_config('test.auth_role', CASE p_view WHEN 'own' THEN 'authenticated' WHEN 'service' THEN 'service_role' ELSE 'anon' END, true);
  RETURN public.profile_vehicle_relationships_read_v1(p_id)::text;
END $$;
CREATE VIEW public.bh_now AS
  SELECT p.id, v.view, public.bh_read(p.id, v.view) AS doc,
         (SELECT jsonb_agg(to_jsonb(c) ORDER BY c.vehicle_id) FROM public._profile_ownership_class_v1(p.id) c) AS classes,
         (SELECT jsonb_agg(to_jsonb(e) ORDER BY to_jsonb(e)::text) FROM public._profile_vehicle_evidence_v1(p.id, NULL) e) AS evidence,
         (SELECT jsonb_agg(to_jsonb(e) ORDER BY to_jsonb(e)::text) FROM public._profile_vehicle_evidence_v1(p.id, (SELECT min(vehicle_id::text)::uuid FROM public.vehicle_images WHERE user_id = p.id)) e) AS one_car
    FROM public.bh_people p CROSS JOIN (VALUES ('own'), ('visitor'), ('service')) v(view);
CREATE TABLE public.bh_before AS SELECT * FROM public.bh_now;
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = 'profile_vehicle_relationships_read_v1') = '735a02a336aef1e7a7b055b545684578', 'starts from production''s reader';
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = '_profile_ownership_class_v1') = '411ebc4e5a39b44e1e27548baff6de9e', 'starts from production''s class';
  ASSERT (SELECT count(DISTINCT c ->> 'ownership_class') FROM public.bh_before, jsonb_array_elements(classes) c) >= 3, 'the fixture has several classes';
  ASSERT (SELECT count(*) FROM (SELECT 1 FROM public.vehicle_images WHERE vehicle_id IS NOT NULL GROUP BY user_id HAVING count(*) > 5000) x) = 1
     AND (SELECT count(*) FROM (SELECT 1 FROM public.vehicle_images WHERE vehicle_id IS NOT NULL GROUP BY user_id HAVING count(*) <= 5000) x) > 0, 'both library sizes';
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = '_profile_vehicle_evidence_v1') = '1a7f7891a271eae5e1933deb7ac24504', 'starts from production''s evidence';
END $$;

\ir ../migrations/20261230234600_builder_history_evidence_once.sql
\ir ../migrations/20261230234600_builder_history_evidence_once.sql
DO $$
DECLARE v_src text := (SELECT prosrc FROM pg_proc WHERE proname = 'profile_vehicle_relationships_read_v1');
BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.bh_before b JOIN public.bh_now n USING (id, view)
                      WHERE b.doc IS DISTINCT FROM n.doc OR b.classes IS DISTINCT FROM n.classes
                             OR b.evidence IS DISTINCT FROM n.evidence OR b.one_car IS DISTINCT FROM n.one_car), 'same answer for every person and view';
  ASSERT (SELECT count(*) FROM regexp_matches(v_src, 'FROM public\._profile_vehicle_evidence_v1\(', 'g')) = 1, 'the evidence is read once';
  ASSERT position('_profile_ownership_class_v1(' IN v_src) = 0, 'and not again through the class';
  ASSERT NOT has_function_privilege('anon', 'public._profile_ownership_class_of_v1(public.profile_evidence_key[])', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public._profile_ownership_class_of_v1(public.profile_evidence_key[])', 'EXECUTE'), 'internal';
  ASSERT has_function_privilege('anon', 'public.profile_vehicle_relationships_read_v1(uuid)', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public._profile_ownership_class_v1(uuid)', 'EXECUTE'), 'grants kept';
END $$;

\ir revert_20261230234600_builder_history_evidence_once.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = 'profile_vehicle_relationships_read_v1') = '735a02a336aef1e7a7b055b545684578', 'reader restored';
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = '_profile_ownership_class_v1') = '411ebc4e5a39b44e1e27548baff6de9e', 'class restored';
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE proname = '_profile_vehicle_evidence_v1') = '1a7f7891a271eae5e1933deb7ac24504', 'evidence restored';
  ASSERT to_regtype('public.profile_evidence_key') IS NULL, 'type gone';
END $$;

CREATE OR REPLACE FUNCTION public.profile_vehicle_relationships_read_v1(p_user_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS 'SELECT NULL::jsonb';
-- In a transaction the guard's error stops the rest; had it let the file through, COMMIT would keep the replacement.
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20261230234600_builder_history_evidence_once.sql
COMMIT;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT prosrc FROM pg_proc WHERE proname = 'profile_vehicle_relationships_read_v1') = 'SELECT NULL::jsonb', 'a changed body is refused';
END $$;
