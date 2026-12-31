-- Undo of 20261231101700_vehicle_chats_last_words: the list of a car's chats without the newest words, as in 20261231083000.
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

COMMIT;
