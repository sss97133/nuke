-- A chat with an agent is a source on the cars it is about, whichever door it came through.
--
-- WHY (Skylar, 2026-12-30): "its the provenance foundation for all chats that ever reference the vehicle". People work on a car by talking to
-- an agent from wherever they are: Claude Code or Codex on a computer, an assistant with the Nuke connector, the app. None of it shows on the
-- car. Read that evening: no table holds a chat as a source. session_topic lists 461 Claude chats as arrays of ids without keys, was filled
-- once on 2026-05-24, and no function or view reads it. vehicle_agent_messages (4 rows) hangs off one agent row per car, so a chat about two
-- cars has no place there. The app's own chat (edge function vehicle-agent) answers one question at a time and forgets it on close.
--
-- SHAPE
--   agent_runners       one computer that runs a person's agents. It asks for work, so a chat written on the phone runs there, on that
--                       person's own login.
--   agent_chats         one chat: the agent (assistant_platforms), the door it came through, and its own id behind that door.
--   agent_chat_cars     chat x car, with the strongest reason, and whether the work was on that car or only touched it.
--   agent_chat_turns    one message: what the person said, what the agent said, a step it took, a question it has, a file it made.
--   For the person:     vehicle_chats(car, all) · chat_read(chat) · chat_say(car, chat, turn, words) · chat_keep_working(chat, on)
--   For the computer:   agent_runner_beat · chat_tell · chats_land (service role only)
--
-- RULES
--   A chat is its person's alone. RLS is on with no policy; every function for a person compares auth.uid().
--   Chats on a computer are read only by the runner its person started there. No runner, nothing is listed.
--   A chat held on the person's computer is listed with its first words, times and counts. The text of one about a car is brought here too, so
--   the computer is not its only copy (8,877 of 8,897 chats of April to September had lost their file by 30 December); the rest when opened.
--   Saying something in such a chat opens a new one that goes on from it (continues), so the first stays as it was.
--   A message is one row under the id the phone gave it, so a message sent twice is one message.
--   Files an agent made lie in the private bucket user-documents, under the person's own folder; a turn of kind file names the path.
-- Next, on the same tables: which rows a chat made, chats that come through the connector, and the parts of a car a chat is about.
-- Contract: supabase/sql/test_agent_chats_on_cars.sql. Undo: supabase/rollbacks/20261231083000_agent_chats_on_cars_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE public.agent_runners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  agent text NOT NULL REFERENCES public.assistant_platforms(key),
  name text NOT NULL CHECK (length(name) BETWEEN 1 AND 60),
  seen_at timestamptz NOT NULL DEFAULT now(),
  plan_used numeric CHECK (plan_used >= 0),
  plan_resets_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, agent, name));

CREATE TABLE public.agent_chats (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  agent text NOT NULL REFERENCES public.assistant_platforms(key),
  door text NOT NULL CHECK (door IN ('nuke-app', 'claude-code', 'codex', 'connector')),
  external_id text NOT NULL CHECK (length(external_id) BETWEEN 1 AND 200),
  runner_id uuid REFERENCES public.agent_runners(id) ON DELETE SET NULL,
  continues uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL CHECK (continues <> id),
  title text,
  state text NOT NULL DEFAULT 'elsewhere' CHECK (state IN ('new', 'working', 'waiting', 'resting', 'elsewhere')),
  doing text,
  goes_on boolean NOT NULL DEFAULT false,
  stopped_at timestamptz,
  turns integer NOT NULL DEFAULT 0 CHECK (turns >= 0),
  said integer NOT NULL DEFAULT 0 CHECK (said >= 0),
  tokens_out bigint NOT NULL DEFAULT 0,
  text_wanted_at timestamptz,
  text_at timestamptz,
  started_at timestamptz NOT NULL,
  last_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, external_id));
CREATE INDEX agent_chats_runner_idx ON public.agent_chats (runner_id) WHERE state <> 'elsewhere';
CREATE INDEX agent_chats_no_text_idx ON public.agent_chats (user_id) WHERE text_at IS NULL AND door IN ('claude-code', 'codex');
CREATE INDEX agent_chats_continues_idx ON public.agent_chats (continues) WHERE continues IS NOT NULL;

CREATE TABLE public.agent_chat_cars (
  chat_id uuid NOT NULL REFERENCES public.agent_chats(id) ON DELETE CASCADE,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  basis text NOT NULL CHECK (basis IN ('opened', 'wrote', 'read', 'named')),
  about boolean NOT NULL DEFAULT true,
  mentions integer NOT NULL DEFAULT 1 CHECK (mentions > 0),
  first_at timestamptz NOT NULL,
  last_at timestamptz NOT NULL,
  PRIMARY KEY (chat_id, vehicle_id));
CREATE INDEX agent_chat_cars_vehicle_idx ON public.agent_chat_cars (vehicle_id, last_at DESC);

CREATE TABLE public.agent_chat_turns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL REFERENCES public.agent_chats(id) ON DELETE CASCADE,
  seq integer NOT NULL CHECK (seq > 0),
  who text NOT NULL CHECK (who IN ('person', 'agent')),
  kind text NOT NULL CHECK (kind IN ('text', 'step', 'question', 'file')),
  body text NOT NULL CHECK (length(body) BETWEEN 1 AND 40000),
  detail jsonb,
  said_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  taken_at timestamptz,
  UNIQUE (chat_id, seq),
  CHECK (who = 'agent' OR kind = 'text'));
CREATE INDEX agent_chat_turns_waiting_idx ON public.agent_chat_turns (chat_id) WHERE who = 'person' AND taken_at IS NULL;

COMMENT ON TABLE public.agent_runners IS 'One computer that runs a person''s agents for Nuke (grain: person x agent x computer). Written by agent_runner_beat, which the computer calls every few seconds; seen_at tells the app whether it answers. plan_used: share of the week''s allowance of the person''s own AI plan, as the plan reports it.';
COMMENT ON TABLE public.agent_chats IS 'One chat a person had with an agent (grain: person x the chat''s own id). A chat is a source on the cars in agent_chat_cars. Private to its person: read through vehicle_chats and chat_read. Written by chat_say (from the app), chats_land and chat_tell (from the person''s computer).';
COMMENT ON COLUMN public.agent_chats.door IS 'Where the person was talking: nuke-app (a car''s page), claude-code or codex (on a computer), connector (an assistant signed in to Nuke).';
COMMENT ON COLUMN public.agent_chats.external_id IS 'The chat''s own id behind its door. For claude-code and nuke-app it is the session id the computer resumes.';
COMMENT ON COLUMN public.agent_chats.state IS 'new: a message waits for the computer. working: the agent is on it. waiting: it asked the person something and has nothing else to do. resting: done for now. elsewhere: the chat lives behind another door and is read only here.';
COMMENT ON COLUMN public.agent_chats.goes_on IS 'The person asked it to keep working between messages. Off stops it.';
COMMENT ON COLUMN public.agent_chats.said IS 'Messages the person typed.';
COMMENT ON COLUMN public.agent_chats.continues IS 'The chat this one goes on from: the person read it in the app and answered there.';
COMMENT ON COLUMN public.agent_chats.text_wanted_at IS 'The person opened a chat whose text is still only on their computer.';
COMMENT ON TABLE public.agent_chat_cars IS 'Which cars a chat is about (grain: chat x car). basis is the strongest reason: opened on the car''s page, wrote the car''s rows, read them, or the person named the car. about: the work was on this car; false when it was a test page or one row of many. Written by chat_say and chats_land.';
COMMENT ON TABLE public.agent_chat_turns IS 'One message of a chat (grain: chat x seq). detail: choices of a question, the question an answer is for, path and type of a file. taken_at: when the agent got a person''s message. Written by chat_say and chat_tell.';
COMMENT ON TABLE public.session_topic IS 'Superseded 2026-12-31 by agent_chats and agent_chat_cars, which key a chat to its cars. 461 Claude Code chats by topic, filled once on 2026-05-24; read by nothing.';

ALTER TABLE public.agent_runners ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_chat_cars ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_chat_turns ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_runners, public.agent_chats, public.agent_chat_cars, public.agent_chat_turns FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.agent_runners, public.agent_chats, public.agent_chat_cars, public.agent_chat_turns TO service_role;

-- The computer that answers for a person, as the app shows it. Null: none has ever asked for work.
CREATE FUNCTION public.agent_runner_of(p_user uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_build_object('name', r.name, 'agent', r.agent, 'seen_at', r.seen_at, 'answers', r.seen_at > now() - interval '2 minutes',
                            'plan_used', r.plan_used, 'plan_resets_at', r.plan_resets_at)
  FROM agent_runners r WHERE r.user_id = p_user ORDER BY r.seen_at DESC LIMIT 1
$$;

CREATE FUNCTION public.vehicle_chats(p_vehicle_id uuid, p_all boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE me uuid := auth.uid();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in to see your chats' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object(
    'computer', agent_runner_of(me),
    'touched', (SELECT count(DISTINCT x.chat_id) FROM agent_chat_cars x JOIN agent_chats k ON k.id = x.chat_id
                WHERE k.user_id = me AND x.vehicle_id = p_vehicle_id AND NOT x.about),
    'chats', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', c.id, 'agent', c.agent, 'agent_name', p.name, 'door', c.door, 'title', c.title, 'state', c.state,
                         'doing', c.doing, 'goes_on', c.goes_on, 'said', c.said, 'turns', c.turns, 'basis', c.basis, 'other_cars', c.others,
                         'started_at', c.started_at, 'last_at', c.last_at) ORDER BY c.state = 'elsewhere', c.last_at DESC, c.id)
      FROM (SELECT k.*, (ARRAY['opened', 'wrote', 'read', 'named'])[e.b] AS basis,
                   (SELECT count(*) FROM agent_chat_cars o WHERE o.chat_id = k.id) - e.here AS others
            FROM (SELECT x.chat_id, min(array_position(ARRAY['opened', 'wrote', 'read', 'named'], x.basis)) AS b, bool_or(x.about) AS about, count(*) AS here
                  FROM agent_chat_cars x
                  -- a car that was merged into this one brings its chats
                  WHERE x.vehicle_id IN (SELECT p_vehicle_id UNION ALL SELECT v.id FROM vehicles v WHERE v.merged_into_vehicle_id = p_vehicle_id)
                  GROUP BY x.chat_id) e
            JOIN agent_chats k ON k.id = e.chat_id
            WHERE k.user_id = me AND (e.about OR p_all)
            ORDER BY k.state = 'elsewhere', k.last_at DESC, k.id LIMIT 300) c
      JOIN assistant_platforms p ON p.key = c.agent), '[]'::jsonb));
END $$;
COMMENT ON FUNCTION public.vehicle_chats(uuid, boolean) IS 'The signed-in person''s own chats about a car, the running ones first, and the computer that answers for them. touched: how many more only touched the car; p_all lists those too.';

-- The newest messages, those before one, or those after one. Opening a chat that is still only on the person's computer asks for its text.
CREATE FUNCTION public.chat_read(p_chat uuid, p_after integer DEFAULT NULL, p_before integer DEFAULT NULL, p_limit integer DEFAULT 200) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE me uuid := auth.uid(); c agent_chats%ROWTYPE; n integer := least(greatest(coalesce(p_limit, 200), 1), 500); held jsonb;
BEGIN
  SELECT k.* INTO c FROM agent_chats k WHERE k.id = p_chat AND k.user_id = me;
  IF NOT FOUND THEN RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501'; END IF;
  IF c.state = 'elsewhere' AND c.text_at IS NULL AND (c.text_wanted_at IS NULL OR c.text_wanted_at < now() - interval '1 minute') THEN
    UPDATE agent_chats SET text_wanted_at = now() WHERE id = c.id;
  END IF;
  SELECT jsonb_agg(jsonb_build_object('id', t.id, 'seq', t.seq, 'who', t.who, 'kind', t.kind, 'body', t.body, 'detail', t.detail,
                                      'said_at', t.said_at, 'taken', t.taken_at IS NOT NULL) ORDER BY t.seq) INTO held
  FROM (SELECT x.* FROM agent_chat_turns x
        WHERE x.chat_id = c.id AND (p_after IS NULL OR x.seq > p_after) AND (p_before IS NULL OR x.seq < p_before)
        ORDER BY CASE WHEN p_after IS NULL THEN -x.seq ELSE x.seq END LIMIT n) t;
  RETURN jsonb_build_object('id', c.id, 'title', c.title, 'agent', c.agent, 'door', c.door, 'state', c.state, 'doing', c.doing, 'goes_on', c.goes_on,
    'turns', c.turns, 'last_at', c.last_at, 'tokens_out', c.tokens_out, 'text_here', c.state <> 'elsewhere' OR c.text_at IS NOT NULL,
    'continues', (SELECT jsonb_build_object('id', b.id, 'title', b.title, 'door', b.door) FROM agent_chats b WHERE b.id = c.continues),
    'computer', agent_runner_of(me), 'messages', coalesce(held, '[]'::jsonb));
END $$;
COMMENT ON FUNCTION public.chat_read(uuid, integer, integer, integer) IS 'Messages of one of the signed-in person''s chats: the newest, those before a seq, or those after one. text_here false: the text is on the person''s computer and has now been asked for.';

CREATE FUNCTION public.chat_say(p_vehicle_id uuid, p_chat uuid, p_turn uuid, p_words text, p_answers uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE me uuid := auth.uid(); c agent_chats%ROWTYPE; r agent_runners%ROWTYPE; words text := btrim(coalesce(p_words, ''));
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in to talk to an agent' USING ERRCODE = '42501'; END IF;
  IF p_turn IS NULL OR words = '' OR length(words) > 20000 THEN
    RAISE EXCEPTION 'A message is 1 to 20000 characters' USING ERRCODE = '23514';
  END IF;
  SELECT k.* INTO c FROM agent_chat_turns t JOIN agent_chats k ON k.id = t.chat_id WHERE t.id = p_turn;
  IF FOUND THEN
    IF c.user_id <> me THEN RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501'; END IF;
    RETURN jsonb_build_object('chat', c.id, 'again', true);
  END IF;
  IF p_chat IS NOT NULL THEN
    SELECT k.* INTO c FROM agent_chats k WHERE k.id = p_chat AND k.user_id = me FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501'; END IF;
  END IF;
  -- no chat yet, or one that lives elsewhere: a new one opens here, on the person's computer
  IF p_chat IS NULL OR c.state = 'elsewhere' THEN
    SELECT x.* INTO r FROM agent_runners x WHERE x.user_id = me ORDER BY x.seen_at DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'No computer of yours runs an agent for Nuke yet' USING ERRCODE = 'P0002'; END IF;
    IF NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                     AND (v.is_public IS TRUE OR vehicle_user_has_access(v.id, me))) THEN
      RAISE EXCEPTION 'This car is not open to you' USING ERRCODE = '42501';
    END IF;
    INSERT INTO agent_chats (user_id, agent, door, external_id, runner_id, continues, title, state, started_at, last_at)
    VALUES (me, r.agent, 'nuke-app', gen_random_uuid()::text, r.id, p_chat, left(words, 160), 'new', now(), now()) RETURNING * INTO c;
    INSERT INTO agent_chat_cars (chat_id, vehicle_id, basis, first_at, last_at) VALUES (c.id, p_vehicle_id, 'opened', now(), now());
  END IF;
  INSERT INTO agent_chat_turns (id, chat_id, seq, who, kind, body, detail)
  VALUES (p_turn, c.id, c.turns + 1, 'person', 'text', words, CASE WHEN p_answers IS NOT NULL THEN jsonb_build_object('answers', p_answers) END);
  UPDATE agent_chats k SET turns = k.turns + 1, said = k.said + 1, last_at = clock_timestamp(),
                           state = CASE WHEN k.state = 'working' THEN k.state ELSE 'new' END WHERE k.id = c.id;
  RETURN jsonb_build_object('chat', c.id, 'again', false);
END $$;
COMMENT ON FUNCTION public.chat_say(uuid, uuid, uuid, text, uuid) IS 'The signed-in person says something to an agent about a car. Without a chat it opens one on their computer''s agent; in a chat from another door it opens one that goes on from it. p_turn is the phone''s own id for the message: sent twice, it is stored once. p_answers: the question it answers.';

CREATE FUNCTION public.chat_keep_working(p_chat uuid, p_on boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE c agent_chats%ROWTYPE;
BEGIN
  UPDATE agent_chats k SET goes_on = p_on, stopped_at = CASE WHEN p_on THEN NULL ELSE clock_timestamp() END
  WHERE k.id = p_chat AND k.user_id = auth.uid() AND k.state <> 'elsewhere' AND p_on IS NOT NULL RETURNING k.* INTO c;
  IF NOT FOUND THEN RAISE EXCEPTION 'This chat is not running for you' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('chat', c.id, 'goes_on', c.goes_on, 'state', c.state);
END $$;
COMMENT ON FUNCTION public.chat_keep_working(uuid, boolean) IS 'The person lets a chat keep working between messages, or stops it. Stopping also ends what it is doing now.';

-- The computer's side. It says it is there, and gets what waits for it: messages not yet taken, chats that may go on, texts asked for.
CREATE FUNCTION public.agent_runner_beat(p_user uuid, p_agent text, p_name text, p_plan_used numeric DEFAULT NULL, p_plan_resets_at timestamptz DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE r agent_runners%ROWTYPE;
BEGIN
  SELECT x.* INTO r FROM agent_runners x WHERE x.user_id = p_user AND x.agent = p_agent AND x.name = p_name;
  -- asked every few seconds; the row is written twice a minute, or when the plan's use moved
  IF NOT FOUND OR r.seen_at < now() - interval '30 seconds' OR coalesce(p_plan_used, r.plan_used) IS DISTINCT FROM r.plan_used THEN
    INSERT INTO agent_runners AS x (user_id, agent, name, plan_used, plan_resets_at) VALUES (p_user, p_agent, p_name, p_plan_used, p_plan_resets_at)
    ON CONFLICT (user_id, agent, name) DO UPDATE SET seen_at = now(), plan_used = coalesce(excluded.plan_used, x.plan_used),
      plan_resets_at = coalesce(excluded.plan_resets_at, x.plan_resets_at) RETURNING x.* INTO r;
  END IF;
  RETURN jsonb_build_object('runner', r.id,
    'chats', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'external_id', c.external_id, 'title', c.title, 'state', c.state, 'goes_on', c.goes_on,
        'stopped_at', c.stopped_at, 'turns', c.turns, 'tokens_out', c.tokens_out,
        'continues', (SELECT jsonb_build_object('door', b.door, 'external_id', b.external_id, 'title', b.title) FROM agent_chats b WHERE b.id = c.continues),
        'cars', (SELECT jsonb_agg(e.vehicle_id ORDER BY e.first_at, e.vehicle_id) FROM agent_chat_cars e WHERE e.chat_id = c.id),
        'waiting', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'seq', t.seq, 'body', t.body, 'detail', t.detail, 'said_at', t.said_at) ORDER BY t.seq)
                             FROM agent_chat_turns t WHERE t.chat_id = c.id AND t.who = 'person' AND t.taken_at IS NULL), '[]'::jsonb)) ORDER BY c.last_at)
      FROM agent_chats c WHERE c.runner_id = r.id AND (c.state IN ('new', 'working') OR (c.goes_on AND c.state = 'resting')
        OR EXISTS (SELECT 1 FROM agent_chat_turns w WHERE w.chat_id = c.id AND w.who = 'person' AND w.taken_at IS NULL))), '[]'::jsonb),
    'texts', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'door', x.door, 'external_id', x.external_id) ORDER BY x.text_wanted_at DESC NULLS LAST, x.last_at DESC)
      FROM (SELECT c.* FROM agent_chats c WHERE c.user_id = p_user AND c.door IN ('claude-code', 'codex') AND c.text_at IS NULL
              AND (c.text_wanted_at IS NOT NULL OR EXISTS (SELECT 1 FROM agent_chat_cars e WHERE e.chat_id = c.id AND e.about))
            ORDER BY c.text_wanted_at DESC NULLS LAST, c.last_at DESC LIMIT 5) x), '[]'::jsonb));
END $$;
COMMENT ON FUNCTION public.agent_runner_beat(uuid, text, text, numeric, timestamptz) IS 'Called every few seconds by a person''s computer. Records that it is there and returns the chats it has to act on, with the messages not yet taken, and up to five chats whose text is still missing here.';

-- What the agent said and did, in order, and where it stands. A turn already stored is skipped, so a report sent twice lands once.
-- p_whole_text: these are all messages of a chat held on the computer, with their own times; the list's counts and times stay as they are.
CREATE FUNCTION public.chat_tell(p_chat uuid, p_turns jsonb DEFAULT '[]'::jsonb, p_state text DEFAULT NULL, p_doing text DEFAULT NULL, p_title text DEFAULT NULL,
                                 p_taken uuid[] DEFAULT NULL, p_tokens bigint DEFAULT 0, p_whole_text boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE c agent_chats%ROWTYPE; t jsonb; n integer; added integer := 0;
BEGIN
  SELECT k.* INTO c FROM agent_chats k WHERE k.id = p_chat FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no such chat' USING ERRCODE = 'P0002'; END IF;
  IF p_state NOT IN ('working', 'waiting', 'resting') THEN RAISE EXCEPTION 'a computer does not set the state %', p_state USING ERRCODE = '23514'; END IF;
  n := (SELECT coalesce(max(x.seq), 0) FROM agent_chat_turns x WHERE x.chat_id = c.id);
  FOR t IN SELECT e.value FROM jsonb_array_elements(coalesce(p_turns, '[]'::jsonb)) WITH ORDINALITY AS e(value, i) ORDER BY e.i LOOP
    INSERT INTO agent_chat_turns (id, chat_id, seq, who, kind, body, detail, said_at, taken_at)
    VALUES ((t ->> 'id')::uuid, c.id, n + 1, CASE WHEN p_whole_text THEN coalesce(t ->> 'who', 'agent') ELSE 'agent' END, coalesce(t ->> 'kind', 'text'),
            left(t ->> 'body', 40000), t -> 'detail', coalesce((t ->> 'said_at')::timestamptz, clock_timestamp()), CASE WHEN p_whole_text THEN now() END)
    ON CONFLICT (id) DO NOTHING;
    IF FOUND THEN n := n + 1; added := added + 1; END IF;
  END LOOP;
  IF p_taken IS NOT NULL THEN
    UPDATE agent_chat_turns x SET taken_at = clock_timestamp() WHERE x.chat_id = c.id AND x.id = ANY (p_taken) AND x.taken_at IS NULL;
  END IF;
  UPDATE agent_chats k SET turns = CASE WHEN p_whole_text THEN greatest(k.turns, n) ELSE n END,
    -- the person spoke while the agent was finishing: that message still waits
    state = CASE WHEN p_whole_text OR p_state IS NULL THEN k.state
                 WHEN p_state <> 'working' AND EXISTS (SELECT 1 FROM agent_chat_turns w WHERE w.chat_id = k.id AND w.who = 'person' AND w.taken_at IS NULL) THEN 'new'
                 ELSE p_state END,
    doing = CASE WHEN p_whole_text OR p_state IS NULL THEN coalesce(p_doing, k.doing) ELSE p_doing END,
    title = coalesce(nullif(btrim(p_title), ''), k.title),
    tokens_out = k.tokens_out + greatest(coalesce(p_tokens, 0), 0),
    text_at = CASE WHEN p_whole_text THEN now() ELSE k.text_at END,
    last_at = CASE WHEN p_whole_text OR added = 0 THEN k.last_at ELSE clock_timestamp() END
  WHERE k.id = c.id RETURNING k.* INTO c;
  RETURN jsonb_build_object('chat', c.id, 'added', added, 'turns', c.turns, 'state', c.state, 'goes_on', c.goes_on, 'stopped_at', c.stopped_at);
END $$;
COMMENT ON FUNCTION public.chat_tell(uuid, jsonb, text, text, text, uuid[], bigint, boolean) IS 'The computer reports what the agent said, did, asked or made in a chat, and where it stands. With p_whole_text it loads the text of a chat the person opened.';

-- The chats on a person's computer that are about a car, as its index finds them. Everything but the reason 'opened' is derived, so a chat that
-- no longer counts as about a car loses that car. A car that was merged away is followed to the one that stands.
CREATE FUNCTION public.chats_land(p_user uuid, p_agent text, p_door text, p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE r jsonb; v_chat uuid; landed integer := 0; links integer := 0; k integer;
BEGIN
  IF p_door NOT IN ('claude-code', 'codex') THEN RAISE EXCEPTION 'this door is not read from a computer' USING ERRCODE = '23514'; END IF;
  FOR r IN SELECT e.value FROM jsonb_array_elements(p_rows) e(value) LOOP
    INSERT INTO agent_chats AS c (user_id, agent, door, external_id, title, turns, said, started_at, last_at)
    VALUES (p_user, p_agent, p_door, r ->> 'external_id', left(r ->> 'title', 160), coalesce((r ->> 'turns')::integer, 0), coalesce((r ->> 'said')::integer, 0),
            (r ->> 'started_at')::timestamptz, (r ->> 'last_at')::timestamptz)
    ON CONFLICT (user_id, external_id) DO UPDATE SET title = excluded.title, turns = excluded.turns, said = excluded.said, started_at = excluded.started_at,
      last_at = excluded.last_at, text_at = CASE WHEN excluded.last_at > c.last_at THEN NULL ELSE c.text_at END
    WHERE c.door = excluded.door
    RETURNING c.id INTO v_chat;
    CONTINUE WHEN v_chat IS NULL;  -- a chat the app opened: its rows are its own
    landed := landed + 1;
    WITH said AS (
      SELECT vehicle_merge_terminal((e.value ->> 'id')::uuid) AS vehicle_id, min(array_position(ARRAY['wrote', 'read', 'named'], e.value ->> 'basis')) AS b,
             bool_or(coalesce((e.value ->> 'about')::boolean, true)) AS about, sum(greatest(coalesce((e.value ->> 'mentions')::integer, 1), 1))::integer AS mentions,
             min((e.value ->> 'first_at')::timestamptz) AS first_at, max((e.value ->> 'last_at')::timestamptz) AS last_at
      FROM jsonb_array_elements(coalesce(r -> 'cars', '[]'::jsonb)) e(value) GROUP BY 1
    ), gone AS (
      DELETE FROM agent_chat_cars d WHERE d.chat_id = v_chat AND d.basis <> 'opened' AND NOT EXISTS (SELECT 1 FROM said s WHERE s.vehicle_id = d.vehicle_id)
    )
    INSERT INTO agent_chat_cars AS d (chat_id, vehicle_id, basis, about, mentions, first_at, last_at)
    SELECT v_chat, s.vehicle_id, (ARRAY['wrote', 'read', 'named'])[s.b], s.about, s.mentions, s.first_at, s.last_at FROM said s
    WHERE s.b IS NOT NULL AND EXISTS (SELECT 1 FROM vehicles v WHERE v.id = s.vehicle_id AND v.deleted_at IS NULL)
    ON CONFLICT (chat_id, vehicle_id) DO UPDATE SET basis = CASE WHEN d.basis = 'opened' THEN d.basis ELSE excluded.basis END, about = excluded.about,
      mentions = excluded.mentions, first_at = excluded.first_at, last_at = excluded.last_at;
    GET DIAGNOSTICS k = ROW_COUNT;
    links := links + k;
  END LOOP;
  RETURN jsonb_build_object('chats', landed, 'cars', links);
END $$;
COMMENT ON FUNCTION public.chats_land(uuid, text, text, jsonb) IS 'The chats on a person''s computer that are about a car: one row per chat with its first words, times and counts, and the cars with the reason. Run again it replaces what it derived.';

REVOKE ALL ON FUNCTION public.agent_runner_of(uuid), public.vehicle_chats(uuid, boolean), public.chat_read(uuid, integer, integer, integer),
  public.chat_say(uuid, uuid, uuid, text, uuid), public.chat_keep_working(uuid, boolean), public.agent_runner_beat(uuid, text, text, numeric, timestamptz),
  public.chat_tell(uuid, jsonb, text, text, text, uuid[], bigint, boolean), public.chats_land(uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_chats(uuid, boolean), public.chat_read(uuid, integer, integer, integer),
  public.chat_say(uuid, uuid, uuid, text, uuid), public.chat_keep_working(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.agent_runner_beat(uuid, text, text, numeric, timestamptz),
  public.chat_tell(uuid, jsonb, text, text, text, uuid[], bigint, boolean), public.chats_land(uuid, text, text, jsonb) TO service_role;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES (
  'chat-messages-reach-the-agent',
  'A message a person writes to an agent on a car''s page is picked up by their computer within the hour',
  $sql$SELECT count(*) FILTER (WHERE t.taken_at IS NULL AND t.said_at < now() - interval '1 hour') AS left_n, count(*) AS of_n
        FROM public.agent_chat_turns t WHERE t.who = 'person'$sql$,
  'supabase/migrations/20261231083000_agent_chats_on_cars.sql')
ON CONFLICT (key) DO NOTHING;
COMMIT;
