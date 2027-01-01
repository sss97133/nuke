-- A connected assistant's two car calls: whose cars, and as whom a car is started. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
-- ALLOW_RAW_TESTIMONY_WRITE: the rows below go into stand-in tables this file creates on an empty test database, never production.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role') $$;
CREATE TABLE vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year int, make text, model text, vin text, is_public boolean, keeper uuid, at timestamptz DEFAULT now());
CREATE TABLE vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES vehicles (id), user_id uuid, is_superseded boolean);
-- Stand-ins for the two functions the wrappers call; their own rules are tested with them.
CREATE FUNCTION account_own_cars(p_user uuid) RETURNS TABLE(vehicle_id uuid, since timestamptz) LANGUAGE sql STABLE AS $$ SELECT id, at FROM public.vehicles WHERE keeper = p_user $$;
CREATE FUNCTION start_my_vehicle(p_text text) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('as', auth.uid(), 'role', auth.role(), 'text', p_text) $$;
INSERT INTO vehicles (id, year, make, model, keeper) VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1978, 'Ford', 'Bronco', '11111111-1111-4111-8111-111111111111'), ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 1973, 'Pontiac', 'Firebird', '22222222-2222-4222-8222-222222222222');
INSERT INTO vehicle_images (vehicle_id, user_id) VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111'), ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '22222222-2222-4222-8222-222222222222');
\ir ../migrations/20270101181700_own_cars_for_a_connected_assistant.sql
DO $$
DECLARE me uuid := '11111111-1111-4111-8111-111111111111'; r jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true); SET LOCAL ROLE service_role;
  r := my_cars_for(me);
  ASSERT (r ->> 'total')::int = 1 AND r #>> '{cars,0,model}' = 'Bronco', 'only their own car: ' || r;
  ASSERT (r #>> '{cars,0,my_photos}')::int = 1, 'only their own photos are counted';
  ASSERT my_cars_for('33333333-3333-4333-8333-333333333333') @> '{"total":0,"cars":[]}', 'a new person has an empty list, not null';
  r := start_my_vehicle_for(me, '1978 Ford Bronco');
  ASSERT (r ->> 'as')::uuid = me AND r ->> 'role' = 'authenticated', 'the car is started as the person: ' || r;
END $$;
DO $$
DECLARE who text;
BEGIN
  FOREACH who IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    ASSERT NOT has_function_privilege(who, 'my_cars_for(uuid)', 'execute') AND NOT has_function_privilege(who, 'start_my_vehicle_for(uuid,text)', 'execute'), who || ' can name another person';
  END LOOP;
  PERFORM set_config('request.jwt.claims', '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}', true);
  BEGIN PERFORM my_cars_for('22222222-2222-4222-8222-222222222222'); RAISE EXCEPTION 'answered without the service key'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
