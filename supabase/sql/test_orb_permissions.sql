-- The orb's permissions: who may let it do what, and what is kept. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE TABLE vehicles (id uuid PRIMARY KEY, year int, make text, model text, is_public boolean, owner uuid);
CREATE FUNCTION vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT EXISTS (SELECT 1 FROM vehicles WHERE id = p_vehicle_id AND owner = p_user_id) $$;
CREATE TABLE agent_chats (id uuid PRIMARY KEY, user_id uuid);
CREATE TABLE user_vehicle_preferences (user_id uuid REFERENCES auth.users (id), vehicle_id uuid REFERENCES vehicles (id), is_favorite boolean DEFAULT false, UNIQUE (user_id, vehicle_id));
GRANT SELECT ON user_vehicle_preferences TO authenticated;
INSERT INTO auth.users VALUES ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
INSERT INTO vehicles VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1972, 'Ford', 'Bronco', true, NULL), ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 1970, 'Secret', 'Car', false, '22222222-2222-4222-8222-222222222222');
INSERT INTO agent_chats VALUES ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', '11111111-1111-4111-8111-111111111111');
\ir ../migrations/20270101173000_orb_permissions_and_acts.sql
\ir ../migrations/20270101173000_orb_permissions_and_acts.sql
DO $$
DECLARE me text := '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}'; other text := '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}';
  car uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; secret uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'; chat uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  saved uuid := gen_random_uuid(); mail uuid := gen_random_uuid(); asked uuid := gen_random_uuid(); x uuid := gen_random_uuid(); m jsonb; letter jsonb := '{"to":"a@example.com","subject":"The Targa","body":"Is the VIN plate there?"}';
BEGIN
  SET LOCAL ROLE service_role;
  ASSERT (SELECT count(*) FROM jsonb_array_elements(orb_agent_abilities(chat)) e WHERE e ->> 'rule' = 'ask') = 1, 'only reaching people is asked at first';
  ASSERT (SELECT bool_and(e ? 'kind' AND e ? 'label' AND e ? 'tells') FROM jsonb_array_elements(orb_agent_abilities(chat)) e);
  ASSERT orb_agent_act(chat, saved, 'save_car', car) ->> 'state' = 'done';
  ASSERT orb_agent_act(chat, saved, 'save_car', car) ->> 'state' = 'done', 'the same act lands once';
  ASSERT orb_agent_act(chat, mail, 'email', NULL, letter) ->> 'state' = 'asked';
  BEGIN PERFORM orb_agent_act(chat, x, 'open_car', secret); RAISE EXCEPTION 'a car they may not see'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM orb_agent_act(chat, x, 'go', secret, '{"place":"cars"}'); RAISE EXCEPTION 'a hidden car by the side door'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM orb_agent_act(chat, x, 'buy', car); RAISE EXCEPTION 'an ability that is not there'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM orb_agent_act(chat, x, 'email', NULL, letter || '{"to":"a@example.com, b@example.com"}'); RAISE EXCEPTION 'two addresses'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM orb_did(x, 'go', NULL, '{"place":"cars"}'); RAISE EXCEPTION 'the service key is nobody''s hand'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  ASSERT (SELECT is_favorite FROM user_vehicle_preferences WHERE vehicle_id = car);

  PERFORM set_config('request.jwt.claims', other, true); SET LOCAL ROLE authenticated;
  ASSERT jsonb_array_length(orb_mine() -> 'acts') = 0 AND (SELECT count(*) FROM orb_acts) = 0, 'nobody sees another''s acts';
  BEGIN PERFORM orb_settle(mail, true); RAISE EXCEPTION 'someone else said yes'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM orb_undo(saved); RAISE EXCEPTION 'someone else took it back'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM orb_did(saved, 'go', NULL, '{"place":"cars"}'); RAISE EXCEPTION 'someone else''s id'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM orb_agent_act(chat, x, 'save_car', car); RAISE EXCEPTION 'a person spoke as an agent'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM orb_run('11111111-1111-4111-8111-111111111111', 'save_car', car, '{"on":false}'); RAISE EXCEPTION 'a person wrote another''s row'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN INSERT INTO orb_permissions (user_id, ability, kind, rule) VALUES ('22222222-2222-4222-8222-222222222222', 'go', 'show', 'do'); RAISE EXCEPTION 'a raw write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;

  PERFORM set_config('request.jwt.claims', me, true);
  m := orb_mine(); ASSERT m #>> '{acts,0,ability}' = 'email' AND m #>> '{acts,1,car_name}' = '1972 Ford Bronco' AND (m #>> '{acts,1,undo}')::boolean, m::text;
  ASSERT orb_undo(saved) ->> 'state' = 'undone' AND orb_undo(saved) ->> 'state' = 'undone';
  ASSERT NOT (SELECT is_favorite FROM user_vehicle_preferences WHERE vehicle_id = car) ;
  BEGIN PERFORM orb_allow('email', 'do'); RAISE EXCEPTION 'mail went out unasked'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM orb_settle(mail, true, true); RAISE EXCEPTION 'always, for mail'; EXCEPTION WHEN check_violation THEN NULL; END;
  ASSERT (SELECT state FROM orb_acts WHERE id = mail) = 'asked', 'the refused always left it waiting';
  ASSERT orb_settle(mail, true, false, '{"with":"Mail"}') ->> 'state' = 'done' AND orb_settle(mail, false) ->> 'state' = 'done', 'answered once';
  BEGIN PERFORM orb_undo(mail); RAISE EXCEPTION 'a sent mail came back'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
  PERFORM orb_allow('save_car', 'ask'); PERFORM orb_allow('show_cars', 'never');
  ASSERT orb_did(x, 'show_cars', NULL, '{"words":"bronco"}') ->> 'state' = 'done', 'their own hand needs no permission';

  SET LOCAL ROLE service_role;
  ASSERT orb_agent_act(chat, asked, 'save_car', car) ->> 'state' = 'asked' AND orb_agent_act(chat, gen_random_uuid(), 'show_cars', NULL, '{"words":"bronco"}') ->> 'state' = 'refused';
  RESET ROLE; ASSERT NOT (SELECT is_favorite FROM user_vehicle_preferences WHERE vehicle_id = car), 'asked is not done';
  SET LOCAL ROLE authenticated; PERFORM orb_settle(asked, true, true);
  RESET ROLE; ASSERT (SELECT is_favorite FROM user_vehicle_preferences WHERE vehicle_id = car) AND orb_rule('11111111-1111-4111-8111-111111111111', 'save_car') = 'do';
  BEGIN INSERT INTO orb_permissions VALUES ('11111111-1111-4111-8111-111111111111', 'email', 'change', 'do'); RAISE EXCEPTION 'mail called something else'; EXCEPTION WHEN foreign_key_violation OR unique_violation THEN NULL; END;
  ASSERT NOT has_function_privilege('anon', 'orb_mine(integer)', 'execute') AND NOT has_function_privilege('authenticated', 'orb_rule(uuid,text)', 'execute');
  RAISE NOTICE 'orb permissions: all held';
END $$;
