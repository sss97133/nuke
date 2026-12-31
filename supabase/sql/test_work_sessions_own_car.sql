-- Isolated PostgreSQL 17 contract for 20261231031500_work_sessions_own_car.sql: was the car the person's own on the day they worked on it?
-- Fixture rows only, in a disposable database; the names are made up. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_work_sessions_own_car -f supabase/sql/test_work_sessions_own_car.sql
-- Sections: the starting job; each kind of evidence; what is not evidence; the rule, every pair; every day has one answer; two on one day; the
-- writer; the open list; who may ask; the job; a second apply; the undo.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.work_sessions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n   got: %\n  want: %', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
\ir fixtures/library_career_map_base.sql

-- Live shapes (prod, 2026-12-30), the columns the fold reads.
ALTER TABLE public.vehicles ADD COLUMN deleted_at timestamptz;
ALTER TABLE public.work_sessions ADD COLUMN days date[], ADD COLUMN updated_at timestamptz DEFAULT now(), ALTER COLUMN vehicle_id DROP NOT NULL;
CREATE FUNCTION public.touch() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at := clock_timestamp(); RETURN NEW; END $$;
CREATE TRIGGER update_work_sessions_updated_at BEFORE UPDATE ON public.work_sessions FOR EACH ROW EXECUTE FUNCTION public.touch();
CREATE TYPE public.transfer_status AS ENUM ('in_progress', 'completed', 'cancelled');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'ownership', 'provenance');
CREATE TABLE public.profiles (id uuid PRIMARY KEY, full_name text);
CREATE TABLE public.external_identities (id uuid PRIMARY KEY, platform text NOT NULL, handle text NOT NULL, claimed_by_user_id uuid);
CREATE TABLE public.vehicle_ownerships (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), owner_profile_id uuid,
  start_date date, end_date date, owner_identity_id uuid REFERENCES public.external_identities (id), basis text, start_at timestamptz, end_at timestamptz, superseded_at timestamptz);
CREATE TABLE public.ownership_transfers (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), from_user_id uuid,
  to_user_id uuid, status public.transfer_status NOT NULL DEFAULT 'completed', sale_date timestamptz);
CREATE TABLE public.deal_jackets (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), acquisition_date date, sold_date date);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), observed_at timestamptz NOT NULL DEFAULT '2026-10-30',
  observer_raw jsonb, kind public.observation_kind NOT NULL, structured_data jsonb NOT NULL DEFAULT '{}', extraction_metadata jsonb, is_superseded boolean DEFAULT false,
  submitted_by_user_id uuid, extraction_method text);
-- The two steps before this one. The second puts a session's day where it happened, so the order of the three can be seen.
CREATE FUNCTION public.work_sessions_place_from_library(p_user uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
CREATE FUNCTION public.work_sessions_set_longitude(p_user uuid) RETURNS jsonb LANGUAGE sql AS $$
  UPDATE public.work_sessions SET days = ARRAY[session_date - 1] WHERE user_id = p_user AND days IS NULL AND evidence ? 'evening'; SELECT '{}'::jsonb $$;

-- The job as it is live before this: registered by its own migration, its command and budget from the undo of this one.
SELECT public.job_registry_register('place-work-sessions', 'fixture', 'fixture', 9000, 2, 0.2, interval '1 day', 0.02, 'fixture', 'fixture');
\ir ../rollbacks/20261231031500_work_sessions_own_car_down.sql
CREATE TEMP TABLE start_job AS SELECT jobid, jobname, schedule, command, active FROM cron.job WHERE jobname = 'place-work-sessions';
CREATE TEMP TABLE start_jobs AS SELECT jobid, jobname, schedule, command, active FROM cron.job;
CREATE TEMP TABLE start_register AS SELECT * FROM public.job_registry;
SELECT pg_temp.is('before: the job has two steps', (SELECT count(*)::text FROM start_job, regexp_matches(command, 'SELECT public\.work_sessions', 'g')), '2');

-- Person 1 is Ada Byron, person 2 Grace Murray, person 3 has one word for a name, person 4 none. Person 1 has claimed a selling name, 901.
INSERT INTO auth.users SELECT pg_temp.k(n) FROM generate_series(1, 4) n;
INSERT INTO public.profiles VALUES (pg_temp.k(1), 'Ada Byron'), (pg_temp.k(2), 'Grace Murray'), (pg_temp.k(3), 'Cher'), (pg_temp.k(4), NULL);
INSERT INTO public.external_identities VALUES (pg_temp.k(901), 'fixture', 'adacars', pg_temp.k(1)), (pg_temp.k(902), 'fixture', 'someone', NULL);
INSERT INTO public.vehicles (id) SELECT pg_temp.k(n) FROM generate_series(101, 399) n;
CREATE FUNCTION pg_temp.title(car integer, issued text, data jsonb, by_whom integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, structured_data)
  VALUES (pg_temp.k(car), 'ownership', pg_temp.k(by_whom), jsonb_build_object('title_issue_date', issued) || data) $$;
CREATE FUNCTION pg_temp.tells(car integer, relationship jsonb, by_whom integer DEFAULT 1, said date DEFAULT '2026-10-30') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, extraction_method, observed_at, structured_data)
  VALUES (pg_temp.k(car), 'provenance', pg_temp.k(by_whom), 'garage_owner_correction_v1', said, jsonb_build_object('correction', jsonb_build_object('relationship', relationship))) $$;
CREATE FUNCTION pg_temp.moves(car integer, from_whom integer, to_whom integer, at timestamptz, how public.transfer_status DEFAULT 'completed') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.ownership_transfers (vehicle_id, from_user_id, to_user_id, sale_date, status) VALUES (pg_temp.k(car), pg_temp.k(from_whom), pg_temp.k(to_whom), at, how) $$;

\ir ../migrations/20261231031500_work_sessions_own_car.sql

-- What the record says about a car, and the answer for a day.
CREATE FUNCTION pg_temp.says(car integer, person integer DEFAULT 1) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', CASE WHEN e.on_day = '-infinity' THEN 'always' ELSE to_char(e.on_day, 'MM-DD') END, e.says, e.witness), ', ' ORDER BY e.on_day, e.says)
    FROM public.person_car_events(pg_temp.k(person), ARRAY[pg_temp.k(car)]) e $$;
CREATE FUNCTION pg_temp.whose(car integer, on_day date, person integer DEFAULT 1) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(CASE WHEN c.own THEN 'theirs by ' WHEN NOT c.own THEN 'others by ' END || c.witness, 'open, ' || c.missing), ' AND ')
    FROM public.person_car_spans(pg_temp.k(person), ARRAY[pg_temp.k(car)]) c WHERE c.from_day <= on_day AND on_day < c.until_day $$;

-- Each kind of evidence.
SELECT pg_temp.moves(101, 2, 1, '2026-03-10 20:00Z'), pg_temp.moves(101, 1, 2, '2026-06-10 20:00Z', 'in_progress');
SELECT pg_temp.is('a transfer: the car arrives, and leaves', pg_temp.says(101), '03-10 arrived transfer, 06-10 left transfer');
SELECT pg_temp.is('the other person of the same transfers reads them the other way round', pg_temp.says(101, 2), '03-10 left transfer, 06-10 arrived transfer');
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_profile_id, start_date, end_date) VALUES (pg_temp.k(102), pg_temp.k(1), '2026-03-10', '2026-06-10');
SELECT pg_temp.is('a period under their account', pg_temp.says(102), '03-10 arrived period, 06-10 left period');
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_identity_id, basis, start_at, end_at) VALUES
  (pg_temp.k(103), pg_temp.k(901), 'auction_sale', '2026-03-10 20:00Z', '2026-06-10 20:00Z'), (pg_temp.k(104), pg_temp.k(901), 'auction_sale', NULL, '2026-06-10 20:00Z'),
  (pg_temp.k(105), pg_temp.k(901), 'auction_sale', NULL, '2026-06-10 20:00Z'), (pg_temp.k(104), pg_temp.k(902), 'auction_sale', '2026-06-10 20:00Z', NULL);
SELECT pg_temp.is('bought and sold under a name they claimed', pg_temp.says(103), '03-10 arrived sale, 06-10 left sale');
INSERT INTO public.deal_jackets (vehicle_id, acquisition_date, sold_date) VALUES (pg_temp.k(104), '2026-02-01', '2026-06-11'), (pg_temp.k(105), '2026-02-01', '2026-06-20'), (pg_temp.k(120), '2026-02-01', '2026-06-10');
SELECT pg_temp.is('the deal paper of that sale says when the car came', pg_temp.says(104), '02-01 arrived deal_paper, 06-10 left sale');
SELECT pg_temp.is('the paper of another sale of the car does not', pg_temp.says(105), '06-10 left sale');
SELECT pg_temp.is('and a deal paper alone names nobody', pg_temp.says(120), NULL);
SELECT pg_temp.title(106, '2026-04-01', '{"title_names_uploader": true, "owner_name": "A. B."}'), pg_temp.title(107, '2026-04-01T00:00:00Z', '{"owner_name": "BYRON, ADA K"}'),
       pg_temp.title(108, '2026-04-01', '{"owner_names": ["Ada Murray"]}'), pg_temp.title(109, '2026-04-01', '{"title_names_uploader": false, "owner_name": "Ada Byron"}');
SELECT pg_temp.is('a title that is said to name them', pg_temp.says(106), '04-01 held title');
SELECT pg_temp.is('a title with every word of their name, in any order', pg_temp.says(107), '04-01 held title');
SELECT pg_temp.is('a title with one word of it is somebody else''s', pg_temp.says(108), '04-01 other title');
SELECT pg_temp.is('what was read off the title itself goes before the words', pg_temp.says(109), '04-01 other title');
INSERT INTO public.vehicle_observations (vehicle_id, kind, observed_at, structured_data, observer_raw, extraction_metadata) VALUES
  (pg_temp.k(110), 'ownership', '2026-04-02', '{"event": "acquisition"}', jsonb_build_object('derived_for_user', pg_temp.k(1)), NULL),
  (pg_temp.k(110), 'ownership', '2026-07-05', '{"event": "vehicle_sold", "sale_date": "2026-07-01"}', NULL, jsonb_build_object('submitted_under_user', pg_temp.k(1))),
  (pg_temp.k(111), 'ownership', '2026-04-02', '{"event": "acquisition", "buyer": "Grace Murray"}', jsonb_build_object('derived_for_user', pg_temp.k(1)), NULL),
  (pg_temp.k(112), 'ownership', '2026-04-02', '{"event": "acquisition", "buyer": "Ada B."}', jsonb_build_object('derived_for_user', pg_temp.k(1)), NULL),
  (pg_temp.k(113), 'ownership', '2026-04-02', '{"event": "acquisition", "buyer": "Byron Auto"}', jsonb_build_object('derived_for_user', pg_temp.k(1)), NULL);
SELECT pg_temp.is('statements that they bought it, and sold it on the day the statement gives', pg_temp.says(110), '04-02 arrived statement, 07-01 left statement');
SELECT pg_temp.is('bought by somebody else', pg_temp.says(111), '04-02 other statement');
SELECT pg_temp.is('bought by them, under their first name', pg_temp.says(112), '04-02 arrived statement');
SELECT pg_temp.is('a firm with their name in it is not them', pg_temp.says(113), '04-02 other statement');
SELECT pg_temp.tells(114, '{"roles": ["owner_current"]}'), pg_temp.tells(115, '{"roles": ["owner_current"], "start_date": "2026-03-10"}'), pg_temp.tells(116, '{"roles": ["owner_past"], "start_date": "2026-03-10", "end_date": "2026-06-10"}'),
       pg_temp.tells(117, '{"roles": ["consignment", "owner_current"]}'), pg_temp.tells(118, '{"roles": ["mechanic"], "ownership_denied": true, "start_date": "2026-03-10"}'), pg_temp.tells(119, '{"roles": ["mechanic"]}'),
       pg_temp.tells(135, '{"roles": ["mechanic", "owner_past"]}');
SELECT pg_temp.is('it was theirs once and they still work on it: not theirs on the day they say it', pg_temp.says(135), '10-30 other own_word');
SELECT pg_temp.is('they say it is theirs: on the day they say it', pg_temp.says(114), '10-30 held own_word');
SELECT pg_temp.is('and since when', pg_temp.says(115), '03-10 arrived own_word, 10-30 held own_word');
SELECT pg_temp.is('they say it was, from when to when', pg_temp.says(116), '03-10 arrived own_word, 06-10 left own_word, 10-30 other own_word');
SELECT pg_temp.is('they sold it for somebody: never theirs', pg_temp.says(117), 'always other own_word, 10-30 other own_word');
SELECT pg_temp.is('not theirs since a day: what came before is not said', pg_temp.says(118), '03-10 other own_word, 10-30 other own_word');
SELECT pg_temp.is('that they worked on it says nothing about whose it was', pg_temp.says(119), NULL);

-- What is not evidence.
SELECT pg_temp.moves(121, 1, 2, '2026-06-10', 'cancelled'), pg_temp.moves(122, 2, 3, '2026-06-10'), pg_temp.title(123, '2026-04-01', '{"title_names_uploader": true}', 2),
       pg_temp.title(124, 'spring of 2019', '{"title_names_uploader": true}'), pg_temp.title(125, '2026-04-01', '{"title_number": "0"}'), pg_temp.title(126, '2026-04-01', '{"owner_name": "Cher Bono"}', 3),
       pg_temp.title(127, '2026-04-01', '{"owner_name": "Ada Byron"}', 4), pg_temp.tells(128, '{"roles": ["owner_current"]}', 2), pg_temp.tells(129, '{"roles": "owner_current"}'),
       pg_temp.tells(130, '{"roles": ["owner_current"], "start_date": "last spring"}');
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_profile_id, start_date, superseded_at) VALUES (pg_temp.k(131), pg_temp.k(1), '2026-03-10', now());
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_identity_id, basis, start_at, superseded_at) VALUES (pg_temp.k(131), pg_temp.k(901), 'auction_sale', '2026-03-10', now());
INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, is_superseded, structured_data) VALUES (pg_temp.k(132), 'ownership', pg_temp.k(1), true, '{"title_issued": "2026-04-01", "title_names_uploader": true}');
INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, structured_data) VALUES (pg_temp.k(133), 'listing', pg_temp.k(1), '{"title_issued": "2026-04-01", "title_names_uploader": true}'),
  (pg_temp.k(134), 'ownership', NULL, '{"title_issued": "2026-04-01", "title_names_uploader": true}');
INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, extraction_method, is_superseded, structured_data) VALUES
  (pg_temp.k(136), 'provenance', pg_temp.k(1), 'garage_owner_correction_v1', true, '{"correction": {"relationship": {"roles": ["owner_current"], "start_date": "2026-03-10"}}}');
SELECT pg_temp.is('a cancelled transfer, one between two others, somebody else''s paper, no date, no name, a name of one word, no name on the account',
  concat_ws('|', pg_temp.says(121), pg_temp.says(122), pg_temp.says(123), pg_temp.says(124), pg_temp.says(125), pg_temp.says(126, 3), pg_temp.says(127, 4)), '');
SELECT pg_temp.is('somebody else''s word, a word of the wrong shape, what was withdrawn, another kind of row, a statement that names no account',
  concat_ws('|', pg_temp.says(128), pg_temp.says(129), pg_temp.says(131), pg_temp.says(132), pg_temp.says(136), pg_temp.says(133), pg_temp.says(134)), '');
SELECT pg_temp.is('a start that is not a date does not take the rest of the statement with it', pg_temp.says(130), '10-30 held own_word');

-- The rule: the last event before, on April 10, against the first one after, on June 10; the day asked about is May 10.
CREATE TEMP TABLE pair AS SELECT (200 + 10 * b.i + a.i)::integer AS car, b.w AS before, a.w AS after
  FROM unnest(ARRAY['nothing', 'arrived', 'held', 'other', 'left']) WITH ORDINALITY AS b (w, i), unnest(ARRAY['nothing', 'arrived', 'held', 'other', 'left']) WITH ORDINALITY AS a (w, i);
SELECT count(CASE x.w WHEN 'arrived' THEN pg_temp.moves(p.car, 2, 1, x.at)::text WHEN 'left' THEN pg_temp.moves(p.car, 1, 2, x.at)::text
                      WHEN 'held' THEN pg_temp.title(p.car, x.at::date::text, '{"title_names_uploader": true}')::text WHEN 'other' THEN pg_temp.title(p.car, x.at::date::text, '{"title_names_uploader": false}')::text END) AS events
  FROM pair p CROSS JOIN LATERAL (VALUES (p.before, timestamptz '2026-04-10'), (p.after, timestamptz '2026-06-10')) AS x (w, at);
SELECT pg_temp.is('every pair: after nothing, arrived, held, other, left, in this order', (SELECT string_agg(z.line, E'\n' ORDER BY z.o) FROM (
    SELECT min(p.car) AS o, p.before || ': ' || string_agg(regexp_replace(pg_temp.whose(p.car, '2026-05-10'), ' by .*', ''), ' | ' ORDER BY p.car) AS line FROM pair p GROUP BY p.before) z),
$want$nothing: open, owner | others | open, arrival | open, owner | open, arrival
arrived: theirs | theirs | theirs | open, departure | theirs
held: theirs | theirs | theirs | open, departure | theirs
other: open, owner | others | open, arrival | others | open, arrival
left: others | others | open, arrival | others | others$want$);

-- Every day has one answer.
SELECT pg_temp.is('the day it arrives is theirs, the day it leaves is not', concat_ws(' | ', pg_temp.whose(101, '2026-03-09'), pg_temp.whose(101, '2026-03-10'), pg_temp.whose(101, '2026-06-09'), pg_temp.whose(101, '2026-06-10')),
  'others by transfer | theirs by transfer | theirs by transfer | others by transfer');
SELECT pg_temp.is('for the next owner the other way round', concat_ws(' | ', pg_temp.whose(101, '2026-03-09', 2), pg_temp.whose(101, '2026-05-10', 2), pg_temp.whose(101, '2026-06-10', 2)), 'open, arrival | others by transfer | theirs by transfer');
SELECT pg_temp.is('a car nothing speaks for is open on every day', concat_ws(' | ', pg_temp.whose(399, '1970-01-01'), pg_temp.whose(399, '2026-05-10')), 'open, owner | open, owner');
SELECT pg_temp.is('a car they sold for somebody was never theirs, before the day they said so and after it', concat_ws(' | ', pg_temp.whose(117, '1970-01-01'), pg_temp.whose(117, '2026-10-29')), 'others by own_word | others by own_word');
SELECT pg_temp.ok('no car has two answers for a day, and none has no answer', (SELECT bool_and(c = 1) FROM (
  SELECT count(*) FILTER (WHERE s.from_day <= d.day AND d.day < s.until_day) AS c
    FROM public.person_car_spans(pg_temp.k(1), ARRAY(SELECT id FROM public.vehicles)) s CROSS JOIN (SELECT generate_series(date '2025-12-01', date '2026-12-01', interval '3 days')::date AS day) d
   GROUP BY s.vehicle_id, d.day) x));
SELECT pg_temp.is('a car named twice is one car', (SELECT count(*)::text FROM public.person_car_spans(pg_temp.k(1), ARRAY[pg_temp.k(101), pg_temp.k(101)])), '3');

-- Two on one day.
SELECT pg_temp.moves(301, 2, 1, '2026-04-10 09:00Z'), pg_temp.moves(301, 1, 2, '2026-04-10 17:00Z'), pg_temp.moves(302, 2, 1, '2026-04-10'), pg_temp.title(302, '2026-04-10', '{"title_names_uploader": false}'),
       pg_temp.moves(303, 1, 2, '2026-04-10'), pg_temp.title(303, '2026-04-10', '{"title_names_uploader": true}'), pg_temp.moves(303, 1, 2, '2026-06-10');
SELECT pg_temp.is('bought and sold in a day: somebody else''s before and after', concat_ws(' | ', pg_temp.whose(301, '2026-04-09'), pg_temp.whose(301, '2026-04-10')), 'others by transfer | others by transfer');
SELECT pg_temp.is('bought on the day of a title in another name: open after it', concat_ws(' | ', pg_temp.whose(302, '2026-04-09'), pg_temp.whose(302, '2026-04-10')), 'others by transfer | open, owner');
SELECT pg_temp.is('sold on the day of a title in their name: gone, and a second paper of the same sale changes nothing', concat_ws(' | ', pg_temp.whose(303, '2026-04-09'), pg_temp.whose(303, '2026-05-10')), 'open, arrival | others by transfer');

-- The writer. Car 101 was theirs from March 10 to June 10. Car 398 was deleted.
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, days, evidence, updated_at) SELECT pg_temp.k(s.n), pg_temp.k(s.who), pg_temp.k(s.car), s.day, s.days, s.evidence, '2026-01-01'
  FROM (VALUES
    (501, 1, 101, date '2026-03-09', NULL::date[], '{}'::jsonb),                                     -- before it came
    (502, 1, 101, '2026-05-10', '{2026-05-10}', '{"basis": "testimony"}'),
    (503, 1, 101, '2026-03-10', '{2026-03-09,2026-03-10}', '{}'),                                    -- past midnight: the last day counts
    (504, 1, 101, '2026-06-10', '{2026-06-09}', '{}'),                                               -- the evening before by the clock where it stood
    (505, 1, 399, '2026-05-10', NULL, '{}'), (506, 1, 399, '2026-05-12', NULL, '{}'), (507, 1, 399, '2026-05-11', NULL, '{}'),
    (508, 1, 114, '2026-05-10', NULL, '{}'), (509, 1, 114, '2026-11-02', NULL, '{}'),               -- said in October to be theirs: open before, theirs after
    (510, 1, 398, '2026-05-10', NULL, '{}'), (511, 1, NULL, '2026-05-10', NULL, '{}'),
    (512, 2, 101, '2026-05-10', NULL, '{}'), (513, 2, 101, '2026-07-10', NULL, '{}'),
    (515, 1, 101, '2026-06-10', NULL, '{}')) AS s (n, who, car, day, days, evidence);                -- the day it left
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.k(398);
CREATE FUNCTION pg_temp.answers(who integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(n || ' ' || coalesce(CASE WHEN w.own_car THEN 'theirs' ELSE CASE WHEN NOT w.own_car THEN 'others' END END, 'open'), ', ' ORDER BY n)
    FROM generate_series(501, 599) n JOIN public.work_sessions w ON w.id = pg_temp.k(n) WHERE w.user_id = pg_temp.k(who) $$;
SELECT pg_temp.is('the first run', public.work_sessions_own_car(pg_temp.k(1))::text, '{"open": 5, "theirs": 4, "written": 6, "sessions": 11, "somebody_elses": 2}');
SELECT pg_temp.is('each session has the answer for its last day', pg_temp.answers(1),
  '501 others, 502 theirs, 503 theirs, 504 theirs, 505 open, 506 open, 507 open, 508 open, 509 theirs, 510 open, 511 open, 515 others');
SELECT pg_temp.is('and nobody else''s were touched', pg_temp.answers(2), '512 open, 513 open');
SELECT pg_temp.ok('only the ones that changed were written, and nothing but the answer', (SELECT count(*) = 6 FROM public.work_sessions WHERE updated_at > '2026-01-01')
  AND NOT EXISTS (SELECT 1 FROM public.work_sessions WHERE evidence ? 'own_car') AND (SELECT evidence = '{"basis": "testimony"}' FROM public.work_sessions WHERE id = pg_temp.k(502)));
SELECT pg_temp.is('a second run writes nothing', public.work_sessions_own_car(pg_temp.k(1)) ->> 'written', '0');
SELECT pg_temp.is('the next owner''s sessions on the same car are written in their own run', public.work_sessions_own_car(pg_temp.k(2)) ->> 'written', '2');
SELECT pg_temp.is('with their own answers', pg_temp.answers(2), '512 others, 513 theirs');
UPDATE public.ownership_transfers SET status = 'cancelled' WHERE vehicle_id = pg_temp.k(101) AND to_user_id = pg_temp.k(1);
SELECT public.work_sessions_own_car(pg_temp.k(1));
SELECT pg_temp.is('evidence that is withdrawn takes its answers with it', pg_temp.answers(1),
  '501 open, 502 open, 503 open, 504 open, 505 open, 506 open, 507 open, 508 open, 509 theirs, 510 open, 511 open, 515 others');
DO $$ BEGIN PERFORM public.work_sessions_own_car(NULL); RAISE EXCEPTION 'Contract failed: ran for nobody'; EXCEPTION WHEN raise_exception THEN
  IF SQLERRM !~ 'user required' THEN RAISE; END IF; RAISE NOTICE 'PASS it wants to be told whose sessions'; END $$;

-- The open list: the date that settles most work first; a deleted car and settled days are not on it.
CREATE FUNCTION pg_temp.open_list(who integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', (SELECT n FROM generate_series(101, 399) n WHERE pg_temp.k(n) = o.vehicle_id), o.missing, coalesce(to_char(o.after_day, 'MM-DD'), '-'), coalesce(to_char(o.before_day, 'MM-DD'), '-'),
           o.sessions, to_char(o.first_session, 'MM-DD'), to_char(o.last_session, 'MM-DD')), ', ' ORDER BY o.place)
    FROM public.work_days_open_owner(pg_temp.k(who)) WITH ORDINALITY AS o (vehicle_id, missing, after_day, before_day, sessions, first_session, last_session, place) $$;
SELECT pg_temp.is('what would settle the rest', pg_temp.open_list(1), '101 arrival - 06-10 4 03-09 06-09, 399 owner - - 3 05-10 05-12, 114 arrival - 10-30 1 05-10 05-10');
SELECT pg_temp.is('nothing is missing for the next owner', pg_temp.open_list(2), NULL);
SELECT pg_temp.tells(399, '{"roles": ["owner_current"], "start_date": "2026-05-11"}', 1);
SELECT public.work_sessions_own_car(pg_temp.k(1));
SELECT pg_temp.is('one date said once settles every day of the car', regexp_replace(pg_temp.answers(1), '^.*(505 .*507 \w+).*$', '\1') || ' | ' || pg_temp.open_list(1),
  '505 others, 506 theirs, 507 theirs | 101 arrival - 06-10 4 03-09 06-09, 114 arrival - 10-30 1 05-10 05-10');

-- Who may ask.
SELECT pg_temp.is('the functions are for the service role', (SELECT string_agg(DISTINCT concat_ws(' ', r.rolname, has_function_privilege(r.rolname, p.oid, 'EXECUTE')), ', ' ORDER BY concat_ws(' ', r.rolname, has_function_privilege(r.rolname, p.oid, 'EXECUTE')))
    FROM pg_proc p, pg_roles r WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('person_car_events', 'person_car_spans', 'work_sessions_own_car', 'work_days_open_owner') AND r.rolname IN ('anon', 'authenticated', 'service_role')),
  'anon f, authenticated f, service_role t');
SELECT set_config('request.uid', pg_temp.k(1)::text, false);
SET ROLE authenticated;
SELECT pg_temp.is('a person reads the answers on their own sessions', (SELECT count(*) FILTER (WHERE own_car)::text || ' of ' || count(*) FROM public.work_sessions), '3 of 12');
RESET ROLE;
SELECT set_config('request.uid', '', false);

-- The job.
SELECT pg_temp.ok('it is the same job, on the same schedule, with a budget inside the 10 s limit', (SELECT count(*) = (SELECT count(*) FROM start_jobs) FROM cron.job)
  AND (SELECT j.jobid = s.jobid AND j.schedule = s.schedule AND j.command <> s.command FROM cron.job j JOIN start_job s USING (jobname))
  AND (SELECT r.max_runtime_ms <= 10000 AND r.purpose ~ 'own_car' AND r.defined_in ~ '20261231031500' FROM public.job_registry r WHERE r.jobname = 'place-work-sessions'));
SELECT pg_temp.ok('it does what it did before, and then this', (SELECT starts_with(j.command, s.command) FROM cron.job j JOIN start_job s USING (jobname)));
SELECT pg_temp.is('it owns the column', (SELECT owned_by || ' ' || do_not_write_directly FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND column_name = 'own_car'), 'work_sessions_own_car true');
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, evidence) VALUES (pg_temp.k(514), pg_temp.k(1), pg_temp.k(102), '2026-03-10', '{"evening": true}');
SELECT command AS job_command FROM cron.job WHERE jobname = 'place-work-sessions' \gset
:job_command
SELECT pg_temp.is('its own command asks about the day the step before it found', (SELECT days::text || ' ' || own_car FROM public.work_sessions WHERE id = pg_temp.k(514)), '{2026-03-09} false');

-- A second apply, the undo, and again.
CREATE TEMP TABLE after_first AS SELECT p.proname, md5(p.prosrc) AS body, p.proacl::text AS acl, obj_description(p.oid) AS said FROM pg_proc p WHERE p.proname ~ '^(person_car_|work_)' AND p.pronamespace = 'public'::regnamespace;
CREATE TEMP TABLE answers_first AS SELECT id, own_car FROM public.work_sessions;
\ir ../migrations/20261231031500_work_sessions_own_car.sql
SELECT pg_temp.ok('a second apply changes nothing', NOT EXISTS (SELECT p.proname, md5(p.prosrc), p.proacl::text, obj_description(p.oid) FROM pg_proc p WHERE p.proname ~ '^(person_car_|work_)' AND p.pronamespace = 'public'::regnamespace EXCEPT SELECT * FROM after_first)
  AND NOT EXISTS (SELECT id, own_car FROM public.work_sessions EXCEPT SELECT * FROM answers_first) AND (SELECT count(*) = (SELECT count(*) FROM start_jobs) FROM cron.job));
\ir ../rollbacks/20261231031500_work_sessions_own_car_down.sql
SELECT pg_temp.ok('the undo puts the job and its register row back as they were', NOT EXISTS (SELECT jobid, jobname, schedule, command, active FROM cron.job EXCEPT SELECT * FROM start_jobs)
  AND NOT EXISTS (SELECT * FROM public.job_registry EXCEPT SELECT * FROM start_register));
SELECT pg_temp.ok('and takes the column, the functions and the owner row away, not the evidence', NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.work_sessions'::regclass AND attname = 'own_car' AND NOT attisdropped)
  AND to_regproc('public.person_car_events') IS NULL AND to_regproc('public.person_car_spans') IS NULL AND to_regproc('public.work_sessions_own_car') IS NULL AND to_regproc('public.work_days_open_owner') IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry WHERE column_name = 'own_car') AND (SELECT count(*) > 20 FROM public.vehicle_observations));
\ir ../migrations/20261231031500_work_sessions_own_car.sql
SELECT public.work_sessions_own_car(pg_temp.k(1));
SELECT pg_temp.ok('applied again it finds the same answers', NOT EXISTS (SELECT a.id, a.own_car FROM answers_first a JOIN public.work_sessions w USING (id) WHERE w.user_id = pg_temp.k(1) AND w.own_car IS DISTINCT FROM a.own_car));
SELECT pg_temp.ok('done: work sessions own car contract', true);
