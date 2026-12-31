-- Isolated PostgreSQL 17 contract for 20261231161700_whose_car_question.sql: a person is asked whose car their undecided work was on, one car at a time;
-- the answer settles those sessions and brings the next question.
-- Fixture rows only, in a disposable database; the names are made up. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_whose_car_question -f supabase/sql/test_whose_car_question.sql
-- Sections: the versions before; what is asked, and what is not; the loop; a car that changed hands; two stretches of one car; not knowing; taking it back; the
-- same tap twice; what a paper says beside it; work done later; what the writer refuses; who may answer; what else the statement touches; a second apply; the undo.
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
CREATE FUNCTION pg_temp.refuses(label text, stmt text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN
    IF SQLERRM !~ want THEN RAISE EXCEPTION E'Contract failed: %\n   refused with: %\n  want: %', label, SQLERRM, want; END IF;
    RAISE NOTICE 'PASS %', label; RETURN;
  END;
  RAISE EXCEPTION 'Contract failed: % (accepted)', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
\ir fixtures/library_career_map_base.sql

-- Live shapes (prod, 2026-12-31), the columns the question, the writer and the queue touch.
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.role', true), '') $$;
ALTER TABLE public.vehicles ADD COLUMN deleted_at timestamptz, ADD COLUMN merged_into_vehicle_id uuid, ADD COLUMN year integer, ADD COLUMN make text, ADD COLUMN model text,
  ADD COLUMN user_id uuid, ADD COLUMN owner_id uuid, ADD COLUMN primary_image_url text;
ALTER TABLE public.organizations ADD COLUMN business_name text;
ALTER TABLE public.work_sessions ADD COLUMN days date[], ADD COLUMN updated_at timestamptz DEFAULT now(), ALTER COLUMN vehicle_id DROP NOT NULL, ADD COLUMN owner_confirmed_at timestamptz,
  ADD COLUMN duration_minutes integer, ADD COLUMN metadata jsonb, ADD COLUMN image_count integer, ADD COLUMN start_time timestamptz, ADD COLUMN end_time timestamptz;
CREATE TYPE public.transfer_status AS ENUM ('in_progress', 'completed', 'cancelled');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'ownership', 'provenance', 'media');
CREATE TYPE public.source_category AS ENUM ('owner', 'media');
CREATE TABLE public.profiles (id uuid PRIMARY KEY, full_name text);
CREATE TABLE public.external_identities (id uuid PRIMARY KEY, platform text NOT NULL, handle text NOT NULL, claimed_by_user_id uuid);
CREATE TABLE public.vehicle_ownerships (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), owner_profile_id uuid,
  start_date date, end_date date, owner_identity_id uuid REFERENCES public.external_identities (id), basis text, start_at timestamptz, end_at timestamptz, superseded_at timestamptz);
CREATE TABLE public.ownership_transfers (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), from_user_id uuid,
  to_user_id uuid, status public.transfer_status NOT NULL DEFAULT 'completed', sale_date timestamptz);
CREATE TABLE public.deal_jackets (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), acquisition_date date, sold_date date);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE);
INSERT INTO public.observation_sources (slug) VALUES ('owner-input');
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_key text NOT NULL UNIQUE, label text NOT NULL, data_type text NOT NULL, namespace text NOT NULL,
  category text, applies_to_kinds public.observation_kind[], cardinality text CHECK (cardinality IN ('single', 'multi')), discriminator_key text,
  verification_scope text CHECK (verification_scope IN ('class', 'instance', 'both')), expected_source_categories public.source_category[],
  visibility text CHECK (visibility IN ('shown', 'masked', 'hidden')), description text, ratified_at timestamptz, deprecated_at timestamptz, proposed_by_proposal_id uuid);
-- The registry's gate (20261125133500), with a stand-in that keeps its outline: an open add_property proposal, a citation with the word its category asks for, then the key.
CREATE TABLE public.schema_proposals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), proposed_by_agent_key text NOT NULL, proposal_type text NOT NULL, payload jsonb NOT NULL, evidence jsonb NOT NULL,
  estimated_scope jsonb, status text NOT NULL DEFAULT 'open');
CREATE FUNCTION public.schema_proposal_key_gate(p_proposal_ids uuid[]) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.schema_proposals p WHERE p.id = ANY (p_proposal_ids) AND (p.status <> 'open' OR p.proposal_type <> 'add_property' OR p.payload ->> 'category' <> 'provenance'
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p.evidence) e WHERE e ->> 'role' = 'prototype_row' AND e ->> 'source_table' = 'auction_comments' AND (e ->> 'row_id')::uuid IS NOT NULL
                                                                        AND e ->> 'quote' ~* '\m(own(ed|er|ers|ership)?|bought|sold)\M' AND length(e ->> 'quote') >= 12)))
    THEN RETURN '{"decision": "refused", "reasons": ["stand-in"]}'; END IF;
  INSERT INTO public.observation_properties (property_key, label, data_type, namespace, category, applies_to_kinds, cardinality, discriminator_key, expected_source_categories, description,
    verification_scope, proposed_by_proposal_id, ratified_at)
  SELECT p.payload ->> 'property_key', p.payload ->> 'label', p.payload ->> 'data_type', p.payload ->> 'namespace_request', p.payload ->> 'category',
         ARRAY(SELECT jsonb_array_elements_text(p.payload -> 'applies_to_kinds'))::public.observation_kind[], p.payload ->> 'cardinality', p.payload ->> 'discriminator_key',
         ARRAY(SELECT jsonb_array_elements_text(p.payload -> 'expected_source_categories'))::public.source_category[], p.payload ->> 'description', p.payload ->> 'verification_scope', p.id, now()
    FROM public.schema_proposals p WHERE p.id = ANY (p_proposal_ids);
  UPDATE public.schema_proposals SET status = 'approved' WHERE id = ANY (p_proposal_ids);
  RETURN '{"decision": "ratified"}'; END $$;
INSERT INTO public.observation_properties (property_key, label, data_type, namespace) VALUES ('garage_relationship', 'Account-stated vehicle relationship', 'jsonb', 'core');
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), subject_type text, subject_id uuid,
  property_id uuid REFERENCES public.observation_properties (id), source_id uuid REFERENCES public.observation_sources (id), source_identifier text, observed_at timestamptz NOT NULL DEFAULT '2026-10-30',
  observer_raw jsonb, kind public.observation_kind NOT NULL, content_text text, content_hash text, structured_data jsonb NOT NULL DEFAULT '{}', extraction_metadata jsonb,
  is_superseded boolean DEFAULT false, superseded_by uuid, superseded_at timestamptz, lineage_chain uuid[], submitted_by_user_id uuid, extraction_method text, confidence text, confidence_score numeric);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), taken_at timestamptz, is_external boolean);
CREATE TABLE public.organization_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), organization_id uuid REFERENCES public.organizations (id),
  relationship_type text, status text DEFAULT 'active');
CREATE FUNCTION public.platform_organization_label(p_organization_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('kind', 'organization', 'name', (SELECT coalesce(o.business_name, o.name) FROM public.organizations o WHERE o.id = p_organization_id)) $$;
CREATE FUNCTION public.work_sessions_place_from_library(p_user uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
CREATE FUNCTION public.work_sessions_set_longitude(p_user uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
-- The rest of the queue, short: one decision somebody else waits for, then the work days it is handed.
CREATE FUNCTION public.viewer_identity_bridge(p_user uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
CREATE FUNCTION public.job_reader_viewer(p_context text, p_slots text[], p_bridge jsonb, p_money_visible boolean) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('context', p_context) $$;
CREATE FUNCTION public.signature_queue_extend(p_uid uuid, p_base jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT p_base || jsonb_build_object('items', jsonb_build_array(jsonb_build_object('kind', 'offer_to_accept', 'ref_id', 'an offer')) || (p_base -> 'items'),
    'coverage', p_base -> 'coverage' || jsonb_build_object('returned', 1 + jsonb_array_length(p_base -> 'items'), 'total', 1 + (p_base #>> '{coverage,total}')::integer,
      'kinds', '["offer_to_accept", "work_session"]'::jsonb, 'by_kind', '{"offer_to_accept": {"returned": 1}}'::jsonb)) $$;

SELECT public.job_registry_register('place-work-sessions', 'fixture', 'fixture', 9000, 2, 0.2, interval '1 day', 0.02, 'fixture', 'fixture');
\ir ../rollbacks/20261231031500_work_sessions_own_car_down.sql
\ir ../migrations/20261231031500_work_sessions_own_car.sql
-- The four functions as they were live before this; the same file is the undo.
\ir ../rollbacks/20261231161700_whose_car_question_down.sql
CREATE FUNCTION pg_temp.bodies() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(p.proname || ' ' || md5(p.prosrc), ', ' ORDER BY p.proname) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('person_car_events', 'person_car_spans', 'record_garage_owner_correction', 'my_signature_queue', 'answer_whose_car', 'whose_car_questions') $$;
SELECT pg_temp.is('before: the versions read live on 2026-12-31', pg_temp.bodies(),
  'my_signature_queue eac7a971eb1f06006d8d826ac005f13a, person_car_events c24a828afe55c14bf4c39f4511c6e516, person_car_spans 1c88bc5961ca7878ff2fe830ca86a490, record_garage_owner_correction b6bfae7abc1729113f27d24eab71ba95');
CREATE TEMP TABLE bodies_before AS SELECT pg_temp.bodies() AS b;
CREATE TEMP TABLE rights_before AS SELECT p.proname, p.proacl::text FROM pg_proc p WHERE p.proname IN ('person_car_events', 'person_car_spans', 'record_garage_owner_correction', 'my_signature_queue');

-- Person 1 is Ada Byron, person 2 Grace Murray.
INSERT INTO auth.users SELECT pg_temp.k(n) FROM generate_series(1, 3) n;
INSERT INTO public.profiles VALUES (pg_temp.k(1), 'Ada Byron'), (pg_temp.k(2), 'Grace Murray');
INSERT INTO public.vehicles (id, year, make, model) SELECT pg_temp.k(n), 1900 + n - 100, 'Make', 'Car ' || n FROM generate_series(101, 140) n;
INSERT INTO public.organizations (id, name, business_name) VALUES (pg_temp.k(801), 'x', 'Fixture Motors'), (pg_temp.k(802), 'Fixture Trim', NULL);
CREATE FUNCTION pg_temp.work(car integer, first_day date, n integer, step integer DEFAULT 1, who integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.work_sessions (user_id, vehicle_id, session_date) SELECT pg_temp.k(who), pg_temp.k(car), first_day + step * i FROM generate_series(0, n - 1) i $$;
CREATE FUNCTION pg_temp.title(car integer, issued date, theirs boolean) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, structured_data)
  VALUES (pg_temp.k(car), 'ownership', pg_temp.k(1), jsonb_build_object('title_issue_date', issued, 'title_names_uploader', theirs)) $$;
-- the queue and the answer as somebody who is signed in
CREATE FUNCTION public.t_queue(who integer) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN
  PERFORM set_config('request.uid', md5(who::text), true), set_config('request.role', 'authenticated', true); SET LOCAL ROLE authenticated; r := public.my_signature_queue(); RESET ROLE; RETURN r; END $$;
CREATE FUNCTION public.t_answer(who integer, car integer, d1 date, d2 date, whose text, changed date DEFAULT NULL, req uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN
  PERFORM set_config('request.uid', md5(who::text), true), set_config('request.role', 'authenticated', true); SET LOCAL ROLE authenticated;
  r := public.answer_whose_car(md5(car::text)::uuid, d1, d2, whose, changed, req); RESET ROLE; RETURN r; END $$;
CREATE FUNCTION pg_temp.asked(who integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', q.i #>> '{vehicle_label,text}', q.i ->> 'sessions', q.i ->> 'from', q.i ->> 'until'), ', ' ORDER BY q.n)
    FROM jsonb_array_elements(public.t_queue(who) #> '{questions,items}') WITH ORDINALITY AS q (i, n) $$;
CREATE FUNCTION pg_temp.left_open(who integer) RETURNS text LANGUAGE sql AS $$ SELECT concat_ws(' ', q.q ->> 'cars', q.q ->> 'sessions') FROM (SELECT public.t_queue(who) -> 'questions' AS q) q $$;
CREATE FUNCTION pg_temp.own(car integer, who integer DEFAULT 1) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(z.own_car::text, 'open') || ' ' || z.n, ', ' ORDER BY z.first) FROM (
    SELECT s.own_car, count(*) AS n, min(s.session_date) AS first FROM public.work_sessions s WHERE s.user_id = pg_temp.k(who) AND s.vehicle_id = pg_temp.k(car) GROUP BY 1) z $$;
CREATE FUNCTION pg_temp.said(car integer, who integer DEFAULT 1) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg((o.structured_data #> '{correction,worked_on}')::text, ' AND ') FROM public.vehicle_observations o
   WHERE o.vehicle_id = pg_temp.k(car) AND o.submitted_by_user_id = pg_temp.k(who) AND o.structured_data -> 'correction' ? 'worked_on' AND o.is_superseded IS NOT TRUE $$;

\ir ../migrations/20261231161700_whose_car_question.sql
CREATE TEMP TABLE bodies_after AS SELECT pg_temp.bodies() AS b;

-- What is asked, and what is not.
SELECT pg_temp.is('nobody has work: nothing is asked', pg_temp.asked(1), NULL);
SELECT pg_temp.is('and none is open', pg_temp.left_open(1), '0 0');
SELECT pg_temp.work(101, '2024-01-06', 5), pg_temp.work(102, '2024-03-01', 9, 7), pg_temp.work(103, '2025-05-05', 3), pg_temp.work(104, '2025-06-01', 2);
-- 105 stands for no car, 106 was merged into another, 107 is deleted, 108 is settled by a title, 109 was worked on by somebody else
SELECT pg_temp.work(105, '2025-01-01', 20), pg_temp.work(106, '2025-01-01', 20), pg_temp.work(107, '2025-01-01', 20), pg_temp.work(108, '2025-01-01', 20), pg_temp.work(109, '2025-01-01', 4, 1, 2);
UPDATE public.vehicles SET make = 'UNRESOLVED' WHERE id = pg_temp.k(105);
UPDATE public.vehicles SET merged_into_vehicle_id = pg_temp.k(101) WHERE id = pg_temp.k(106);
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.k(107);
SELECT pg_temp.title(108, '2024-12-01', true);
SELECT pg_temp.is('one question a car, the one with most work first; not a row without a car, a merged, a deleted or a settled one, nor somebody else''s',
  pg_temp.asked(1), '1902 Make Car 102 9 2024-03-01 2024-04-26, 1901 Make Car 101 5 2024-01-06 2024-01-10, 1903 Make Car 103 3 2025-05-05 2025-05-07, 1904 Make Car 104 2 2025-06-01 2025-06-02');
SELECT pg_temp.is('the other person is asked about theirs', pg_temp.asked(2), '1909 Make Car 109 4 2025-01-01 2025-01-04');
SELECT pg_temp.is('how many cars and sessions are open in all', pg_temp.left_open(1), '4 19');
SELECT pg_temp.is('why each is open: nothing on record says whose it was', (SELECT string_agg(DISTINCT q.i ->> 'missing', ' ') FROM jsonb_array_elements(public.t_queue(1) #> '{questions,items}') AS q (i)), 'owner');
SELECT pg_temp.is('beside what waits for a signature, which is as before', (SELECT concat_ws(' | ', q.q -> 'items', q.q #> '{coverage,kinds}', q.q #> '{coverage,total}') FROM (SELECT public.t_queue(1) AS q) q),
  '[{"kind": "offer_to_accept", "ref_id": "an offer"}] | ["offer_to_accept", "work_session"] | 1');
UPDATE public.vehicles SET primary_image_url = 'https://example.test/lead.jpg' WHERE id = pg_temp.k(102);
INSERT INTO public.organization_vehicles (vehicle_id, organization_id, relationship_type, status) VALUES (pg_temp.k(102), pg_temp.k(801), 'owner', 'active'), (pg_temp.k(102), pg_temp.k(802), 'work_location', 'active'),
  (pg_temp.k(102), pg_temp.k(802), 'consigner', 'archived');
CREATE TEMP TABLE first_item AS SELECT q.i FROM jsonb_array_elements(public.t_queue(1) #> '{questions,items}') WITH ORDINALITY AS q (i, n) ORDER BY q.n LIMIT 1;
SELECT pg_temp.is('with the car''s lead photo', (SELECT i ->> 'photo' FROM first_item), 'https://example.test/lead.jpg');
SELECT pg_temp.is('and the shop on file as its owner, not where it was worked on', (SELECT i ->> 'on_file' FROM first_item), '[{"as": "owner", "name": "Fixture Motors"}]');
SELECT pg_temp.is('what to send back, and what it binds', (SELECT concat_ws(' | ', i #>> '{sign,rpc}', i #>> '{sign,args_hint}', i #>> '{sign,binds}', i #>> '{sign,does_not_bind}') FROM first_item),
  format('answer_whose_car | {"p_from": "2024-03-01", "p_until": "2024-04-26", "p_vehicle_id": "%s"} | ["your own word on whose car it was on the days you worked on it"] | ["title", "the car''s ownership record", "payment"]', pg_temp.k(102)));

-- The loop: the answer settles what the question promised, and the reply holds the question that is next in the queue.
CREATE TEMP TABLE reply AS SELECT public.t_answer(1, 102, '2024-03-01', '2024-04-26', 'other') AS r;
SELECT pg_temp.is('not mine: all nine are somebody else''s at once', pg_temp.own(102), 'false 9');
SELECT pg_temp.is('the reply counts them and what is left', (SELECT concat_ws(' ', r ->> 'sessions', r ->> 'settled', r ->> 'cars_left', r ->> 'sessions_left') FROM reply), '9 9 3 10');
SELECT pg_temp.is('and brings the next question', (SELECT r #>> '{next,vehicle_label,text}' FROM reply), '1901 Make Car 101');
SELECT pg_temp.is('which is the first of the queue now', pg_temp.asked(1), '1901 Make Car 101 5 2024-01-06 2024-01-10, 1903 Make Car 103 3 2025-05-05 2025-05-07, 1904 Make Car 104 2 2025-06-01 2025-06-02');
SELECT pg_temp.is('mine: all five are theirs', concat_ws(' ', public.t_answer(1, 101, '2024-01-06', '2024-01-10', 'own') #>> '{next,vehicle_label,text}', '|', pg_temp.own(101)), '1903 Make Car 103 | true 5');
SELECT pg_temp.is('the statement, by whom, how it is keyed and in which words', (SELECT concat_ws(' | ', o.structured_data #>> '{correction}', o.structured_data ->> 'intake_actor', o.structured_data ->> 'is_public', p.property_key, o.kind, o.content_text)
    FROM public.vehicle_observations o JOIN public.observation_properties p ON p.id = o.property_id WHERE o.vehicle_id = pg_temp.k(101) AND o.structured_data -> 'correction' ? 'worked_on'),
  '{"worked_on": [{"from": "2024-01-06", "until": "2024-01-10", "whose": "own"}]} | account | false | whose_car_worked_on | provenance | Whose car was it on the days you worked on it, 2024-01-06 to 2024-01-10? Mine.');
SELECT pg_temp.ok('under its own key, not as a tie to the garage', (SELECT o.structured_data ? 'whose_car_worked_on' AND NOT o.structured_data ? 'garage_relationship' FROM public.vehicle_observations o WHERE o.vehicle_id = pg_temp.k(101) AND o.extraction_method = 'garage_owner_correction_v1'));

-- A car that changed hands while they worked on it.
SELECT pg_temp.is('it became theirs on a day: the days before were somebody else''s', concat_ws(' | ', public.t_answer(1, 103, '2025-05-05', '2025-05-07', 'own', '2025-05-06') ->> 'settled', pg_temp.own(103), pg_temp.said(103)),
  '3 | false 1, true 2 | [{"from": "2025-05-05", "until": "2025-05-05", "whose": "other"}, {"from": "2025-05-06", "until": "2025-05-07", "whose": "own"}]');
SELECT pg_temp.is('it stopped being theirs on a day', concat_ws(' | ', public.t_answer(1, 104, '2025-06-01', '2025-06-02', 'other', '2025-06-02') #>> '{next}', pg_temp.own(104)), 'true 1, false 1');
SELECT pg_temp.work(118, '2021-03-01', 6, 7);
SELECT pg_temp.is('about when is enough: it is kept as the last day of work before it and the first after', concat_ws(' | ', public.t_answer(1, 118, '2021-03-01', '2021-04-05', 'own', '2021-03-17') ->> 'settled', pg_temp.own(118), pg_temp.said(118)),
  '6 | false 3, true 3 | [{"from": "2021-03-01", "until": "2021-03-15", "whose": "other"}, {"from": "2021-03-22", "until": "2021-04-05", "whose": "own"}]');
SELECT pg_temp.is('and said so', (SELECT o.content_text FROM public.vehicle_observations o WHERE o.vehicle_id = pg_temp.k(118) AND o.extraction_method = 'garage_owner_correction_v1'),
  'Whose car was it on the days you worked on it, 2021-03-01 to 2021-04-05? It became mine: not up to 2021-03-15, from 2021-03-22 on.');
SELECT pg_temp.is('the days between the two are left open', (SELECT string_agg(concat_ws(' ', c.from_day, coalesce(c.own::text, c.missing)), ', ' ORDER BY c.from_day) FROM public.person_car_spans(pg_temp.k(1), ARRAY[pg_temp.k(118)]) c),
  '-infinity owner, 2021-03-01 false, 2021-03-15 false, 2021-03-16 arrival, 2021-03-22 true, 2021-04-05 true');
SELECT pg_temp.is('nothing is left to ask', concat_ws(' ', pg_temp.asked(1), pg_temp.left_open(1)), '0 0');

-- Two stretches of one car: a title of theirs in the middle settles the days after it, and leaves two questions. One at a time.
SELECT pg_temp.work(110, '2023-01-01', 4), pg_temp.title(110, '2023-06-01', true), pg_temp.title(110, '2024-01-01', false), pg_temp.work(110, '2024-02-01', 6);
SELECT pg_temp.is('the larger one first', pg_temp.asked(1), '1910 Make Car 110 6 2024-02-01 2024-02-06');
SELECT pg_temp.is('then the other one of the same car', (SELECT concat_ws(' ', r #>> '{next,vehicle_label,text}', r #>> '{next,from}', r #>> '{next,until}') FROM (SELECT public.t_answer(1, 110, '2024-02-01', '2024-02-06', 'other') AS r) x), '1910 Make Car 110 2023-01-01 2023-01-04');
SELECT pg_temp.is('and none after that', public.t_answer(1, 110, '2023-01-01', '2023-01-04', 'own') ->> 'cars_left', '0');
SELECT pg_temp.is('both stand in one statement, in order', pg_temp.said(110), '[{"from": "2023-01-01", "until": "2023-01-04", "whose": "own"}, {"from": "2024-02-01", "until": "2024-02-06", "whose": "other"}]');
SELECT pg_temp.is('the first of the two was superseded, not changed', (SELECT string_agg(o.is_superseded || ' ' || (o.superseded_by IS NOT NULL) || ' ' || jsonb_array_length(o.structured_data #> '{correction,worked_on}'), ', ' ORDER BY o.is_superseded DESC)
  FROM public.vehicle_observations o WHERE o.vehicle_id = pg_temp.k(110) AND o.extraction_method = 'garage_owner_correction_v1'), 'true true 1, false false 2');
SELECT pg_temp.is('each has its sessions', pg_temp.own(110), 'true 4, false 6');

-- They don't know: that is an answer too. Nothing is settled, nobody asks again, and the next question comes.
SELECT pg_temp.work(116, '2022-01-01', 3), pg_temp.work(117, '2022-01-01', 2);
SELECT pg_temp.is('unknown', (SELECT concat_ws(' | ', r ->> 'settled', r #>> '{next,vehicle_label,text}', r ->> 'cars_left', pg_temp.own(116), pg_temp.said(116)) FROM (SELECT public.t_answer(1, 116, '2022-01-01', '2022-01-03', 'unknown') AS r) x),
  '0 | 1917 Make Car 117 | 1 | open 3 | [{"from": "2022-01-01", "until": "2022-01-03", "whose": "unknown"}]');
SELECT pg_temp.is('and later they do', concat_ws(' | ', public.t_answer(1, 116, '2022-01-01', '2022-01-03', 'other') ->> 'settled', pg_temp.own(116)), '3 | false 3');
SELECT pg_temp.is('the last one', public.t_answer(1, 117, '2022-01-01', '2022-01-02', 'own') #>> '{next}', NULL);

-- Another answer to the same days replaces the first, also to a part of them; taking it back opens the question again.
SELECT pg_temp.is('three days in the middle were theirs after all', concat_ws(' | ', public.t_answer(1, 110, '2024-02-03', '2024-02-05', 'own') ->> 'settled', pg_temp.said(110)),
  '3 | [{"from": "2023-01-01", "until": "2023-01-04", "whose": "own"}, {"from": "2024-02-01", "until": "2024-02-02", "whose": "other"}, {"from": "2024-02-03", "until": "2024-02-05", "whose": "own"}, {"from": "2024-02-06", "until": "2024-02-06", "whose": "other"}]');
SELECT pg_temp.is('taken back: open, and asked again', concat_ws(' | ', public.t_answer(1, 101, '2024-01-06', '2024-01-10', 'take_back') ->> 'settled', pg_temp.own(101), pg_temp.asked(1), pg_temp.said(101)),
  '0 | open 5 | 1901 Make Car 101 5 2024-01-06 2024-01-10 | []');
SELECT pg_temp.refuses('there must be something to take back', format('SELECT public.t_answer(1, 120, %L, %L, %L)', '2024-01-06', '2024-01-10', 'take_back'), 'no work of yours');

-- The same tap sent twice is one answer.
SELECT pg_temp.is('twice the same request', concat_ws(' ', public.t_answer(1, 101, '2024-01-06', '2024-01-10', 'own', NULL, pg_temp.k(7001)) ->> 'settled',
  public.t_answer(1, 101, '2024-01-06', '2024-01-10', 'own', NULL, pg_temp.k(7001)) ->> 'settled'), '5 5');
SELECT pg_temp.is('is filed once', (SELECT count(*)::text FROM public.vehicle_observations o WHERE o.content_hash = md5('garage-correction:' || pg_temp.k(1) || ':' || pg_temp.k(7001))), '1');

-- A paper that says otherwise: the days stay open where the two meet, and they are not asked again.
SELECT pg_temp.work(111, '2024-01-01', 10), pg_temp.title(111, '2024-01-05', false);
SELECT pg_temp.is('a title in another name settles its own day', (SELECT string_agg(concat_ws(' ', c.from_day, coalesce(c.own::text, c.missing)), ', ' ORDER BY c.from_day) FROM public.person_car_spans(pg_temp.k(1), ARRAY[pg_temp.k(111)]) c),
  '-infinity owner, 2024-01-05 false, 2024-01-06 owner');
SELECT pg_temp.is('the days around it are two questions', pg_temp.asked(1), '1911 Make Car 111 5 2024-01-06 2024-01-10');
SELECT pg_temp.is('they say all ten were theirs', concat_ws(' | ', public.t_answer(1, 111, '2024-01-01', '2024-01-10', 'own') ->> 'cars_left', pg_temp.own(111)), '0 | true 2, open 7, false 1');

-- Work done later. What they said was not theirs stays so; what was theirs stays theirs.
SELECT pg_temp.work(102, '2024-07-01', 3), pg_temp.work(101, '2024-07-01', 3);
SELECT public.work_sessions_own_car(pg_temp.k(1));
SELECT pg_temp.is('back in the shop, still not theirs, and nobody asks', concat_ws(' | ', pg_temp.own(102), pg_temp.own(101), pg_temp.asked(1)), 'false 12 | true 8');
SELECT pg_temp.title(102, '2024-08-01', true), pg_temp.work(102, '2024-09-01', 2);
SELECT public.work_sessions_own_car(pg_temp.k(1));
SELECT pg_temp.is('then a title of theirs: the days between are open, the rest is settled', concat_ws(' | ', pg_temp.own(102), pg_temp.asked(1)), 'false 9, open 3, true 2 | 1902 Make Car 102 3 2024-07-01 2024-07-03');

-- What the writer refuses, whoever calls it.
CREATE FUNCTION pg_temp.files(claim jsonb, car integer DEFAULT 103, standing boolean DEFAULT true) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT public.record_garage_owner_correction(%L, %L, gen_random_uuid(), %L, ''said'', ''test'', %L)', pg_temp.k(1), pg_temp.k(car), jsonb_build_object('worked_on', claim),
    (SELECT o.id FROM public.vehicle_observations o WHERE standing AND o.vehicle_id = pg_temp.k(car) AND o.structured_data -> 'correction' ? 'worked_on' AND o.is_superseded IS NOT TRUE)) $$;
SELECT set_config('request.role', 'service_role', false);
SELECT pg_temp.refuses('not a list', pg_temp.files('{"whose": "own"}'), 'stretches of days required');
SELECT pg_temp.refuses('another word than own or other', pg_temp.files('[{"whose": "mine", "from": "2025-05-05", "until": "2025-05-07"}]'), 'own, other or unknown');
SELECT pg_temp.refuses('a day that is not exact', pg_temp.files('[{"whose": "own", "from": "2025-05", "until": "2025-05-07"}]'), 'exact day');
SELECT pg_temp.refuses('more than it asks', pg_temp.files('[{"whose": "own", "from": "2025-05-05", "until": "2025-05-07", "name": "x"}]'), 'exact day');
SELECT pg_temp.refuses('backwards', pg_temp.files('[{"whose": "own", "from": "2025-05-07", "until": "2025-05-05"}]'), 'in order');
SELECT pg_temp.refuses('two that overlap', pg_temp.files('[{"whose": "own", "from": "2025-05-05", "until": "2025-05-07"}, {"whose": "other", "from": "2025-05-07", "until": "2025-05-08"}]'), 'in order');
SELECT pg_temp.refuses('the future', pg_temp.files(format('[{"whose": "own", "from": "2025-05-05", "until": "%s"}]', current_date + 30)::jsonb), 'not in the future');
SELECT pg_temp.refuses('a car they never worked on', pg_temp.files('[{"whose": "own", "from": "2025-05-05", "until": "2025-05-07"}]', 121), 'no work of this account');
SELECT pg_temp.refuses('a second statement beside the one that stands', pg_temp.files('[{"whose": "own", "from": "2025-05-05", "until": "2025-05-07"}]', 103, false), 'name the preceding correction');
SELECT set_config('request.role', '', false);
SELECT pg_temp.refuses('the day it changed must lie inside', 'SELECT public.t_answer(1, 103, ''2025-05-05'', ''2025-05-07'', ''own'', ''2025-05-05'')', 'lies after the first day');
SELECT pg_temp.refuses('nor after the last', 'SELECT public.t_answer(1, 103, ''2025-05-05'', ''2025-05-07'', ''own'', ''2025-05-08'')', 'lies after the first day');
SELECT pg_temp.refuses('another answer', 'SELECT public.t_answer(1, 103, ''2025-05-05'', ''2025-05-07'', ''maybe'')', 'own, other, unknown or take_back');
SELECT pg_temp.refuses('days they did not work on it', 'SELECT public.t_answer(1, 103, ''2019-05-05'', ''2019-05-07'', ''own'')', 'no work of yours');

-- Who may answer: only the signed-in person, and only for themselves.
SELECT pg_temp.refuses('somebody else about work that is not theirs', 'SELECT public.t_answer(2, 103, ''2025-05-05'', ''2025-05-07'', ''own'')', 'no work of yours');
SELECT pg_temp.is('and it changed nothing', concat_ws(' ', pg_temp.own(103), pg_temp.said(103, 2)), 'false 1, true 2');
CREATE FUNCTION public.t_nobody() RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.uid', '', true); RETURN public.answer_whose_car(md5('103')::uuid, '2025-05-05', '2025-05-07', 'own'); END $$;
SELECT pg_temp.refuses('nobody signed in', 'SELECT public.t_nobody()', 'Sign-in required');
SELECT pg_temp.is('rights: the answer for people who are signed in, the rest for nobody through the API',
  (SELECT string_agg(concat_ws(' ', p.proname, has_function_privilege('anon', p.oid, 'EXECUTE'), has_function_privilege('authenticated', p.oid, 'EXECUTE')), ', ' ORDER BY p.proname) FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('answer_whose_car', 'whose_car_questions')),
  'answer_whose_car f t, whose_car_questions f f');
SELECT pg_temp.ok('the rights of the four it changes are as before', NOT EXISTS (SELECT 1 FROM rights_before b JOIN pg_proc p ON p.proname = b.proname WHERE p.proacl::text IS DISTINCT FROM b.proacl));

-- What else a statement of theirs says is read as before: their tie to a car, and since when.
INSERT INTO public.vehicle_observations (vehicle_id, kind, submitted_by_user_id, extraction_method, structured_data) VALUES
  (pg_temp.k(112), 'provenance', pg_temp.k(1), 'garage_owner_correction_v1', '{"correction": {"relationship": {"roles": ["owner_current"], "start_date": "2026-03-10"}}}'),
  (pg_temp.k(113), 'provenance', pg_temp.k(1), 'garage_owner_correction_v1', '{"correction": {"relationship": {"roles": ["owner_past"], "start_date": "2026-03-10", "end_date": "2026-06-10"}}}'),
  (pg_temp.k(114), 'provenance', pg_temp.k(1), 'garage_owner_correction_v1', '{"correction": {"relationship": {"roles": ["consignment", "owner_current"]}}}'),
  (pg_temp.k(115), 'provenance', pg_temp.k(1), 'garage_owner_correction_v1', '{"correction": {"cover_image_id": "x"}}');
SELECT pg_temp.is('ties to cars', (SELECT string_agg(concat_ws(' ', v.n, e.on_day, e.says, e.witness), ', ' ORDER BY v.n, e.on_day, e.says) FROM generate_series(112, 115) AS v (n)
    LEFT JOIN LATERAL public.person_car_events(pg_temp.k(1), ARRAY[pg_temp.k(v.n)]) e ON true),
  '112 2026-03-10 arrived own_word, 112 2026-10-30 held own_word, 113 2026-03-10 arrived own_word, 113 2026-06-10 left own_word, 113 2026-10-30 other own_word, 114 -infinity other own_word, 114 2026-10-30 other own_word, 115');
SELECT pg_temp.ok('every day of every car still has one answer', NOT EXISTS (
  SELECT 1 FROM generate_series(101, 120) AS v (n) CROSS JOIN LATERAL (
    SELECT c.from_day, c.until_day, lag(c.until_day) OVER (ORDER BY c.from_day) AS before, lead(c.from_day) OVER (ORDER BY c.from_day) AS after FROM public.person_car_spans(pg_temp.k(1), ARRAY[pg_temp.k(v.n)]) c) z
   WHERE z.from_day >= z.until_day OR (z.before IS NULL AND z.from_day <> '-infinity') OR (z.before IS NOT NULL AND z.before <> z.from_day) OR (z.after IS NULL AND z.until_day <> 'infinity')));

-- A second apply changes nothing; a version somebody else changed is refused; the undo.
\ir ../migrations/20261231161700_whose_car_question.sql
SELECT pg_temp.is('a second apply', pg_temp.bodies(), (SELECT b FROM bodies_after));
SELECT pg_temp.is('one property, private, through the registry''s gate', (SELECT concat_ws(' ', count(*), min(o.namespace), min(o.visibility), min(p.status)) FROM public.observation_properties o
  JOIN public.schema_proposals p ON p.id = o.proposed_by_proposal_id WHERE o.property_key = 'whose_car_worked_on'), '1 core hidden approved');
CREATE OR REPLACE FUNCTION public.person_car_spans(p_user uuid, p_vehicles uuid[]) RETURNS TABLE (vehicle_id uuid, from_day date, until_day date, own boolean, witness text, missing text)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, NULL::date, NULL::date, NULL::boolean, NULL::text, NULL::text WHERE false $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231161700_whose_car_question.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a version somebody else changed is left alone', (SELECT p.prosrc ~ 'WHERE false' FROM pg_proc p WHERE p.proname = 'person_car_spans'));
\ir ../rollbacks/20261231161700_whose_car_question_down.sql
SELECT pg_temp.is('the undo brings the four back and drops the rest', pg_temp.bodies(), (SELECT b FROM bodies_before));
SELECT pg_temp.is('the statements stay, and nobody is asked', concat_ws(' ', (SELECT count(*) > 3 FROM public.vehicle_observations WHERE structured_data -> 'correction' ? 'worked_on'), public.t_queue(1) ? 'questions'), 't f');
\ir ../migrations/20261231161700_whose_car_question.sql
SELECT pg_temp.is('and it can be applied again', pg_temp.bodies() || (SELECT p.namespace || coalesce(p.deprecated_at::text, '') FROM public.observation_properties p WHERE p.property_key = 'whose_car_worked_on'), (SELECT b || 'core' FROM bodies_after));
