-- Disposable synthetic contract; never production. Every id, name and sentence below is invented.
-- agent_chats_on_cars (20261231083000): a chat with an agent is a source on its cars, whichever door it came through. Each person reads and
-- writes only their own; a message is stored once; the computer's report lands once; a chat held on a computer is listed and gives its text
-- when it is opened; and going on from it opens a new one.
\set ON_ERROR_STOP on
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('fixture.uid', true), '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA auth TO anon, authenticated, service_role;

-- Live shapes (2026-12-30) of what the migration meets, reduced to the columns it reads.
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, status text, merged_into_vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid);
CREATE TABLE public.assistant_platforms(key text PRIMARY KEY, name text NOT NULL);
CREATE TABLE public.session_topic(id uuid PRIMARY KEY);
CREATE TABLE public.done_checks(key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL,
  stall_days integer NOT NULL DEFAULT 7, added_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz, closed_reason text);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.user_id = p_user_id) $$;
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT CASE WHEN v.merged_into_vehicle_id IS NOT NULL THEN v.merged_into_vehicle_id WHEN v.deleted_at IS NULL THEN v.id END FROM public.vehicles v WHERE v.id = p_vehicle_id $$;
-- New functions in public are open to everyone by default here, as they are live.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;

INSERT INTO auth.users VALUES ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'), ('10000000-0000-4000-8000-000000000003');
INSERT INTO public.assistant_platforms VALUES ('claude', 'Claude'), ('chatgpt', 'ChatGPT');
INSERT INTO public.vehicles(id, is_public, deleted_at, status, merged_into_vehicle_id, user_id) VALUES
  ('30000000-0000-4000-8000-000000000001', true, NULL, 'active', NULL, '10000000-0000-4000-8000-000000000001'),
  ('30000000-0000-4000-8000-000000000002', true, NULL, 'active', NULL, NULL),
  ('30000000-0000-4000-8000-000000000003', false, NULL, 'active', NULL, '10000000-0000-4000-8000-000000000002'),
  ('30000000-0000-4000-8000-000000000004', true, now(), 'deleted', NULL, NULL),
  ('30000000-0000-4000-8000-000000000005', true, now(), 'merged', '30000000-0000-4000-8000-000000000001', NULL);

\ir ../migrations/20261231083000_agent_chats_on_cars.sql
\ir ../migrations/20261231101700_vehicle_chats_last_words.sql

CREATE FUNCTION public.assert(ok boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
  BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', message; END IF; END $$;
CREATE FUNCTION public.refuses(statement text, expected text) RETURNS void LANGUAGE plpgsql AS $$
  BEGIN
    BEGIN EXECUTE statement;
    EXCEPTION WHEN OTHERS THEN
      IF SQLSTATE = expected THEN RETURN; END IF;
      RAISE EXCEPTION 'FAIL: % refused with % (%), expected %', statement, SQLSTATE, SQLERRM, expected;
    END;
    RAISE EXCEPTION 'FAIL: unexpectedly admitted %', statement;
  END $$;
-- Speaks as a signed-in person, or as nobody.
CREATE FUNCTION public.am(p text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('fixture.uid', coalesce(p, ''), false) $$;

-- 1. Who may call what. ------------------------------------------------------------------------------------------------
SELECT assert(bool_and(NOT has_function_privilege('anon', p.oid, 'EXECUTE')), 'a signed-out visitor reaches none of it')
FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('agent_runner_of', 'vehicle_chats', 'chat_read', 'chat_say', 'chat_keep_working', 'agent_runner_beat', 'chat_tell', 'chats_land');
SELECT assert(array_agg(p.proname::text ORDER BY p.proname::text COLLATE "C") = ARRAY['chat_keep_working', 'chat_read', 'chat_say', 'vehicle_chats'],
              'a signed-in person has the four that ask who is speaking')
FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
  AND p.proname IN ('agent_runner_of', 'vehicle_chats', 'chat_read', 'chat_say', 'chat_keep_working', 'agent_runner_beat', 'chat_tell', 'chats_land');
SELECT assert(array_agg(p.proname::text ORDER BY p.proname::text COLLATE "C") = ARRAY['agent_runner_beat', 'chat_tell', 'chats_land'], 'the computer has its three')
FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('service_role', p.oid, 'EXECUTE')
  AND p.proname IN ('agent_runner_of', 'vehicle_chats', 'chat_read', 'chat_say', 'chat_keep_working', 'agent_runner_beat', 'chat_tell', 'chats_land');
SELECT assert(bool_and(NOT has_table_privilege(r, t, 'SELECT') AND NOT has_table_privilege(r, t, 'INSERT') AND NOT has_table_privilege(r, t, 'UPDATE')), 'no direct way to the tables')
FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['public.agent_runners', 'public.agent_chats', 'public.agent_chat_cars', 'public.agent_chat_turns']) t;
SELECT assert(bool_and(NOT has_table_privilege('service_role', t, 'INSERT') AND NOT has_table_privilege('service_role', t, 'UPDATE')), 'the service key cannot put words in a person''s mouth')
FROM unnest(ARRAY['public.agent_runners', 'public.agent_chats', 'public.agent_chat_cars', 'public.agent_chat_turns']) t;
SELECT assert(bool_and(c.relrowsecurity), 'row-level security is on') FROM pg_class c WHERE c.relname IN ('agent_runners', 'agent_chats', 'agent_chat_cars', 'agent_chat_turns');

-- 2. Nobody, and a person without a computer. ----------------------------------------------------------------------------
SET ROLE authenticated;
SELECT am(NULL);
SELECT refuses($q$SELECT public.vehicle_chats('30000000-0000-4000-8000-000000000001')$q$, '42501');
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000001', NULL, gen_random_uuid(), 'hello')$q$, '42501');
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(public.vehicle_chats('30000000-0000-4000-8000-000000000001') = '{"computer": null, "touched": 0, "chats": []}'::jsonb, 'no computer, no chats');
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000001', NULL, gen_random_uuid(), 'hello')$q$, 'P0002');
RESET ROLE;

-- 3. The computer says it is there. Asked again at once, its row is not written again; a moved plan line is. ---------------
SET ROLE service_role;
SELECT assert(public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer', 0.55, '2027-01-03 03:00+00') -> 'chats' = '[]'::jsonb, 'nothing waits yet');
RESET ROLE;
UPDATE public.agent_runners SET seen_at = now() - interval '10 seconds';
SET ROLE service_role;
SELECT public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer', 0.55);
SELECT assert((SELECT seen_at < clock_timestamp() - interval '9 seconds' FROM public.agent_runners), 'ten seconds later nothing is written');
SELECT public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer', 0.56);
SELECT assert((SELECT seen_at > clock_timestamp() - interval '5 seconds' AND plan_used = 0.56 AND plan_resets_at = '2027-01-03 03:00+00' FROM public.agent_runners), 'a moved plan line is written, the reset stays');
RESET ROLE;

-- 4. The person opens a chat on the car's page. ---------------------------------------------------------------------------
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert((public.chat_say('30000000-0000-4000-8000-000000000001', NULL, '50000000-0000-4000-8000-000000000001', '  Plan the harness.  ') ->> 'again')::boolean = false, 'opened');
SELECT assert((public.chat_say('30000000-0000-4000-8000-000000000001', NULL, '50000000-0000-4000-8000-000000000001', 'Plan the harness.') ->> 'again')::boolean, 'sent twice is one message');
SELECT assert(v -> 'computer' ->> 'answers' = 'true' AND jsonb_array_length(v -> 'chats') = 1 AND v -> 'chats' -> 0 ->> 'state' = 'new' AND v -> 'chats' -> 0 ->> 'basis' = 'opened'
              AND v -> 'chats' -> 0 ->> 'title' = 'Plan the harness.' AND v -> 'chats' -> 0 ->> 'agent_name' = 'Claude' AND v -> 'chats' -> 0 ->> 'said' = '1', 'it is on the car')
FROM public.vehicle_chats('30000000-0000-4000-8000-000000000001') v;
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000001', NULL, gen_random_uuid(), '   ')$q$, '23514');
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000003', NULL, gen_random_uuid(), 'a private car')$q$, '42501');
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000004', NULL, gen_random_uuid(), 'a deleted car')$q$, '42501');
SELECT refuses($q$SELECT public.chat_say('30000000-0000-4000-8000-000000000005', NULL, gen_random_uuid(), 'a merged car')$q$, '42501');
SELECT refuses($q$SELECT public.chat_say(NULL, NULL, gen_random_uuid(), 'no car')$q$, '42501');
RESET ROLE;

-- 5. Another person reads none of it, and cannot speak in it or stop it. ----------------------------------------------------
SET ROLE service_role;
SELECT public.agent_runner_beat('10000000-0000-4000-8000-000000000002', 'claude', 'Other computer');
RESET ROLE;
SELECT id AS chat FROM public.agent_chats \gset
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000002');
SELECT assert(public.vehicle_chats('30000000-0000-4000-8000-000000000001') -> 'chats' = '[]'::jsonb, 'the list is per person');
SELECT refuses(format('SELECT public.chat_read(%L)', :'chat'), '42501');
SELECT refuses(format('SELECT public.chat_say(NULL, %L, gen_random_uuid(), %L)', :'chat', 'let me in'), '42501');
SELECT refuses($q$SELECT public.chat_say(NULL, NULL, '50000000-0000-4000-8000-000000000001', 'the id of a message that is not mine')$q$, '42501');
SELECT refuses(format('SELECT public.chat_keep_working(%L, true)', :'chat'), '42501');
RESET ROLE;

-- 6. The computer gets the message, works, and is spoken to while it works. --------------------------------------------------
SET ROLE service_role;
SELECT assert(b -> 'chats' -> 0 -> 'waiting' -> 0 ->> 'body' = 'Plan the harness.' AND b -> 'chats' -> 0 -> 'cars' = '["30000000-0000-4000-8000-000000000001"]'::jsonb
              AND b -> 'chats' -> 0 ->> 'external_id' IS NOT NULL AND b -> 'chats' -> 0 -> 'continues' = 'null'::jsonb, 'the message waits, trimmed, with its car')
FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
SELECT assert(public.agent_runner_beat('10000000-0000-4000-8000-000000000002', 'claude', 'Other computer') -> 'chats' = '[]'::jsonb, 'another person''s computer gets nothing');
SELECT assert(public.chat_tell(:'chat', '[]', 'working', 'Reading the cut list', NULL, ARRAY['50000000-0000-4000-8000-000000000001']::uuid[]) ->> 'state' = 'working', 'working');
SELECT assert(public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') -> 'chats' -> 0 -> 'waiting' = '[]'::jsonb, 'taken once');
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT public.chat_say(NULL, :'chat', '50000000-0000-4000-8000-000000000002', 'And the gauges.');
SELECT assert(r ->> 'state' = 'working' AND r ->> 'doing' = 'Reading the cut list' AND r -> 'messages' -> 0 ->> 'taken' = 'true' AND r -> 'messages' -> 1 ->> 'taken' = 'false', 'it keeps working; the second message waits')
FROM public.chat_read(:'chat') r;
RESET ROLE;
SET ROLE service_role;
SELECT assert(r ->> 'added' = '2' AND r ->> 'turns' = '4' AND r ->> 'state' = 'new', 'it was finishing while the person spoke: that message still waits')
FROM public.chat_tell(:'chat', '[{"id": "60000000-0000-4000-8000-000000000001", "kind": "step", "body": "Read the cut list"},
                                 {"id": "60000000-0000-4000-8000-000000000002", "body": "The plan has four parts."}]', 'resting', NULL, NULL, NULL, 1200) r;
SELECT assert(r ->> 'added' = '0' AND r ->> 'turns' = '4', 'the same report again adds nothing')
FROM public.chat_tell(:'chat', '[{"id": "60000000-0000-4000-8000-000000000001", "kind": "step", "body": "Read the cut list"},
                                 {"id": "60000000-0000-4000-8000-000000000002", "body": "The plan has four parts."}]') r;
SELECT refuses(format('SELECT public.chat_tell(%L, %L)', gen_random_uuid(), '[]'), 'P0002');
SELECT refuses(format('SELECT public.chat_tell(%L, %L, %L)', :'chat', '[]', 'dreaming'), '23514');

-- 7. A question, and its answer. ---------------------------------------------------------------------------------------------
SELECT assert(public.chat_tell(:'chat', '[{"id": "60000000-0000-4000-8000-000000000003", "kind": "question", "body": "Which side?", "detail": {"choices": ["Left", "Right"]}}]',
              'waiting', NULL, 'Harness plan', ARRAY['50000000-0000-4000-8000-000000000002']::uuid[]) ->> 'state' = 'waiting', 'it asks');
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT public.chat_say(NULL, :'chat', '50000000-0000-4000-8000-000000000003', 'Left', '60000000-0000-4000-8000-000000000003');
SELECT assert(r ->> 'state' = 'new' AND r ->> 'title' = 'Harness plan' AND r ->> 'tokens_out' = '1200' AND r ->> 'doing' IS NULL
              AND (SELECT string_agg(m ->> 'who' || ':' || (m ->> 'kind'), ' ' ORDER BY (m ->> 'seq')::int) FROM jsonb_array_elements(r -> 'messages') m)
                  = 'person:text person:text agent:step agent:text agent:question person:text'
              AND r -> 'messages' -> 4 -> 'detail' -> 'choices' ->> 1 = 'Right' AND r -> 'messages' -> 5 -> 'detail' ->> 'answers' = '60000000-0000-4000-8000-000000000003', 'in order, with choices and what it answers')
FROM public.chat_read(:'chat') r;
SELECT assert((SELECT string_agg(m ->> 'seq', ' ') FROM jsonb_array_elements(public.chat_read(:'chat', 4) -> 'messages') m) = '5 6', 'those after one');
SELECT assert((SELECT string_agg(m ->> 'seq', ' ') FROM jsonb_array_elements(public.chat_read(:'chat', NULL, 5, 2) -> 'messages') m) = '3 4', 'the nearest before one');
SELECT assert((SELECT string_agg(m ->> 'seq', ' ') FROM jsonb_array_elements(public.chat_read(:'chat', NULL, NULL, 2) -> 'messages') m) = '5 6', 'the newest first');

-- 8. It may keep working, until the person stops it. ---------------------------------------------------------------------------
SELECT assert((public.chat_keep_working(:'chat', true) ->> 'goes_on')::boolean, 'on');
SELECT refuses(format('SELECT public.chat_keep_working(%L, NULL)', :'chat'), '42501');
SELECT assert((public.chat_keep_working(:'chat', false) ->> 'goes_on')::boolean = false, 'off');
RESET ROLE;
SELECT assert((SELECT stopped_at IS NOT NULL FROM public.agent_chats WHERE id = :'chat'), 'the computer sees when it was stopped');

-- 9. Chats held on the computer, listed on their cars. A merged car is followed, a deleted one is left out. -----------------------
SET ROLE service_role;
SELECT refuses($q$SELECT public.chats_land('10000000-0000-4000-8000-000000000001', 'claude', 'nuke-app', '[]')$q$, '23514');
SELECT assert(public.chats_land('10000000-0000-4000-8000-000000000001', 'claude', 'claude-code', '[
  {"external_id": "old-1", "title": "Sort the wires", "turns": 40, "said": 6, "started_at": "2026-05-01T10:00Z", "last_at": "2026-05-01T12:00Z", "cars": [
    {"id": "30000000-0000-4000-8000-000000000005", "basis": "named", "about": false, "mentions": 2, "first_at": "2026-05-01T10:00Z", "last_at": "2026-05-01T11:00Z"},
    {"id": "30000000-0000-4000-8000-000000000001", "basis": "wrote", "mentions": 3, "first_at": "2026-05-01T10:30Z", "last_at": "2026-05-01T12:00Z"},
    {"id": "30000000-0000-4000-8000-000000000002", "basis": "read", "about": false, "first_at": "2026-05-01T10:30Z", "last_at": "2026-05-01T10:31Z"},
    {"id": "30000000-0000-4000-8000-000000000004", "basis": "named", "first_at": "2026-05-01T10:30Z", "last_at": "2026-05-01T10:31Z"}]},
  {"external_id": "old-2", "title": "Paint", "turns": 4, "said": 1, "started_at": "2026-06-01T10:00Z", "last_at": "2026-06-01T10:10Z", "cars": [
    {"id": "30000000-0000-4000-8000-000000000001", "basis": "named", "first_at": "2026-06-01T10:00Z", "last_at": "2026-06-01T10:00Z"}]}]')
  = '{"chats": 2, "cars": 3}'::jsonb, 'two chats, three links');
SELECT assert((SELECT basis = 'wrote' AND about AND mentions = 5 AND first_at = '2026-05-01T10:00Z' FROM public.agent_chat_cars e JOIN public.agent_chats c ON c.id = e.chat_id
               WHERE c.external_id = 'old-1' AND e.vehicle_id = '30000000-0000-4000-8000-000000000001'), 'the merged car and its successor are one link with the strongest reason');
-- the second car was one row of many there: counted on its page, listed only when asked for
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(v ->> 'touched' = '1' AND v -> 'chats' = '[]'::jsonb, 'touched, not about') FROM public.vehicle_chats('30000000-0000-4000-8000-000000000002') v;
SELECT assert(v -> 'chats' -> 0 ->> 'title' = 'Sort the wires' AND v -> 'chats' -> 0 ->> 'other_cars' = '1', 'listed when asked for') FROM public.vehicle_chats('30000000-0000-4000-8000-000000000002', true) v;
SELECT am('10000000-0000-4000-8000-000000000002');
SELECT assert(v ->> 'touched' = '0', 'another person''s chats are not even counted') FROM public.vehicle_chats('30000000-0000-4000-8000-000000000002') v;
RESET ROLE;
SET ROLE service_role;
-- read again: it went on, and no longer touches the second car
SELECT assert(public.chats_land('10000000-0000-4000-8000-000000000001', 'claude', 'claude-code', '[
  {"external_id": "old-1", "title": "Sort the wires", "turns": 42, "said": 7, "started_at": "2026-05-01T10:00Z", "last_at": "2026-05-02T09:00Z", "cars": [
    {"id": "30000000-0000-4000-8000-000000000001", "basis": "wrote", "mentions": 6, "first_at": "2026-05-01T10:00Z", "last_at": "2026-05-02T09:00Z"}]}]')
  = '{"chats": 1, "cars": 1}'::jsonb, 'replaced');
SELECT assert((SELECT count(*) = 1 FROM public.agent_chat_cars e JOIN public.agent_chats c ON c.id = e.chat_id WHERE c.external_id = 'old-1'), 'the link that no longer holds is gone');
RESET ROLE;
-- the app's own chat is a session on the same computer; the index must not take it over
SELECT external_id AS app_session FROM public.agent_chats WHERE id = :'chat' \gset
SET ROLE service_role;
SELECT assert(public.chats_land('10000000-0000-4000-8000-000000000001', 'claude', 'claude-code',
  jsonb_build_array(jsonb_build_object('external_id', :'app_session', 'title', 'taken over', 'turns', 1, 'said', 1, 'started_at', now(), 'last_at', now(), 'cars', '[]'::jsonb))) = '{"chats": 0, "cars": 0}'::jsonb, 'left alone');
SELECT assert((SELECT title = 'Harness plan' AND door = 'nuke-app' FROM public.agent_chats WHERE id = :'chat'), 'still its own');
RESET ROLE;
-- a link made before its car was merged away still shows on the car that stands
INSERT INTO public.agent_chat_cars (chat_id, vehicle_id, basis, first_at, last_at)
  SELECT id, '30000000-0000-4000-8000-000000000005', 'named', now(), now() FROM public.agent_chats WHERE external_id = 'old-2';
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert((SELECT string_agg(c ->> 'title', ' | ' ORDER BY i) FROM jsonb_array_elements(v -> 'chats') WITH ORDINALITY x(c, i)) = 'Harness plan | Paint | Sort the wires', 'the running one first, then the newest')
FROM public.vehicle_chats('30000000-0000-4000-8000-000000000001') v;
SELECT assert(v -> 'chats' -> 1 ->> 'other_cars' = '0', 'the merged car is not another car') FROM public.vehicle_chats('30000000-0000-4000-8000-000000000001') v;
SELECT assert(v -> 'chats' = '[]'::jsonb AND v ->> 'touched' = '0', 'nothing on the car it no longer touches') FROM public.vehicle_chats('30000000-0000-4000-8000-000000000002', true) v;
RESET ROLE;

-- 10. The text of a chat about a car is brought here; opening one puts it first; one that only touched a car waits to be opened. ------
SET ROLE service_role;
SELECT public.chats_land('10000000-0000-4000-8000-000000000001', 'chatgpt', 'codex', '[{"external_id": "old-3", "title": "Time the pages", "turns": 9, "said": 1,
  "started_at": "2026-07-01T10:00Z", "last_at": "2026-07-01T11:00Z", "cars": [{"id": "30000000-0000-4000-8000-000000000001", "basis": "read", "about": false, "first_at": "2026-07-01T10:00Z", "last_at": "2026-07-01T10:00Z"}]}]');
SELECT assert((SELECT string_agg(t ->> 'external_id', ' ' ORDER BY i) FROM jsonb_array_elements(b -> 'texts') WITH ORDINALITY x(t, i)) = 'old-2 old-1', 'the newest first; not the one that only touched it')
FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
RESET ROLE;
SELECT id AS old FROM public.agent_chats WHERE external_id = 'old-1' \gset
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(r ->> 'text_here' = 'false' AND r -> 'messages' = '[]'::jsonb AND r ->> 'turns' = '42', 'its text is on the computer') FROM public.chat_read(:'old') r;
SELECT refuses(format('SELECT public.chat_keep_working(%L, true)', :'old'), '42501');
RESET ROLE;
SET ROLE service_role;
SELECT assert(b -> 'texts' -> 0 = jsonb_build_object('id', :'old', 'door', 'claude-code', 'external_id', 'old-1') AND jsonb_array_length(b -> 'texts') = 2, 'the one that was opened comes first')
FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
SELECT assert(r ->> 'added' = '2' AND r ->> 'state' = 'elsewhere' AND r ->> 'turns' = '42', 'loaded; the list''s count stays')
FROM public.chat_tell(:'old', '[{"id": "70000000-0000-4000-8000-000000000001", "who": "person", "body": "Sort the wires", "said_at": "2026-05-01T10:00Z"},
                                {"id": "70000000-0000-4000-8000-000000000002", "body": "Sorted.", "said_at": "2026-05-01T12:00Z"}]', 'working', p_whole_text => true) r;
SELECT assert(b -> 'texts' -> 0 ->> 'external_id' = 'old-2' AND jsonb_array_length(b -> 'texts') = 1, 'it is here now')
FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
SELECT assert(b -> 'chats' -> 0 ->> 'id' = :'chat' AND jsonb_array_length(b -> 'chats') = 1, 'loaded words are never handed out as a message to act on')
FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(r ->> 'text_here' = 'true' AND r -> 'messages' -> 0 ->> 'who' = 'person' AND (r -> 'messages' -> 1 ->> 'said_at')::timestamptz = '2026-05-01T12:00Z'
              AND (r ->> 'last_at')::timestamptz = '2026-05-02T09:00Z', 'readable, with its own times') FROM public.chat_read(:'old') r;

-- 11. Going on from it opens a new chat; the old one stays as it was. ------------------------------------------------------------------
SELECT public.chat_say('30000000-0000-4000-8000-000000000001', :'old', '50000000-0000-4000-8000-000000000004', 'Go on with the wires.') ->> 'chat' AS next_chat \gset
SELECT assert(:'next_chat' <> :'old' AND r ->> 'state' = 'new' AND r ->> 'door' = 'nuke-app' AND r -> 'continues' ->> 'id' = :'old' AND r -> 'continues' ->> 'title' = 'Sort the wires', 'a new one that goes on from it') FROM public.chat_read(:'next_chat') r;
SELECT assert(r ->> 'state' = 'elsewhere' AND jsonb_array_length(r -> 'messages') = 2, 'the first is untouched') FROM public.chat_read(:'old') r;
SELECT refuses(format('SELECT public.chat_say(NULL, %L, gen_random_uuid(), %L)', :'old', 'without a car'), '42501');
RESET ROLE;
SET ROLE service_role;
SELECT assert(c -> 'continues' ->> 'external_id' = 'old-1' AND c -> 'continues' ->> 'door' = 'claude-code', 'the computer learns where to pick up')
FROM jsonb_array_elements(public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') -> 'chats') c WHERE c ->> 'id' = :'next_chat';
-- the old one goes on in its own door: its text is out of date and is asked for again when opened
SELECT public.chats_land('10000000-0000-4000-8000-000000000001', 'claude', 'claude-code', '[{"external_id": "old-1", "title": "Sort the wires", "turns": 44, "said": 8,
  "started_at": "2026-05-01T10:00Z", "last_at": "2026-05-03T09:00Z", "cars": [{"id": "30000000-0000-4000-8000-000000000001", "basis": "wrote", "first_at": "2026-05-01T10:00Z", "last_at": "2026-05-03T09:00Z"}]}]');
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(r ->> 'text_here' = 'false' AND jsonb_array_length(r -> 'messages') = 2, 'what is here shows; the rest is asked for') FROM public.chat_read(:'old') r;
RESET ROLE;

-- 12. The daily count sees a message nobody took. ---------------------------------------------------------------------------------------
SELECT count_sql AS count_sql FROM public.done_checks WHERE key = 'chat-messages-reach-the-agent' \gset
UPDATE public.agent_chat_turns SET said_at = now() - interval '2 hours' WHERE id = '50000000-0000-4000-8000-000000000004';
CREATE TEMP TABLE counted AS :count_sql;
SELECT assert((SELECT left_n = 1 AND of_n = 5 FROM counted), 'one of five waits over an hour');

-- 13. The computer is handed only what it has to act on: a chat at rest is not one, until it may keep working or is spoken to. ---------
SET ROLE service_role;
SELECT public.chat_tell(c.id, '[]', 'resting', p_taken => ARRAY(SELECT t.id FROM public.agent_chat_turns t WHERE t.chat_id = c.id AND t.who = 'person')) FROM public.agent_chats c WHERE c.door = 'nuke-app';
SELECT assert(public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') -> 'chats' = '[]'::jsonb, 'all at rest');
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT public.chat_keep_working(:'chat', true);
RESET ROLE;
SET ROLE service_role;
SELECT assert(b -> 'chats' -> 0 ->> 'id' = :'chat' AND b -> 'chats' -> 0 ->> 'goes_on' = 'true', 'it may go on') FROM public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') b;
SELECT public.chat_tell(:'chat', '[]', 'waiting');
SELECT assert(public.agent_runner_beat('10000000-0000-4000-8000-000000000001', 'claude', 'Shop computer') -> 'chats' = '[]'::jsonb, 'it waits for the person, so it does not go on');
RESET ROLE;

-- 14. The list carries the agent's newest words; a chat that waits, its open question; a chat held elsewhere, nothing. ------------------------
CREATE FUNCTION public.newest(p_chat uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT c.value FROM jsonb_array_elements(public.vehicle_chats('30000000-0000-4000-8000-000000000001', true) -> 'chats') c WHERE c.value ->> 'id' = p_chat::text $$;
SET ROLE service_role;
SELECT public.chat_tell(:'chat', jsonb_build_array(
  jsonb_build_object('id', '6e000000-0000-4000-8000-000000000001', 'kind', 'question', 'body', 'M6 or M8 at the heads?'),
  jsonb_build_object('id', '6e000000-0000-4000-8000-000000000002', 'kind', 'question', 'body', 'Which side does the battery go on?'),
  jsonb_build_object('id', '6e000000-0000-4000-8000-000000000003', 'kind', 'step', 'body', 'Read the cut list'),
  jsonb_build_object('id', '6e000000-0000-4000-8000-000000000004', 'kind', 'text', 'body', 'The cab box is full. ' || repeat('x', 400)),
  jsonb_build_object('id', '6e000000-0000-4000-8000-000000000005', 'kind', 'step', 'body', 'Wrote the sheet')), 'waiting');
RESET ROLE;
SET ROLE authenticated;
SELECT am('10000000-0000-4000-8000-000000000001');
SELECT assert(n ->> 'state' = 'waiting' AND n -> 'last' ->> 'kind' = 'question' AND n -> 'last' ->> 'body' = 'Which side does the battery go on?', 'it waits: the newest open question')
FROM public.newest(:'chat') n;
SELECT public.chat_say('30000000-0000-4000-8000-000000000001', :'chat', '6e000000-0000-4000-8000-000000000006', 'Driver side.', '6e000000-0000-4000-8000-000000000002');
SELECT assert(n ->> 'state' = 'new' AND n -> 'last' ->> 'kind' = 'text' AND length(n -> 'last' ->> 'body') = 280 AND n -> 'last' ->> 'body' LIKE 'The cab box is full.%', 'spoken to: the agent''s newest words, cut, never the person''s and never a step')
FROM public.newest(:'chat') n;
RESET ROLE;
SET ROLE service_role;
SELECT public.chat_tell(:'chat', '[]', 'waiting', p_taken => ARRAY['6e000000-0000-4000-8000-000000000006']::uuid[]);
RESET ROLE;
SET ROLE authenticated;
SELECT assert(n ->> 'state' = 'waiting' AND n -> 'last' ->> 'body' = 'M6 or M8 at the heads?', 'the answered question is not the one it waits on') FROM public.newest(:'chat') n;
SELECT assert(count(*) > 0 AND bool_and(c.value -> 'last' = 'null'::jsonb), 'a chat held elsewhere brings no words')
FROM jsonb_array_elements(public.vehicle_chats('30000000-0000-4000-8000-000000000001', true) -> 'chats') c WHERE c.value ->> 'state' = 'elsewhere';
RESET ROLE;
SELECT assert(NOT has_function_privilege('anon', 'public.vehicle_chats(uuid, boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.vehicle_chats(uuid, boolean)', 'EXECUTE'), 'signed-in people only, as before');

-- 15. Undo, and again. --------------------------------------------------------------------------------------------------------------------
\ir ../rollbacks/20261231101700_vehicle_chats_last_words_down.sql
SET ROLE authenticated;
SELECT assert(NOT public.newest(:'chat') ? 'last' AND public.newest(:'chat') ->> 'state' = 'waiting', 'the list as it was');
RESET ROLE;
DROP FUNCTION public.newest(uuid);
\ir ../rollbacks/20261231083000_agent_chats_on_cars_down.sql
SELECT assert(to_regclass('public.agent_chats') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('chat_say', 'chats_land', 'agent_runner_of')), 'gone');
\ir ../migrations/20261231083000_agent_chats_on_cars.sql
\ir ../migrations/20261231101700_vehicle_chats_last_words.sql

\echo 'agent chats on cars: person -> computer -> car contract PASS'
