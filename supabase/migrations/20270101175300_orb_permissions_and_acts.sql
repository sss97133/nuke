-- The orb holds what it may do and keeps what was done. (Skylar, 2027-01-01: "ultimately the orb is the permissions orb and the recording to
-- for a users actions in the database. the screen is the visualiser".) Before this, the agent behind the orb could read and answer, and nothing else.
--
-- orb_abilities    what an orb can do at all, one rule row each. kind says how far it reaches: show (moves the screen), change (the person's own rows),
--                  outward (reaches another person).
-- orb_permissions  what one person lets it do: do, ask or never. No row means the ability's own rule.
-- orb_acts         everything done or asked through an orb, by the person's hand or by their agent, one row each.
--
-- An agent asks through orb_agent_act: 'do' runs it, 'ask' lands it as a question on the orb, 'never' refuses it. The person is read from the chat
-- and is no argument. Reaching another person can never be set to 'do': the constraint stands on the rows, not in a prompt.
-- Touches: three new tables; user_vehicle_preferences (is_favorite of the person's own row) when a car is saved.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.orb_abilities (
  key text PRIMARY KEY CHECK (key ~ '^[a-z_]{2,40}$'),
  kind text NOT NULL CHECK (kind IN ('show', 'change', 'outward')),
  label text NOT NULL, symbol text NOT NULL, tells_agent text NOT NULL,
  rule text NOT NULL CHECK (rule IN ('do', 'ask', 'never')),
  place smallint NOT NULL,
  UNIQUE (key, kind),
  CONSTRAINT outward_is_asked CHECK (kind <> 'outward' OR rule <> 'do')
);
COMMENT ON TABLE public.orb_abilities IS 'What an orb can do (grain: one ability). kind: show moves the screen, change writes the person''s own rows, outward reaches another person. rule: what holds until the person says otherwise. Written by migrations; each key has its branch in orb_run.';

CREATE TABLE IF NOT EXISTS public.orb_permissions (
  user_id uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  ability text NOT NULL, kind text NOT NULL,
  rule text NOT NULL CHECK (rule IN ('do', 'ask', 'never')),
  set_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, ability),
  FOREIGN KEY (ability, kind) REFERENCES public.orb_abilities (key, kind),
  CONSTRAINT outward_is_asked CHECK (kind <> 'outward' OR rule <> 'do')
);
COMMENT ON TABLE public.orb_permissions IS 'What one person lets their orb''s agent do (grain: person x ability): do it, ask first, or never. Written by orb_allow and orb_settle, by the person only. What they do with their own hand needs no permission.';

CREATE TABLE IF NOT EXISTS public.orb_acts (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  ability text NOT NULL REFERENCES public.orb_abilities (key),
  done_by text NOT NULL CHECK (done_by IN ('hand', 'agent')),
  chat_id uuid REFERENCES public.agent_chats (id) ON DELETE SET NULL,
  vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE SET NULL,
  args jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(args) = 'object' AND length(args::text) <= 12000),
  state text NOT NULL CHECK (state IN ('asked', 'done', 'refused', 'undone')),
  result jsonb,
  asked_at timestamptz NOT NULL DEFAULT clock_timestamp(), settled_at timestamptz,
  CONSTRAINT settled_has_a_time CHECK ((state = 'asked') = (settled_at IS NULL))
);
CREATE INDEX IF NOT EXISTS orb_acts_person ON public.orb_acts (user_id, asked_at DESC);
CREATE INDEX IF NOT EXISTS orb_acts_chat ON public.orb_acts (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS orb_acts_vehicle ON public.orb_acts (vehicle_id) WHERE vehicle_id IS NOT NULL;
COMMENT ON TABLE public.orb_acts IS 'What was done or asked through a person''s orb (grain: one act; the id is made by the phone or the computer, so sending again lands it once). done_by: the person''s hand or their agent, whose chat is chat_id. asked waits for the person. result keeps what an undo needs. Private to its person. Written by orb_did, orb_agent_act, orb_settle and orb_undo.';

COMMENT ON COLUMN public.orb_abilities.key IS 'The ability''s name, also its branch in orb_run and orb_check.';
COMMENT ON COLUMN public.orb_abilities.kind IS 'How far it reaches: show moves the screen, change writes the person''s own rows, outward reaches another person.';
COMMENT ON COLUMN public.orb_abilities.label IS 'What the person reads for it in their orb.';
COMMENT ON COLUMN public.orb_abilities.symbol IS 'The SF Symbol drawn beside the label.';
COMMENT ON COLUMN public.orb_abilities.tells_agent IS 'What the agent is told it does and which arguments it takes.';
COMMENT ON COLUMN public.orb_abilities.rule IS 'What holds for a person who set nothing: do, ask or never. Never do for outward.';
COMMENT ON COLUMN public.orb_abilities.place IS 'Order in the list, lowest first.';
COMMENT ON COLUMN public.orb_permissions.user_id IS 'The person whose orb it is.';
COMMENT ON COLUMN public.orb_permissions.ability IS 'The ability the rule is for.';
COMMENT ON COLUMN public.orb_permissions.kind IS 'The ability''s kind, held equal to it by the foreign key so that the constraint on outward can stand on this row.';
COMMENT ON COLUMN public.orb_permissions.rule IS 'do: done at once. ask: waits for the person. never: refused.';
COMMENT ON COLUMN public.orb_permissions.set_at IS 'When the person last set it.';
COMMENT ON COLUMN public.orb_acts.id IS 'Made by the phone or the computer that sent it; the same id lands once. An agent''s act has the id of its chat turn.';
COMMENT ON COLUMN public.orb_acts.user_id IS 'The person it was done for.';
COMMENT ON COLUMN public.orb_acts.ability IS 'What was done or asked.';
COMMENT ON COLUMN public.orb_acts.done_by IS 'hand: the person themselves. agent: their agent, in chat_id.';
COMMENT ON COLUMN public.orb_acts.chat_id IS 'The chat the agent asked from. Null for a hand, or once the chat is gone.';
COMMENT ON COLUMN public.orb_acts.vehicle_id IS 'The car it is about, when it is about one.';
COMMENT ON COLUMN public.orb_acts.args IS 'What the ability takes: words, place, on, to, subject, body. An email''s text is here, so the row is its person''s only.';
COMMENT ON COLUMN public.orb_acts.state IS 'asked waits for the person; done, refused and undone are settled.';
COMMENT ON COLUMN public.orb_acts.result IS 'What came of it: for a saved car was and now, which an undo reads; for a refusal why.';
COMMENT ON COLUMN public.orb_acts.asked_at IS 'When it was done or asked.';
COMMENT ON COLUMN public.orb_acts.settled_at IS 'When it was done, refused or taken back. Null while it waits.';

ALTER TABLE public.orb_abilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orb_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orb_acts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.orb_abilities, public.orb_permissions, public.orb_acts FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.orb_abilities TO anon, authenticated;
GRANT SELECT ON public.orb_permissions, public.orb_acts TO authenticated;
GRANT SELECT ON public.orb_abilities, public.orb_permissions, public.orb_acts TO service_role;
DROP POLICY IF EXISTS anyone_reads ON public.orb_abilities;
CREATE POLICY anyone_reads ON public.orb_abilities FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS own ON public.orb_permissions;
CREATE POLICY own ON public.orb_permissions FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
DROP POLICY IF EXISTS own ON public.orb_acts;
CREATE POLICY own ON public.orb_acts FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));

INSERT INTO public.orb_abilities (key, kind, label, symbol, tells_agent, rule, place) VALUES
  ('show_cars', 'show', 'Show cars', 'car.2', 'Puts the cars they mean on their screen. args: words, as they would type them into a search, such as 1970s ford bronco.', 'do', 1),
  ('open_car', 'show', 'Open a car', 'arrow.up.forward', 'Opens one car''s page on their screen. Needs car.', 'do', 2),
  ('go', 'show', 'Move around the app', 'square.grid.2x2', 'Goes to a part of the app. args: place, one of market, cars, garage, photos, inbox, profile.', 'do', 3),
  ('save_car', 'change', 'Save a car', 'bookmark', 'Saves a car for them, or takes it off. Needs car. args: on, true or false.', 'do', 4),
  ('email', 'outward', 'Send an email', 'envelope', 'Writes an email from them. args: to (an address they gave or a row holds, or empty), subject, body. They read it, and it goes out only when they press Send.', 'ask', 5)
ON CONFLICT (key) DO UPDATE SET label = excluded.label, symbol = excluded.symbol, tells_agent = excluded.tells_agent, place = excluded.place;

-- Checks what an act carries. Refuses in words an agent can act on.
CREATE OR REPLACE FUNCTION public.orb_check(p_user uuid, p_ability text, p_vehicle uuid, p_args jsonb) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  -- a car they may not see is answered like one that does not exist
  IF (p_vehicle IS NOT NULL OR p_ability IN ('open_car', 'save_car'))
     AND NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle AND (v.is_public OR vehicle_user_has_access(v.id, p_user))) THEN
    RAISE EXCEPTION 'that needs a car that is in Nuke' USING ERRCODE = '22023';
  ELSIF p_ability = 'save_car' AND coalesce(jsonb_typeof(p_args -> 'on'), 'boolean') <> 'boolean' THEN
    RAISE EXCEPTION 'on is true or false' USING ERRCODE = '22023';
  ELSIF p_ability = 'show_cars' AND (coalesce(btrim(p_args ->> 'words'), '') = '' OR length(p_args ->> 'words') > 120) THEN
    RAISE EXCEPTION 'show_cars needs words, at most 120 characters' USING ERRCODE = '22023';
  ELSIF p_ability = 'go' AND coalesce(p_args ->> 'place', '') NOT IN ('market', 'cars', 'garage', 'photos', 'inbox', 'profile') THEN
    RAISE EXCEPTION 'place is market, cars, garage, photos, inbox or profile' USING ERRCODE = '22023';
  ELSIF p_ability = 'email' AND (coalesce(btrim(p_args ->> 'body'), '') = '' OR coalesce(btrim(p_args ->> 'subject'), '') = '' OR length(p_args ->> 'subject') > 200
      OR length(p_args ->> 'body') > 8000 OR (coalesce(p_args ->> 'to', '') <> '' AND p_args ->> 'to' !~ '^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+$')) THEN
    RAISE EXCEPTION 'an email has a subject, a body, and one address or none' USING ERRCODE = '22023';
  END IF;
END $$;

-- Does what one act says, for its person. What only the phone can do (show, email) is done there; here it counts as done once the phone may go ahead.
CREATE OR REPLACE FUNCTION public.orb_run(p_user uuid, p_ability text, p_vehicle uuid, p_args jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE was boolean; want boolean;
BEGIN
  IF p_ability = 'save_car' THEN
    want := coalesce((p_args ->> 'on')::boolean, true);
    SELECT u.is_favorite INTO was FROM user_vehicle_preferences u WHERE u.user_id = p_user AND u.vehicle_id = p_vehicle;
    INSERT INTO user_vehicle_preferences AS u (user_id, vehicle_id, is_favorite) VALUES (p_user, p_vehicle, want)
    ON CONFLICT (user_id, vehicle_id) DO UPDATE SET is_favorite = excluded.is_favorite WHERE u.is_favorite IS DISTINCT FROM excluded.is_favorite;
    RETURN jsonb_build_object('was', coalesce(was, false), 'now', want);
  END IF;
  RETURN '{}'::jsonb;
END $$;

CREATE OR REPLACE FUNCTION public.orb_rule(p_user uuid, p_ability text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT coalesce(p.rule, a.rule) FROM orb_abilities a LEFT JOIN orb_permissions p ON p.ability = a.key AND p.user_id = p_user WHERE a.key = p_ability
$$;

-- The person's own hand. Needs no permission; it is theirs.
CREATE OR REPLACE FUNCTION public.orb_did(p_id uuid, p_ability text, p_vehicle uuid DEFAULT NULL, p_args jsonb DEFAULT '{}') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE me uuid := auth.uid(); a orb_acts%ROWTYPE;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in first' USING ERRCODE = '42501'; END IF;
  INSERT INTO orb_acts (id, user_id, ability, done_by, vehicle_id, args, state) VALUES (p_id, me, p_ability, 'hand', p_vehicle, coalesce(p_args, '{}'), 'asked')
  ON CONFLICT (id) DO NOTHING RETURNING * INTO a;
  IF NOT FOUND THEN
    SELECT x.* INTO a FROM orb_acts x WHERE x.id = p_id AND x.user_id = me;
    IF NOT FOUND THEN RAISE EXCEPTION 'This is not yours' USING ERRCODE = '42501'; END IF;
    RETURN jsonb_build_object('id', a.id, 'state', a.state);
  END IF;
  PERFORM orb_check(me, p_ability, p_vehicle, a.args);
  UPDATE orb_acts x SET state = 'done', settled_at = clock_timestamp(), result = orb_run(me, p_ability, p_vehicle, a.args) WHERE x.id = p_id;
  RETURN jsonb_build_object('id', p_id, 'state', 'done');
END $$;

-- The agent. Whose agent it is comes from the chat it speaks in, never from what it says.
CREATE OR REPLACE FUNCTION public.orb_agent_act(p_chat uuid, p_id uuid, p_ability text, p_vehicle uuid DEFAULT NULL, p_args jsonb DEFAULT '{}') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE who uuid; rule text; a orb_acts%ROWTYPE; waiting integer;
BEGIN
  SELECT c.user_id INTO who FROM agent_chats c WHERE c.id = p_chat;
  IF who IS NULL THEN RAISE EXCEPTION 'no such chat' USING ERRCODE = 'P0002'; END IF;
  SELECT x.* INTO a FROM orb_acts x WHERE x.id = p_id;
  IF FOUND THEN
    IF a.user_id <> who THEN RAISE EXCEPTION 'This is not theirs' USING ERRCODE = '42501'; END IF;
    RETURN jsonb_build_object('id', a.id, 'state', a.state);
  END IF;
  rule := orb_rule(who, p_ability);
  IF rule IS NULL THEN RAISE EXCEPTION 'there is no ability %', p_ability USING ERRCODE = '22023'; END IF;
  PERFORM orb_check(who, p_ability, p_vehicle, coalesce(p_args, '{}'));
  IF rule = 'ask' THEN
    SELECT count(*) INTO waiting FROM orb_acts x WHERE x.user_id = who AND x.state = 'asked' AND x.asked_at > now() - interval '1 day';
    IF waiting >= 10 THEN RAISE EXCEPTION 'ten things already wait for their answer' USING ERRCODE = '54000'; END IF;
  END IF;
  INSERT INTO orb_acts (id, user_id, ability, done_by, chat_id, vehicle_id, args, state, settled_at, result)
  VALUES (p_id, who, p_ability, 'agent', p_chat, p_vehicle, coalesce(p_args, '{}'), CASE rule WHEN 'do' THEN 'done' WHEN 'ask' THEN 'asked' ELSE 'refused' END,
          CASE WHEN rule <> 'ask' THEN clock_timestamp() END, CASE WHEN rule = 'do' THEN orb_run(who, p_ability, p_vehicle, coalesce(p_args, '{}')) WHEN rule = 'never' THEN '{"why":"turned off"}' END);
  RETURN jsonb_build_object('id', p_id, 'state', CASE rule WHEN 'do' THEN 'done' WHEN 'ask' THEN 'asked' ELSE 'refused' END);
END $$;

-- The person's answer to something their agent asked. always: from now on without asking, where that is allowed at all.
CREATE OR REPLACE FUNCTION public.orb_settle(p_id uuid, p_yes boolean, p_always boolean DEFAULT false, p_result jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE me uuid := auth.uid(); a orb_acts%ROWTYPE;
BEGIN
  SELECT x.* INTO a FROM orb_acts x WHERE x.id = p_id AND x.user_id = me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'This is not yours' USING ERRCODE = '42501'; END IF;
  IF a.state <> 'asked' THEN RETURN jsonb_build_object('id', a.id, 'state', a.state); END IF;
  IF coalesce(p_always, false) THEN PERFORM orb_allow(a.ability, CASE WHEN p_yes THEN 'do' ELSE 'never' END); END IF;
  UPDATE orb_acts x SET state = CASE WHEN p_yes THEN 'done' ELSE 'refused' END, settled_at = clock_timestamp(),
    result = CASE WHEN p_yes THEN orb_run(me, a.ability, a.vehicle_id, a.args) || coalesce(p_result, '{}') END WHERE x.id = p_id;
  RETURN jsonb_build_object('id', a.id, 'state', CASE WHEN p_yes THEN 'done' ELSE 'refused' END);
END $$;

CREATE OR REPLACE FUNCTION public.orb_allow(p_ability text, p_rule text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE me uuid := auth.uid();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in first' USING ERRCODE = '42501'; END IF;
  IF p_rule IS NULL OR p_rule NOT IN ('do', 'ask', 'never') THEN RAISE EXCEPTION 'the rule is do, ask or never' USING ERRCODE = '22023'; END IF;
  INSERT INTO orb_permissions AS p (user_id, ability, kind, rule) SELECT me, a.key, a.kind, p_rule FROM orb_abilities a WHERE a.key = p_ability
  ON CONFLICT (user_id, ability) DO UPDATE SET rule = excluded.rule, set_at = now();
  IF NOT FOUND THEN RAISE EXCEPTION 'there is no ability %', p_ability USING ERRCODE = '22023'; END IF;
  RETURN jsonb_build_object('ability', p_ability, 'rule', p_rule);
EXCEPTION WHEN check_violation THEN
  RAISE EXCEPTION 'What reaches another person is always asked first' USING ERRCODE = '23514';
END $$;

CREATE OR REPLACE FUNCTION public.orb_undo(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE me uuid := auth.uid(); a orb_acts%ROWTYPE;
BEGIN
  SELECT x.* INTO a FROM orb_acts x WHERE x.id = p_id AND x.user_id = me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'This is not yours' USING ERRCODE = '42501'; END IF;
  IF a.state = 'undone' THEN RETURN jsonb_build_object('id', a.id, 'state', 'undone'); END IF;
  IF a.state <> 'done' OR a.ability <> 'save_car' OR a.vehicle_id IS NULL THEN RAISE EXCEPTION 'This cannot be undone' USING ERRCODE = '55000'; END IF;
  PERFORM orb_run(me, 'save_car', a.vehicle_id, jsonb_build_object('on', coalesce((a.result ->> 'was')::boolean, false)));
  UPDATE orb_acts x SET state = 'undone', settled_at = clock_timestamp() WHERE x.id = p_id;
  RETURN jsonb_build_object('id', a.id, 'state', 'undone');
END $$;

-- What the orb shows its person: what it may do, what waits for them, what was done.
CREATE OR REPLACE FUNCTION public.orb_mine(p_limit integer DEFAULT 30) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT CASE WHEN auth.uid() IS NOT NULL THEN jsonb_build_object(
    'abilities', (SELECT jsonb_agg(jsonb_build_object('key', a.key, 'kind', a.kind, 'label', a.label, 'symbol', a.symbol, 'rule', orb_rule(auth.uid(), a.key)) ORDER BY a.place) FROM orb_abilities a),
    'acts', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'ability', x.ability, 'by', x.done_by, 'chat', x.chat_id, 'car', x.vehicle_id, 'car_name', nullif(concat_ws(' ', v.year, v.make, v.model), ''),
        'args', x.args, 'state', x.state, 'at', coalesce(x.settled_at, x.asked_at), 'undo', x.state = 'done' AND x.ability = 'save_car' AND x.vehicle_id IS NOT NULL) ORDER BY x.asked_at DESC)
      FROM (SELECT * FROM orb_acts o WHERE o.user_id = auth.uid() ORDER BY o.asked_at DESC LIMIT least(greatest(coalesce(p_limit, 30), 1), 100)) x LEFT JOIN vehicles v ON v.id = x.vehicle_id), '[]'::jsonb)) END
$$;

-- What the agent in one chat is told it may do.
CREATE OR REPLACE FUNCTION public.orb_agent_abilities(p_chat uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_agg(jsonb_build_object('key', a.key, 'kind', a.kind, 'label', a.label, 'tells', a.tells_agent, 'rule', orb_rule(c.user_id, a.key)) ORDER BY a.place) FROM agent_chats c CROSS JOIN orb_abilities a WHERE c.id = p_chat
$$;

COMMENT ON FUNCTION public.orb_did(uuid, text, uuid, jsonb) IS 'An act by the person''s own hand on their orb: does it and keeps the row. The id comes from the phone, so sending again lands it once.';
COMMENT ON FUNCTION public.orb_agent_act(uuid, uuid, text, uuid, jsonb) IS 'An act by the agent of a chat, for that chat''s person. Their rule decides: done, asked (waits on their orb) or refused. Service key only.';
COMMENT ON FUNCTION public.orb_settle(uuid, boolean, boolean, jsonb) IS 'The person''s yes or no to an act their agent asked about. p_always keeps the answer as their rule; what reaches another person stays asked.';
COMMENT ON FUNCTION public.orb_mine(integer) IS 'The caller''s orb: every ability with their rule, and the newest acts, waiting ones included. Null when signed out.';

REVOKE ALL ON FUNCTION public.orb_check(uuid, text, uuid, jsonb), public.orb_run(uuid, text, uuid, jsonb), public.orb_rule(uuid, text), public.orb_did(uuid, text, uuid, jsonb),
  public.orb_agent_act(uuid, uuid, text, uuid, jsonb), public.orb_settle(uuid, boolean, boolean, jsonb), public.orb_allow(text, text), public.orb_undo(uuid),
  public.orb_mine(integer), public.orb_agent_abilities(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.orb_did(uuid, text, uuid, jsonb), public.orb_settle(uuid, boolean, boolean, jsonb), public.orb_allow(text, text), public.orb_undo(uuid), public.orb_mine(integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.orb_agent_act(uuid, uuid, text, uuid, jsonb), public.orb_agent_abilities(uuid) TO service_role;
COMMIT;
