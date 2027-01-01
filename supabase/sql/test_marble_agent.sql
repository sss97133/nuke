-- The marble's own agent: who may ask, who may query for whom. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role') $$;
CREATE TABLE agent_runners (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, agent text, name text, seen_at timestamptz DEFAULT now(), plan_used numeric, plan_resets_at timestamptz, UNIQUE (user_id, agent, name));
CREATE TABLE agent_chats (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, agent text, door text CONSTRAINT agent_chats_door_check CHECK (door = 'nuke-app'), external_id text, runner_id uuid, continues uuid, title text,
  state text, doing text, goes_on boolean DEFAULT false, stopped_at timestamptz, turns int DEFAULT 0, said int DEFAULT 0, tokens_out bigint DEFAULT 0, text_wanted_at timestamptz, text_at timestamptz, started_at timestamptz, last_at timestamptz);
CREATE TABLE vehicles (id uuid PRIMARY KEY);
CREATE TABLE agent_chat_cars (chat_id uuid, vehicle_id uuid REFERENCES vehicles (id), basis text, about boolean, first_at timestamptz, last_at timestamptz);
CREATE TABLE agent_chat_turns (id uuid PRIMARY KEY, chat_id uuid, seq int, who text, kind text, body text, detail jsonb, said_at timestamptz DEFAULT now(), taken_at timestamptz);
CREATE FUNCTION agent_runner_of(p uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('name', name, 'answers', true) FROM agent_runners WHERE user_id = p LIMIT 1 $$;
CREATE TABLE secrets (owner uuid, word text); ALTER TABLE secrets ENABLE ROW LEVEL SECURITY; GRANT SELECT ON secrets TO authenticated;
CREATE POLICY own ON secrets FOR SELECT TO authenticated USING (owner = auth.uid());
INSERT INTO secrets VALUES ('11111111-1111-4111-8111-111111111111', 'mine'), ('22222222-2222-4222-8222-222222222222', 'theirs');
INSERT INTO agent_runners (user_id, agent, name) VALUES ('11111111-1111-4111-8111-111111111111', 'claude', 'Mac');
\ir ../migrations/20270101051500_marble_query_allowed_functions.sql
\ir ../migrations/20270101053000_marble_asks_own_agent.sql
DO $$
DECLARE me text := '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}'; other text := '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}';
  svc text := '{"role":"service_role"}'; chat uuid; b jsonb; turn uuid := gen_random_uuid();
BEGIN
  PERFORM set_config('request.jwt.claims', me, true); SET LOCAL ROLE authenticated;
  ASSERT marble_agent() ->> 'name' = 'Mac';
  chat := (marble_say(NULL, turn, 'show me the broncos', '{"page":"/"}') ->> 'chat')::uuid;
  ASSERT (marble_say(NULL, turn, 'show me the broncos') ->> 'again')::boolean, 'the same turn lands once';
  PERFORM marble_say(chat, gen_random_uuid(), 'cheaper');
  BEGIN PERFORM marble_query_for('22222222-2222-4222-8222-222222222222', 'select * from secrets'); RAISE EXCEPTION 'a signed-in person queried for another'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claims', other, true);
  ASSERT marble_agent() IS NULL;
  BEGIN PERFORM marble_say(chat, gen_random_uuid(), 'hello'); RAISE EXCEPTION 'someone wrote in another''s chat'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM marble_say(NULL, gen_random_uuid(), 'hello'); RAISE EXCEPTION 'a chat without a computer'; EXCEPTION WHEN no_data_found THEN NULL; END;
  PERFORM set_config('request.jwt.claims', svc, true); SET LOCAL ROLE service_role;
  ASSERT marble_query_for('11111111-1111-4111-8111-111111111111', 'select word from secrets') = '[{"word":"mine"}]', 'row security holds for the person';
  RESET ROLE; PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claim.role', '', true);
  b := agent_runner_beat('11111111-1111-4111-8111-111111111111', 'claude', 'Mac');
  ASSERT b #>> '{chats,0,door}' = 'marble' AND jsonb_array_length(b #> '{chats,0,waiting}') = 2 AND b #>> '{chats,0,waiting,0,detail,screen,page}' = '/', b::text;
  ASSERT NOT has_function_privilege('anon', 'marble_query_for(uuid,text)', 'execute') AND NOT has_function_privilege('authenticated', 'marble_query_for(uuid,text)', 'execute');
  ASSERT NOT has_schema_privilege('authenticated', 'public', 'create'), 'the schema is closed again';
  RAISE NOTICE 'marble agent: all held';
END $$;
