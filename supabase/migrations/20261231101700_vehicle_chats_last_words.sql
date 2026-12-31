-- What the agent said last, on the car's page. A chat that goes on by itself ends its work while nobody is looking, so the list of a car's chats
-- carries the result: the question the chat waits on, else the newest words of its agent.
-- Reads agent_chat_turns through its key (chat_id, seq); writes nothing. Same signature, so the grants of 20261231083000 stay: signed-in people only.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vehicle_chats(p_vehicle_id uuid, p_all boolean DEFAULT false) RETURNS jsonb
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
                         'started_at', c.started_at, 'last_at', c.last_at,
                         -- the question it waits on, else what it said last; a chat held elsewhere is named by its first words
                         'last', CASE WHEN c.state <> 'elsewhere' THEN (
                           SELECT jsonb_build_object('kind', t.kind, 'body', left(t.body, 280), 'said_at', t.said_at) FROM agent_chat_turns t
                           WHERE t.chat_id = c.id AND t.who = 'agent' AND t.kind = CASE WHEN c.state = 'waiting' THEN 'question' ELSE 'text' END
                             AND (t.kind = 'text' OR NOT EXISTS (SELECT 1 FROM agent_chat_turns a WHERE a.chat_id = t.chat_id AND a.detail ->> 'answers' = t.id::text))
                           ORDER BY t.seq DESC LIMIT 1) END) ORDER BY c.state = 'elsewhere', c.last_at DESC, c.id)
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
COMMENT ON FUNCTION public.vehicle_chats(uuid, boolean) IS 'The signed-in person''s own chats about a car, the running ones first, and the computer that answers for them. touched: how many more only touched the car; p_all lists those too. last: the question a chat waits on, else the newest words of its agent, cut at 280 characters.';

COMMIT;
