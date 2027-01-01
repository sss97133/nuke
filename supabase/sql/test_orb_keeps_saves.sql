-- A car saved with any button is kept as an act, once. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
\ir test_orb_permissions.sql
\ir ../migrations/20270101215532_orb_keeps_saves_by_hand.sql
\ir ../migrations/20270101215532_orb_keeps_saves_by_hand.sql
GRANT INSERT, UPDATE, DELETE ON user_vehicle_preferences TO authenticated;
DO $$
DECLARE me uuid := '11111111-1111-4111-8111-111111111111'; car uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; chat uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'; kept uuid; a orb_acts%ROWTYPE;
BEGIN
  DELETE FROM user_vehicle_preferences;
  DELETE FROM orb_acts;
  PERFORM set_config('request.jwt.claims', '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}', true); SET LOCAL ROLE authenticated;
  INSERT INTO user_vehicle_preferences (user_id, vehicle_id, is_favorite) VALUES (me, car, true) ON CONFLICT (user_id, vehicle_id) DO UPDATE SET is_favorite = excluded.is_favorite;
  INSERT INTO user_vehicle_preferences (user_id, vehicle_id, is_favorite) VALUES (me, car, true) ON CONFLICT (user_id, vehicle_id) DO UPDATE SET is_favorite = excluded.is_favorite;
  SELECT * INTO STRICT a FROM orb_acts; kept := a.id;
  ASSERT a.done_by = 'hand' AND a.ability = 'save_car' AND a.vehicle_id = car AND a.state = 'done' AND (a.args ->> 'on')::boolean, 'a save by button is one row, pressed twice or not';
  ASSERT orb_undo(kept) ->> 'state' = 'undone' AND (SELECT count(*) FROM orb_acts) = 1, 'taken back in the orb it adds no row';
  ASSERT NOT (SELECT is_favorite FROM user_vehicle_preferences);
  PERFORM orb_did(gen_random_uuid(), 'save_car', car, '{"on":true}'); ASSERT (SELECT count(*) FROM orb_acts) = 2, 'saved on the orb it is kept once';
  UPDATE user_vehicle_preferences SET is_favorite = false; ASSERT (SELECT count(*) FROM orb_acts WHERE args ->> 'on' = 'false') = 1, 'taking it off is an act too';
  DELETE FROM user_vehicle_preferences; ASSERT (SELECT count(*) FROM orb_acts) = 3, 'a row that saved nothing leaves without an act';
  INSERT INTO user_vehicle_preferences (user_id, vehicle_id, is_favorite) VALUES (me, car, false); ASSERT (SELECT count(*) FROM orb_acts) = 3;
  SET LOCAL ROLE service_role; PERFORM orb_agent_act(chat, gen_random_uuid(), 'save_car', car); RESET ROLE;
  ASSERT (SELECT count(*) FROM orb_acts) = 4 AND (SELECT count(*) FROM orb_acts WHERE done_by = 'agent') = 1, 'what the agent saves is the agent''s, once';
  RAISE NOTICE 'saves by hand: all held';
END $$;
