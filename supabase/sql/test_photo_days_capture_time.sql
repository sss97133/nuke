-- Contract: 20261230144500_photo_days_need_a_capture_time.sql. A photo without a capture time is on no day: the calendar counts what the day it opens lists,
-- for its person and for a visitor. Runs test_person_public_days.sql first (its people, cars and photos), then the stored calendar again.
-- Fixture rows only, in a disposable database named dm_refinement_<name>; run from the repo root. -- ALLOW_RAW_TESTIMONY_WRITE
\ir test_person_public_days.sql
SELECT pg_temp.sign_in(NULL);
\ir ../migrations/20261230130712_person_public_days.sql

-- 6 June: one photo with a time, and one that only arrived that day. 7 June: nothing but one that arrived. 8 June: one that arrived, whose time comes later.
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, image_url, taken_at, created_at, latitude, longitude, in_gallery) VALUES
  (pg_temp.k(801), pg_temp.k(1), pg_temp.k(101), 'https://fixture.invalid/801', '2026-06-06 18:00', '2026-07-01', 36, -115, true),
  (pg_temp.k(802), pg_temp.k(1), pg_temp.k(101), 'https://fixture.invalid/802', NULL, '2026-06-06 19:00', 36, -115, true),
  (pg_temp.k(803), pg_temp.k(1), pg_temp.k(101), 'https://fixture.invalid/803', NULL, '2026-06-07 19:00', NULL, NULL, true),
  (pg_temp.k(804), pg_temp.k(1), NULL,           'https://fixture.invalid/804', NULL, '2026-06-08 19:00', 36, -115, true);
CREATE FUNCTION pg_temp.june(who integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce((SELECT (x ->> 'photos')::int FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x WHERE x ->> 'day' = d.day), 0) || '/' || pg_temp.listed(1, d.day::date), ' ' ORDER BY d.day)
    FROM (VALUES ('2026-06-06'), ('2026-06-07'), ('2026-06-08')) d (day) $$;
CREATE FUNCTION pg_temp.june_for(who integer, r text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE got text; BEGIN PERFORM pg_temp.sign_in(who, r); got := pg_temp.june(1); PERFORM pg_temp.sign_in(NULL); RETURN got; END $$;
CREATE TEMP TABLE days_before AS SELECT d.* FROM public.photo_days(pg_temp.k(1)) d;
SELECT public.person_public_days_refresh();
SELECT pg_temp.ok('before: counted on the day they arrived, not listed (counted/listed)', pg_temp.june_for(1, NULL) = '2/1 1/0 1/0' AND pg_temp.june_for(NULL, 'anon') = '2/1 1/0 0/0');

\ir ../migrations/20261230144500_photo_days_need_a_capture_time.sql
SELECT public.person_public_days_refresh();
SELECT pg_temp.ok('a count is its list, for the person', pg_temp.june_for(1, NULL) = '1/1 0/0 0/0');
SELECT pg_temp.ok('and for a visitor', pg_temp.june_for(NULL, 'anon') = '1/1 0/0 0/0');
SELECT pg_temp.ok('the day itself has the same photos as the calendar', (SELECT array_agg(image_id) = ARRAY[pg_temp.k(801)] FROM public.photo_days(pg_temp.k(1), '2026-06-06')) AND NOT EXISTS (SELECT 1 FROM public.photo_days(pg_temp.k(1), '2026-06-07')));
SELECT pg_temp.ok('nothing else moved', NOT EXISTS (SELECT * FROM days_before b WHERE EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.id = b.image_id AND i.taken_at IS NOT NULL) EXCEPT SELECT * FROM public.photo_days(pg_temp.k(1)))
  AND NOT EXISTS (SELECT * FROM public.photo_days(pg_temp.k(1)) EXCEPT SELECT * FROM days_before));
UPDATE public.vehicle_images SET taken_at = '2026-06-05 18:00' WHERE id = pg_temp.k(804);
SELECT pg_temp.ok('a photo that gets its time is on that day', (SELECT day = '2026-06-05' FROM public.photo_days(pg_temp.k(1)) WHERE image_id = pg_temp.k(804)));

-- The plan: the person's time index is still read alone. (Vacuumed, as live: otherwise an index-only scan has no advantage to show.)
VACUUM public.vehicle_images;
SET enable_seqscan = off;
CREATE FUNCTION pg_temp.day_plan() RETURNS text LANGUAGE plpgsql AS $$ DECLARE l text; o text := ''; BEGIN
  FOR l IN EXECUTE 'EXPLAIN ' || (SELECT regexp_replace(regexp_replace(prosrc, '\mp_user\M', quote_literal(pg_temp.k(1)) || '::uuid', 'g'), '\mp_day\M', 'NULL::date', 'g') FROM pg_proc WHERE proname = 'photo_days') LOOP o := o || l || E'\n'; END LOOP; RETURN o; END $$;
SELECT pg_temp.ok('no photo is opened to know its time', (SELECT p ~ 'Index Only Scan using idx_vehicle_images_capture_ledger on vehicle_images vi' AND p !~ '(Seq Scan|Index Scan using \S+|Bitmap Heap Scan) on vehicle_images vi' FROM pg_temp.day_plan() p));
RESET enable_seqscan;

-- A second apply, a moved-on body, the rollback.
CREATE TEMP TABLE once AS SELECT prosrc, proacl::text AS acl FROM pg_proc WHERE proname = 'photo_days';
\ir ../migrations/20261230144500_photo_days_need_a_capture_time.sql
SELECT pg_temp.ok('a second apply changes nothing, and who may call it stays', (SELECT p.prosrc = o.prosrc AND p.proacl::text = o.acl FROM pg_proc p, once o WHERE p.proname = 'photo_days') AND NOT has_function_privilege('anon', 'public.photo_days(uuid,date)', 'EXECUTE'));
\ir ../rollbacks/20261230144500_photo_days_need_a_capture_time_down.sql
SELECT pg_temp.ok('the rollback is the body from before', (SELECT md5(prosrc) = '2979b46ed87c53d2ca6b20536ddecbdc' FROM pg_proc WHERE proname = 'photo_days'));
CREATE OR REPLACE FUNCTION public.photo_days(p_user uuid, p_day date DEFAULT NULL) RETURNS TABLE (image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text) LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS 'SELECT NULL::uuid, NULL::uuid, NULL::timestamptz, NULL::date, NULL::text';
\set ON_ERROR_STOP off
SELECT 1 / 0;  -- so that the last error is not the one this looks for
\ir ../migrations/20261230144500_photo_days_need_a_capture_time.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it says so at a body somebody else changed, and leaves it', :'LAST_ERROR_SQLSTATE' = 'P0001' AND (SELECT prosrc ~ '^SELECT NULL::uuid' FROM pg_proc WHERE proname = 'photo_days'));
