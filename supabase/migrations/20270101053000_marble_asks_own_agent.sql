-- The marble asks the person's own agent. A question typed to it becomes a turn of a chat that hangs on no car (agent_chats, door 'marble');
-- the computer that already answers their cars' chats (agent_runners, scripts/agent-chats) answers it on their own Claude login.
--
-- New: marble_agent() says which computer answers; marble_say() lands a question with what was on the screen; marble_query_for() runs the
-- session's select as that person. Changed: agent_chats takes the door 'marble', agent_runner_beat also hands out a chat's door.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.agent_chats DROP CONSTRAINT IF EXISTS agent_chats_door_check;
ALTER TABLE public.agent_chats ADD CONSTRAINT agent_chats_door_check CHECK (door = ANY (ARRAY['nuke-app', 'claude-code', 'codex', 'connector', 'marble']));

CREATE OR REPLACE FUNCTION public.marble_agent() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$ SELECT CASE WHEN auth.uid() IS NOT NULL THEN agent_runner_of(auth.uid()) END $$;
COMMENT ON FUNCTION public.marble_agent() IS 'The caller''s own computer that answers for their agent: name, when it was last there, whether it answers now. Null when they have none.';
REVOKE ALL ON FUNCTION public.marble_agent() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marble_agent() TO authenticated;

CREATE OR REPLACE FUNCTION public.marble_say(p_chat uuid, p_turn uuid, p_words text, p_screen jsonb DEFAULT NULL::jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s'
AS $$
DECLARE me uuid := auth.uid(); c agent_chats%ROWTYPE; r agent_runners%ROWTYPE; words text := btrim(coalesce(p_words, ''));
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in to talk to an agent' USING ERRCODE = '42501'; END IF;
  IF p_turn IS NULL OR words = '' OR length(words) > 4000 OR length(p_screen::text) > 4000 THEN
    RAISE EXCEPTION 'A message is 1 to 4000 characters' USING ERRCODE = '23514';
  END IF;
  SELECT k.* INTO c FROM agent_chat_turns t JOIN agent_chats k ON k.id = t.chat_id WHERE t.id = p_turn;
  IF FOUND THEN
    IF c.user_id <> me THEN RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501'; END IF;
    RETURN jsonb_build_object('chat', c.id, 'again', true);
  END IF;
  IF p_chat IS NOT NULL THEN
    SELECT k.* INTO c FROM agent_chats k WHERE k.id = p_chat AND k.user_id = me AND k.door = 'marble' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501'; END IF;
  ELSE
    SELECT x.* INTO r FROM agent_runners x WHERE x.user_id = me ORDER BY x.seen_at DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'No computer of yours runs an agent for Nuke yet' USING ERRCODE = 'P0002'; END IF;
    INSERT INTO agent_chats (user_id, agent, door, external_id, runner_id, title, state, started_at, last_at)
    VALUES (me, r.agent, 'marble', gen_random_uuid()::text, r.id, left(words, 160), 'new', now(), now()) RETURNING * INTO c;
  END IF;
  INSERT INTO agent_chat_turns (id, chat_id, seq, who, kind, body, detail)
  VALUES (p_turn, c.id, c.turns + 1, 'person', 'text', words, CASE WHEN p_screen IS NOT NULL THEN jsonb_build_object('screen', p_screen) END);
  UPDATE agent_chats k SET turns = k.turns + 1, said = k.said + 1, last_at = clock_timestamp(),
                           state = CASE WHEN k.state = 'working' THEN k.state ELSE 'new' END WHERE k.id = c.id;
  RETURN jsonb_build_object('chat', c.id, 'again', false);
END $$;
COMMENT ON FUNCTION public.marble_say(uuid, uuid, text, jsonb) IS 'A question typed to the marble, for the person''s own agent. Opens a chat without a car (door marble) or goes on in one. The turn''s id comes from the page, so sending again says it once.';
REVOKE ALL ON FUNCTION public.marble_say(uuid, uuid, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marble_say(uuid, uuid, text, jsonb) TO authenticated;

-- Runs as the role authenticated with the person's id, so row security answers as it would answer them. Only the service key may call it: the
-- person's computer, for the person it runs for. The body checks the caller as well as the grant.
CREATE OR REPLACE FUNCTION public.marble_query_for(p_user uuid, p_sql text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' OR p_user IS NULL THEN RAISE EXCEPTION 'only for the person''s own computer' USING ERRCODE = '42501'; END IF;
  PERFORM set_config('request.jwt.claim.sub', p_user::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  RETURN marble_query(p_sql);
END $$;
COMMENT ON FUNCTION public.marble_query_for(uuid, text) IS 'marble_query for the program on a person''s own computer: one read-only select under that person''s row security. Service key only; owned by authenticated so that row security holds.';
GRANT CREATE ON SCHEMA public TO authenticated;
ALTER FUNCTION public.marble_query_for(uuid, text) OWNER TO authenticated;
REVOKE CREATE ON SCHEMA public FROM authenticated;
-- after the owner changed: a new owner starts with the right to call it
REVOKE ALL ON FUNCTION public.marble_query_for(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marble_query_for(uuid, text) TO service_role;

CREATE OR REPLACE FUNCTION public.agent_runner_beat(p_user uuid, p_agent text, p_name text, p_plan_used numeric DEFAULT NULL::numeric, p_plan_resets_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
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
    'chats', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'door', c.door, 'external_id', c.external_id, 'title', c.title, 'state', c.state, 'goes_on', c.goes_on,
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
END $function$;
COMMIT;
