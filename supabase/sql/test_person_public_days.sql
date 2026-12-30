-- Isolated PostgreSQL 17 contract for 20261230130712_person_public_days.sql: a visitor's calendar is stored and says what the day it opens lists.
-- Fixture: the people, places, cars, sessions and photos of test_profile_days_local.sql, which this file runs first, then its migration again.
-- Fixture rows only, in a disposable database named dm_refinement_<name>; run from the repo root. -- ALLOW_RAW_TESTIMONY_WRITE
-- Sections: before; what is stored; who gets which days; a count is its list; the next runs; the job; a second apply, a moved-on reader, the rollback.
\ir test_profile_days_local.sql
UPDATE public.done_checks SET closed_at = NULL, closed_reason = NULL;
\ir ../migrations/20261230113327_profile_days_local.sql

-- As live: who is asking is read from the request, and a photo with a private reading is withheld from anybody who is neither its owner nor a job.
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'))::uuid $$;
CREATE OR REPLACE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'))::text $$;
CREATE OR REPLACE FUNCTION pg_temp.sign_in(p integer, r text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', CASE WHEN p IS NULL AND r IS NULL THEN '' ELSE
    jsonb_strip_nulls(jsonb_build_object('role', coalesce(r, 'authenticated'), 'sub', pg_temp.k(p)))::text END, false) $$;
CREATE TABLE public.private_readings (image_id uuid PRIMARY KEY REFERENCES public.vehicle_images (id));
CREATE FUNCTION public.vehicle_image_privacy_withheld(p_image_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN false WHEN (SELECT auth.role()) IS NULL AND session_user <> 'authenticator' THEN false
    ELSE EXISTS (SELECT 1 FROM public.private_readings f JOIN public.vehicle_images i ON i.id = f.image_id WHERE f.image_id = p_image_id AND (i.user_id = (SELECT auth.uid())) IS NOT TRUE) END $$;
ALTER TABLE public.vehicle_images RENAME COLUMN vehicle_image_gallery_eligible TO in_gallery;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT $1.in_gallery IS TRUE AND coalesce($1.is_duplicate, false) = false AND NOT public.vehicle_image_privacy_withheld($1.id) $$;

-- Person 1 has the days, 2 has one photo and no place, 3 has nothing and signs in as a stranger, 4 has nothing. A long day: 70 photos, one of them private.
CREATE TABLE public.profiles (id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE, is_public boolean DEFAULT true);
INSERT INTO public.profiles (id) SELECT pg_temp.k(n) FROM generate_series(1, 4) n;
\ir ../migrations/20261021120000_public_activity_days.sql
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, image_url, taken_at, created_at, latitude, longitude, in_gallery)
SELECT pg_temp.k(700 + n), pg_temp.k(1), pg_temp.k(101), 'https://fixture.invalid/' || (700 + n), timestamptz '2026-05-20 16:00' + n * interval '1 minute', '2026-07-01', 36, -115, true FROM generate_series(1, 70) n;
INSERT INTO public.private_readings VALUES (pg_temp.k(770));
-- A copy with a place and one without: only the first can be left out of a count without opening it.
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, image_url, taken_at, created_at, latitude, longitude, is_duplicate, in_gallery) VALUES
  (pg_temp.k(781), pg_temp.k(1), NULL,           'https://fixture.invalid/781', '2026-05-22 16:00', '2026-07-01', 36, -115, true, false),
  (pg_temp.k(782), pg_temp.k(1), pg_temp.k(101), 'https://fixture.invalid/782', '2026-05-23 16:00', '2026-07-01', NULL, NULL, true, false);
CREATE FUNCTION pg_temp.day_of(who integer, d text) RETURNS text LANGUAGE sql AS $$ SELECT pg_temp.shape(jsonb_agg(x)) FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(who))) x WHERE x ->> 'day' = d $$;
CREATE FUNCTION pg_temp.listed(who integer, d date) RETURNS integer LANGUAGE sql AS $$ SELECT (public.get_user_day_receipt(pg_temp.k(who), d) #>> '{facets,photos}')::int $$;
CREATE TEMP TABLE live_now AS SELECT proname, md5(prosrc) AS body, proacl::text AS acl, prosecdef, provolatile, proconfig::text AS cfg FROM pg_proc
 WHERE proname IN ('get_user_contribution_calendar', 'get_user_contribution_days', 'get_user_activity_days', 'get_user_day_receipt', 'profile_day_counts', 'photo_days', 'work_visit_facts');

-- Before ---------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the readers start from the live bodies', (SELECT array_agg(body) @> ARRAY['a2ecfdd1ffa2cb8ed02b698f5f6da4a0', '9bfaa6f7905031d7c65988c2b3b18080', 'ec8790fe12bf5ce49898915c04d48434',
  '7ac1cace059ca80406556c487badff51', 'aabdbbc46d7638dca8c75e465564d0bb'] FROM live_now));
SELECT pg_temp.sign_in(NULL, 'anon');
CREATE TEMP TABLE visitor_before AS SELECT c.* FROM public.profile_day_counts(pg_temp.k(1), false) c;
SELECT pg_temp.sign_in(1);
CREATE TEMP TABLE own_before AS SELECT public.get_user_contribution_calendar(pg_temp.k(1)) AS calendar;
SELECT pg_temp.ok('a day of 70 photos opens on 60, and a day with nothing but a copy opens on none', pg_temp.day_of(1, '2026-05-20') = '05-20 70 0 0 0 0' AND pg_temp.listed(1, '2026-05-20') = 60
  AND pg_temp.day_of(1, '2026-05-22') = '05-22 1 0 0 0 0' AND pg_temp.listed(1, '2026-05-22') = 0);
UPDATE public.profiles SET activity_public = false WHERE id = pg_temp.k(1);
SELECT pg_temp.sign_in(3);
SELECT pg_temp.ok('a signed-in stranger reads days their owner has switched off', pg_temp.day_of(1, '2026-05-20') = '05-20 69 0 0 0 masked' AND pg_temp.listed(1, '2026-05-20') = 60);
UPDATE public.profiles SET activity_public = true;
SELECT pg_temp.sign_in(NULL);

\ir ../migrations/20261230130712_person_public_days.sql

-- What is stored ---------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the days a visitor may count, each once, and nothing else', (SELECT count(*) = 21 FROM visitor_before) AND NOT EXISTS (
    SELECT 1 FROM visitor_before b FULL JOIN (SELECT * FROM public.person_public_days WHERE user_id = pg_temp.k(1)) d ON d.day = b.day
     WHERE (d.photos, d.events, d.work, d.work_minutes) IS DISTINCT FROM (b.photos, b.events, b.work, b.work_minutes)));
SELECT pg_temp.ok('counted as a visitor, though a job asks: the photo with a private reading is not in it', (SELECT photos = 69 FROM public.person_public_days WHERE user_id = pg_temp.k(1) AND day = '2026-05-20'));
SELECT pg_temp.ok('one build row for everybody with something to count, none for the rest', (SELECT array_agg(n.n ORDER BY n.n) = ARRAY[1, 2] AND bool_and(b.days = (SELECT count(*) FROM public.person_public_days d WHERE d.user_id = b.user_id)
    AND b.changed = b.days AND b.took_ms >= 0) FROM public.person_public_days_builds b JOIN num n ON n.id = b.user_id));
SELECT pg_temp.ok('no day without anything on it, none before 2000', pg_temp.refusal(format('INSERT INTO public.person_public_days (user_id, day, photos, events, work, work_minutes) VALUES (%L, ''2026-01-01'', 0, 0, 0, 5)', pg_temp.k(4))) = '23514'
  AND pg_temp.refusal(format('INSERT INTO public.person_public_days (user_id, day, photos, events, work, work_minutes) VALUES (%L, ''1999-12-31'', 1, 0, 0, 0)', pg_temp.k(4))) = '23514');

-- Who gets which days ------------------------------------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.days_given(who integer) RETURNS text LANGUAGE plpgsql AS $$ DECLARE listed_days text := '-'; BEGIN  -- calendar, capped list, activity list, the long day
  IF has_function_privilege('public.get_user_contribution_days(uuid)', 'EXECUTE') THEN SELECT count(DISTINCT day)::text INTO listed_days FROM public.get_user_contribution_days(pg_temp.k(who)); END IF;
  RETURN concat_ws(' ', jsonb_array_length(public.get_user_contribution_calendar(pg_temp.k(who))), listed_days,
    (SELECT count(DISTINCT day) FROM public.get_user_activity_days(pg_temp.k(who))), pg_temp.listed(who, '2026-05-20')); END $$;
GRANT SELECT ON visitor_before, own_before, live_now TO PUBLIC;
SELECT pg_temp.sign_in(NULL, 'anon'); SET ROLE anon;
SELECT pg_temp.ok('a visitor gets the stored days, whole, with no cost', pg_temp.days_given(1) = '21 - 21 69' AND (SELECT count(*) = 21 AND bool_and(x -> 'work_cost' = 'null' AND x -> 'money_masked' = 'true')
    AND bool_and((x ->> 'photos')::int = b.photos AND (x ->> 'events')::int = b.events AND (x ->> 'work')::int = b.work AND (x ->> 'work_minutes')::int = b.work_minutes)
  FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x JOIN visitor_before b ON b.day = (x ->> 'day')::date));
SELECT pg_temp.ok('and may not read the table, count again, or ask the functions underneath', pg_temp.refusal('SELECT 1 FROM public.person_public_days') = '42501' AND pg_temp.refusal('SELECT 1 FROM public.person_public_days_builds') = '42501'
  AND pg_temp.refusal('SELECT public.person_public_days_refresh()') = '42501' AND pg_temp.refusal(format('SELECT 1 FROM public.profile_days_seen(%L)', pg_temp.k(1))) = '42501'
  AND pg_temp.refusal(format('SELECT public.profile_days_open(%L)', pg_temp.k(1))) = '42501' AND pg_temp.refusal(format('SELECT 1 FROM public.profile_day_counts(%L, true)', pg_temp.k(1))) = '42501');
RESET ROLE; SELECT pg_temp.sign_in(3); SET ROLE authenticated;
SELECT pg_temp.ok('a signed-in stranger gets the same', pg_temp.days_given(1) = '21 21 21 69' AND pg_temp.day_of(1, '2026-05-20') = '05-20 69 0 0 0 masked' AND pg_temp.refusal('SELECT 1 FROM public.person_public_days') = '42501');
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT pg_temp.ok('the person gets their own, private cars, cost and all, as before but for the copies', pg_temp.day_of(1, '2026-05-20') = '05-20 70 0 0 0 0'
  AND (SELECT count(*) = 2 AND bool_and(x ->> 'day' IN ('2026-03-02', '2026-05-22')) FROM (
         SELECT x FROM own_before, jsonb_array_elements(calendar) x EXCEPT SELECT x FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x) gone)
  AND pg_temp.day_of(1, '2026-03-02') = '03-02 1 0 1 120 100' AND pg_temp.day_of(1, '2026-05-22') IS NULL);
RESET ROLE;
CREATE TEMP TABLE switches AS SELECT * FROM (VALUES (true, false), (false, true), (false, false), (NULL, true)) AS s (is_public, activity);
CREATE FUNCTION pg_temp.with_switches(asked_by integer, r text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE s record; o text := ''; BEGIN
  FOR s IN SELECT * FROM switches LOOP
    UPDATE public.profiles SET is_public = s.is_public, activity_public = s.activity WHERE id = pg_temp.k(1);
    PERFORM pg_temp.sign_in(asked_by, r); o := o || pg_temp.days_given(1) || ' ' || coalesce(jsonb_array_length(public.get_user_day_receipt(pg_temp.k(1), '2026-03-05') -> 'work_sessions'), -1) || E'\n';
  END LOOP; UPDATE public.profiles SET is_public = true, activity_public = true; PERFORM pg_temp.sign_in(NULL); RETURN o; END $$;
SELECT pg_temp.ok('switched off or not public: a visitor and a stranger get no day, on the calendar or opened', pg_temp.with_switches(NULL, 'anon') = repeat(E'0 0 0 0 0\n', 4) AND pg_temp.with_switches(3, NULL) = repeat(E'0 0 0 0 0\n', 4));
SELECT pg_temp.ok('the person and the server still do', pg_temp.with_switches(1, NULL) = (SELECT repeat(concat_ws(' ', n, n, n, 70, 3) || E'\n', 4) FROM (SELECT jsonb_array_length(calendar) - 1 AS n FROM own_before) x)
  AND pg_temp.with_switches(NULL, 'service_role') = repeat(E'21 21 0 70 2\n', 4));
SELECT pg_temp.sign_in(NULL, 'anon');
SELECT pg_temp.ok('a closed day has the shape of an open one', (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(public.get_user_day_receipt(pg_temp.k(1), '2026-03-05')) k) = ARRAY['date', 'facets', 'gaps', 'is_owner_view', 'photos', 'receipts', 'work_sessions']
  AND (SELECT count(*) = 7 AND bool_and(jsonb_typeof(o.value) = jsonb_typeof(c.value) OR o.key = 'is_owner_view') FROM jsonb_each(public.get_user_day_receipt(pg_temp.k(1), '2026-03-05')) o JOIN jsonb_each(public.get_user_day_receipt(pg_temp.k(77), '2026-03-05')) c USING (key)));

-- A count is its list -------------------------------------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.off(who integer) RETURNS text LANGUAGE sql AS $$  -- the days whose photos, work or minutes are not those the day opens
  SELECT coalesce(string_agg(concat_ws(' ', substr(x ->> 'day', 6), x ->> 'photos', r #>> '{facets,photos}'), ', ' ORDER BY x ->> 'day'), 'none') FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(who))) x
    CROSS JOIN LATERAL public.get_user_day_receipt(pg_temp.k(who), (x ->> 'day')::date) r
   WHERE (x ->> 'photos')::int <> (r #>> '{facets,photos}')::int OR (x ->> 'work')::int <> (r #>> '{facets,work}')::int
      OR (x ->> 'work_minutes')::int <> (SELECT coalesce(sum((w ->> 'duration_minutes')::int), 0) FROM jsonb_array_elements(r -> 'work_sessions') w) $$;
SELECT pg_temp.ok('for a visitor, on every day but the one with no capture time', pg_temp.off(1) = '05-05 1 0');
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('for the person, but for that one and the copy with no place', pg_temp.off(1) = '05-05 1 0, 05-23 1 0' AND pg_temp.listed(1, '2026-05-20') = 70);

-- The next runs --------------------------------------------------------------------------------------------------------------------
-- Run first, look after: a statement does not see what a function in it writes.
CREATE TEMP TABLE first_run AS SELECT * FROM public.person_public_days;
SELECT pg_temp.sign_in(3);
BEGIN;  -- one transaction, as the API's: a setting left behind would last to its end
CREATE TEMP TABLE said AS SELECT 1 AS run, public.person_public_days_refresh() AS r;
SELECT pg_temp.ok('whoever asked is still who they were', auth.uid() = pg_temp.k(3) AND auth.role() = 'authenticated' AND current_setting('request.jwt.claim.role', true) = '');
COMMIT;
SELECT pg_temp.ok('nothing changed, nothing written', (SELECT r = '{"people": 2, "days_changed": 0}' FROM said)
  AND NOT EXISTS (SELECT * FROM first_run EXCEPT SELECT * FROM public.person_public_days) AND NOT EXISTS (SELECT * FROM public.person_public_days EXCEPT SELECT * FROM first_run));
SELECT pg_temp.sign_in(NULL);
UPDATE public.person_public_days SET changed_at = '2026-01-01'; UPDATE public.person_public_days_builds SET counted_at = '2026-01-01';
UPDATE public.vehicle_images SET is_sensitive = true WHERE id = pg_temp.k(701);                                                      -- one photo hidden
UPDATE public.vehicle_images SET in_gallery = false WHERE id = pg_temp.k(616);                                                      -- the photo of 11 April, whose work stays
UPDATE public.vehicle_images SET vehicle_id = pg_temp.k(103) WHERE id = pg_temp.k(618);                                             -- the only thing on 5 May, now on a car that is not public
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, image_url, taken_at, latitude, longitude, in_gallery) VALUES (pg_temp.k(790), pg_temp.k(4), pg_temp.k(101), 'https://fixture.invalid/790', '2026-06-20 18:00', 36, -115, true);
INSERT INTO said SELECT 2, public.person_public_days_refresh();
SELECT pg_temp.ok('only the days that changed are written', (SELECT r = '{"people": 3, "days_changed": 4}' FROM said WHERE run = 2)
  AND (SELECT string_agg(concat_ws(' ', n.n, d.day, d.photos, d.work), E'\n' ORDER BY n.n, d.day) = E'1 2026-04-11 0 1\n1 2026-05-20 68 0\n4 2026-06-20 1 0' FROM public.person_public_days d JOIN num n ON n.id = d.user_id WHERE d.changed_at > '2026-01-01')
  AND NOT EXISTS (SELECT 1 FROM public.person_public_days WHERE day = '2026-05-05')
  AND (SELECT array_agg(changed ORDER BY n.n) = ARRAY[3, 0, 1] AND bool_and(counted_at > '2026-01-01') FROM public.person_public_days_builds b JOIN num n ON n.id = b.user_id));
UPDATE public.person_public_days_builds b SET counted_at = timestamptz '2026-01-01' + n.n * interval '1 day' FROM num n WHERE n.id = b.user_id;
INSERT INTO said SELECT 3, public.person_public_days_refresh(1);
INSERT INTO said SELECT 4, public.person_public_days_refresh(0);
SELECT pg_temp.ok('longest ago first, as many as asked, at least one', (SELECT count(*) = 2 AND bool_and(r ->> 'people' = '1') FROM said WHERE run IN (3, 4))
  AND (SELECT array_agg(n.n) = ARRAY[4] FROM public.person_public_days_builds b JOIN num n ON n.id = b.user_id WHERE b.counted_at < '2026-02-01'));
UPDATE public.vehicle_images SET user_id = NULL WHERE user_id = pg_temp.k(4);
SELECT public.person_public_days_refresh();
SELECT pg_temp.ok('a person whose photos went is counted to nothing', (SELECT days = 0 AND changed = 1 FROM public.person_public_days_builds WHERE user_id = pg_temp.k(4)) AND NOT EXISTS (SELECT 1 FROM public.person_public_days WHERE user_id = pg_temp.k(4)));
BEGIN;
DELETE FROM public.profiles WHERE id = pg_temp.k(1);
SELECT pg_temp.ok('a person''s days go with the person', NOT EXISTS (SELECT 1 FROM public.person_public_days WHERE user_id = pg_temp.k(1)) AND NOT EXISTS (SELECT 1 FROM public.person_public_days_builds WHERE user_id = pg_temp.k(1)));
DELETE FROM public.profiles;
SELECT pg_temp.ok('a run that finds nobody fails, so the job is heard', pg_temp.refusal('SELECT public.person_public_days_refresh()') = 'P0001');
ROLLBACK;

-- The job --------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('scheduled twice an hour with its own time limit, and registered', (SELECT count(*) = 1 AND bool_and(schedule = '24,54 * * * *' AND command ~ 'statement_timeout = ''120s''; SELECT public.person_public_days_refresh\(\);$')
    FROM cron.job WHERE jobname = 'person-public-days') AND (SELECT max_runs_per_hour = 2 AND max_runtime_ms = 60000 FROM public.job_registry WHERE jobname = 'person-public-days')
  AND (SELECT count(*) = 2 AND bool_and(do_not_write_directly) FROM public.pipeline_registry WHERE owned_by = 'person_public_days_refresh'));

-- The plan, a second apply, a moved-on reader, the rollback ----------------------------------------------------------------------------
-- The copies are read from the index the places are read from: its predicates have to stay the ones it was built with.
SET enable_seqscan = off;
CREATE FUNCTION pg_temp.own_plan() RETURNS text LANGUAGE plpgsql AS $$ DECLARE l text; o text := ''; BEGIN
  FOR l IN EXECUTE 'EXPLAIN ' || (SELECT regexp_replace(regexp_replace(prosrc, '\mp_user\M', quote_literal(pg_temp.k(1)) || '::uuid', 'g'), '\mp_whole\M', 'true', 'g') FROM pg_proc WHERE proname = 'profile_day_counts') LOOP o := o || l || E'\n'; END LOOP; RETURN o; END $$;
SELECT pg_temp.ok('the person''s own count opens no photo', (SELECT p ~ 'Index Only Scan using idx_vehicle_images_gps_cover on vehicle_images g' AND p !~ '(Seq Scan|Index Scan using \S+|Bitmap Heap Scan) on vehicle_images' FROM pg_temp.own_plan() p));
RESET enable_seqscan;
CREATE TEMP TABLE before_second AS SELECT * FROM public.person_public_days;
\ir ../migrations/20261230130712_person_public_days.sql
SELECT pg_temp.ok('a second apply changes nothing', NOT EXISTS (SELECT * FROM before_second EXCEPT SELECT * FROM public.person_public_days) AND (SELECT count(*) = 1 FROM cron.job WHERE jobname = 'person-public-days')
  AND (SELECT count(*) = 2 FROM public.pipeline_registry WHERE owned_by = 'person_public_days_refresh') AND (SELECT length(prosrc) - length(replace(prosrc, 'profile_days_open', '')) = length('profile_days_open') FROM pg_proc WHERE proname = 'get_user_day_receipt'));
SELECT pg_temp.ok('the readers keep their settings, and one new caller: the visitor on the calendar', (SELECT count(*) = 7 AND bool_and(p.prosecdef = s.prosecdef AND p.provolatile = s.provolatile AND p.proconfig::text IS NOT DISTINCT FROM s.cfg
    AND (p.proacl::text = s.acl) = (s.proname <> 'get_user_contribution_calendar')) FROM live_now s JOIN pg_proc p USING (proname)) AND has_function_privilege('anon', 'public.get_user_contribution_calendar(uuid)', 'EXECUTE'));
CREATE OR REPLACE FUNCTION public.get_user_contribution_days(p_user_id uuid) RETURNS TABLE (day date, kind text, n integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS 'SELECT NULL::date, NULL::text, 0';
\set ON_ERROR_STOP off
\ir ../migrations/20261230130712_person_public_days.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it stops at a reader somebody else changed', (SELECT prosrc = 'SELECT NULL::date, NULL::text, 0' FROM pg_proc WHERE proname = 'get_user_contribution_days'));
\ir ../rollbacks/20261230130712_person_public_days_down.sql
SELECT pg_temp.ok('the rollback restores the readers and their callers, and takes the stored days, their functions and the job away', (SELECT count(*) = 7 AND bool_and(md5(p.prosrc) = s.body AND p.proacl::text = s.acl AND p.proconfig::text IS NOT DISTINCT FROM s.cfg)
    FROM live_now s JOIN pg_proc p USING (proname)) AND to_regclass('public.person_public_days') IS NULL AND to_regclass('public.person_public_days_builds') IS NULL AND to_regproc('public.person_public_days_refresh') IS NULL
  AND to_regproc('public.profile_days_seen') IS NULL AND to_regproc('public.profile_days_open') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'person-public-days')
  AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry WHERE owned_by = 'person_public_days_refresh'));
