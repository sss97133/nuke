-- Contract for 20261217160000_guest_owner_photo_intake.sql, on an empty disposable Postgres 17 database.
-- A new person sends nothing they did not pick, starts one private car from one line, and files only their photos on it.
-- ALLOW_RAW_TESTIMONY_WRITE: the inserts below are fixtures in stub tables of a throwaway local database, never production.
\set ON_ERROR_STOP on
CREATE SCHEMA auth;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('t.uid', true), '')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{}'::jsonb $$;
CREATE TABLE public.profiles(id uuid PRIMARY KEY);
CREATE TABLE public.canonical_makes(canonical_name text, display_name text, aliases text[]);
INSERT INTO canonical_makes VALUES ('LAND ROVER', 'Land Rover', '{land rover,landrover,range,range rover}'), ('ROVER', 'Rover', '{rover}'),
  ('CHEVROLET', 'Chevrolet', '{chevy}');
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid GENERATED ALWAYS AS (uploaded_by) STORED, owner_id uuid, uploaded_by uuid, created_by_user_id uuid,
  year integer, make text, model text, vin text, is_public boolean, status text, is_draft boolean, entry_type text, verification_status text,
  source text, profile_origin text, import_method text, content_source_type text, vin_source text, year_source text, make_source text,
  model_source text, origin_metadata jsonb, deleted_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES vehicles(id), source text, is_superseded boolean, is_sensitive boolean, file_hash text);
CREATE TABLE public.reattribution_audit(observation_type text, old_observation_id uuid REFERENCES vehicle_images(id), old_vehicle_id uuid REFERENCES vehicles(id),
  new_observation_id uuid REFERENCES vehicle_images(id), new_vehicle_id uuid REFERENCES vehicles(id), reason text, actor_user_id uuid);
CREATE TABLE public.photo_reading_switches(user_id uuid PRIMARY KEY, is_on boolean NOT NULL, changed_at timestamptz DEFAULT now());
-- the live writer, cut to what this contract reads
CREATE FUNCTION public.attribute_testimony(text, uuid, uuid, text, uuid, numeric, text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM vehicle_images a JOIN vehicle_images b ON b.file_hash = a.file_hash AND b.vehicle_id = $3 WHERE a.id = $2) THEN
    RETURN '{"success":false,"error":"file_hash_exists_on_target"}'; END IF;
  UPDATE vehicle_images SET vehicle_id = $3 WHERE id = $2;
  INSERT INTO reattribution_audit VALUES ($1, $2, NULL, $2, $3, 'first_attribution: ' || $4 || '; confidence=' || $6 || '; signal=' || $7, $5);
  RETURN '{"success":true}';
END $$;
CREATE FUNCTION pg_temp.ok(b boolean, what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF b IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok  %', what; END $$;
CREATE FUNCTION pg_temp.raises(q text, what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ok  % (%)', what, SQLERRM; RETURN; END;
  RAISE EXCEPTION 'FAILED, nothing raised: %', what; END $$;
CREATE FUNCTION pg_temp.u(n integer) RETURNS uuid LANGUAGE sql AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.be(n integer) RETURNS void LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('t.uid', coalesce(pg_temp.u(n)::text, ''), false); END $$;
INSERT INTO auth.users SELECT pg_temp.u(n) FROM generate_series(1, 3) n;
INSERT INTO profiles SELECT pg_temp.u(n) FROM generate_series(1, 3) n;
INSERT INTO vehicle_images(id, user_id, source, file_hash) VALUES (pg_temp.u(11), pg_temp.u(1), 'capture_relay_ios', 'x');
\ir ../migrations/20261217160000_guest_owner_photo_intake.sql
\ir ../migrations/20261218120000_start_my_vehicle_generated_user_id.sql
\ir ../migrations/20270101223000_one_car_however_it_is_typed.sql

-- what leaves the phone
SELECT pg_temp.be(1);
SELECT pg_temp.ok(my_photo_sharing() @> '{"way":"library","sends_unpicked":true}', 'a phone that already sent its library keeps sending');
SELECT pg_temp.be(2);
SELECT pg_temp.ok(my_photo_sharing() @> '{"way":"by_hand","reads_library":false,"sends_unpicked":false}', 'a new person sends only what they pick');
SELECT pg_temp.raises($$SELECT set_photo_sharing('library')$$, 'automatic is closed to a new person');
SELECT pg_temp.raises($$SELECT set_photo_sharing('helper')$$, 'the helper is closed until it is measured');
SELECT pg_temp.be(1);
SELECT pg_temp.ok(set_photo_sharing('by_hand') @> '{"way":"by_hand"}', 'anyone can turn it down to by hand');
SELECT pg_temp.ok(set_photo_sharing('library') @> '{"way":"library"}', 'and a phone that was already sending can turn it back on');
SELECT pg_temp.be(NULL);
SELECT pg_temp.raises('SELECT my_photo_sharing()', 'signed out reads nothing');
SELECT pg_temp.raises($$SELECT start_my_vehicle('1995 Land Rover Defender')$$, 'signed out starts nothing');
SELECT pg_temp.ok(NOT has_function_privilege('anon', 'start_my_vehicle(text)', 'execute') AND NOT has_function_privilege('anon', 'file_my_photos(uuid,uuid[])', 'execute')
  AND NOT has_table_privilege('authenticated', 'photo_sharing_choices', 'select,insert,update'), 'no signed-out calls, no direct table access');

-- one line starts one private car
SELECT pg_temp.be(2);
CREATE TEMP TABLE made AS SELECT start_my_vehicle('1995  Land Rover Defender 90') r;
SELECT pg_temp.ok((SELECT r ->> 'status' = 'started' FROM made), 'started');
SELECT pg_temp.ok((SELECT (year, make, model) = (1995, 'Land Rover', 'Defender 90') AND NOT is_public AND user_id = pg_temp.u(2) AND verification_status = 'unverified'
  FROM vehicles WHERE id = (SELECT (r ->> 'vehicle_id')::uuid FROM made)), 'Land Rover, not Rover; private, theirs, unverified');
SELECT pg_temp.ok((SELECT array_agg(user_id) = ARRAY[pg_temp.u(2)] AND NOT bool_or(is_on) FROM photo_reading_switches), 'a guest''s photos are not read on someone else''s plan');
SELECT pg_temp.ok(start_my_vehicle('1995 land rover defender 90') = jsonb_build_object('status', 'yours', 'vehicle_id', (SELECT r ->> 'vehicle_id' FROM made)), 'a second tap is the same car');
CREATE TEMP TABLE rr AS SELECT start_my_vehicle('1993 Range Rover Classic') r;
SELECT pg_temp.ok((SELECT (make, model) = ('Land Rover', 'Range Rover Classic') FROM vehicles WHERE id = (SELECT (r ->> 'vehicle_id')::uuid FROM rr)), 'a Range Rover keeps its model');
CREATE TEMP TABLE ch AS SELECT start_my_vehicle('Chevy K10 1984') r;
SELECT pg_temp.ok(start_my_vehicle('1984 Chevrolet K-10') = jsonb_build_object('status', 'yours', 'vehicle_id', (SELECT r ->> 'vehicle_id' FROM ch)), 'the same truck in other words is the same car');
SELECT pg_temp.ok((SELECT (make, model) = ('Chevrolet', 'K10') FROM vehicles WHERE id = (SELECT (r ->> 'vehicle_id')::uuid FROM ch)), 'the year can come last');
SELECT pg_temp.ok(start_my_vehicle('Land Rover Defender') ->> 'status' = 'needs_year' AND start_my_vehicle('1995 Zzyzx 90') ->> 'status' = 'needs_make'
  AND start_my_vehicle('1995 Land Rover') ->> 'status' = 'needs_model', 'what is missing is named, nothing is guessed');
INSERT INTO vehicles(id, vin, is_public, status, uploaded_by) VALUES (pg_temp.u(21), 'SALDV2282SA000001', true, 'active', pg_temp.u(3)), (pg_temp.u(22), 'SALDV2282SA000002', false, 'active', pg_temp.u(3));
SELECT pg_temp.ok(start_my_vehicle('saldv2282sa000001') = jsonb_build_object('status', 'on_record', 'vehicle_id', pg_temp.u(21)), 'a VIN on record is shown, not handed over');
SELECT pg_temp.ok(start_my_vehicle('SALDV2282SA000002') = '{"status":"vin_not_found"}' AND start_my_vehicle('SALDV2282SA000003') = '{"status":"vin_not_found"}', 'a private car and an unknown VIN answer the same');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM vehicles WHERE vin = 'SALDV2282SA000003'), 'typing a VIN never takes it');
-- user_id is generated from uploaded_by, as on production: a car they uploaded, and a car another account uploaded that names them owner.
INSERT INTO vehicles(id, vin, is_public, status, owner_id, uploaded_by) VALUES (pg_temp.u(23), 'SALDV2282SA000004', false, 'active', pg_temp.u(2), pg_temp.u(3)),
  (pg_temp.u(24), 'SALDV2282SA000005', false, 'active', NULL, pg_temp.u(2));
SELECT pg_temp.ok(start_my_vehicle('SALDV2282SA000004') ->> 'status' = 'yours' AND start_my_vehicle('SALDV2282SA000005') ->> 'status' = 'yours', 'yours means a car they can file photos on');

-- their photos, their car
INSERT INTO vehicle_images(id, user_id, vehicle_id, file_hash) VALUES (pg_temp.u(31), pg_temp.u(2), NULL, 'a'), (pg_temp.u(32), pg_temp.u(3), NULL, 'b'),
  (pg_temp.u(33), pg_temp.u(2), pg_temp.u(21), 'c'), (pg_temp.u(34), pg_temp.u(2), NULL, 'a');
CREATE TEMP TABLE f AS SELECT p ->> 'image_id' i, p ->> 'status' s FROM jsonb_array_elements(file_my_photos((SELECT (r ->> 'vehicle_id')::uuid FROM made),
  ARRAY(SELECT pg_temp.u(n) FROM generate_series(31, 35) n)) -> 'photos') p;
SELECT pg_temp.ok((SELECT array_agg(s ORDER BY i) FROM f) = '{filed,not_found,on_another_car,already,not_found}', 'filed; a stranger''s photo, a photo on another car, a copy and an unknown are not');
CREATE FUNCTION pg_temp.conf(n integer) RETURNS boolean LANGUAGE sql AS $$ SELECT owner_confirmed_photo(pg_temp.u(n), (SELECT (r ->> 'vehicle_id')::uuid FROM made), pg_temp.u(2)) $$;
SELECT pg_temp.ok(pg_temp.conf(31) AND NOT pg_temp.conf(32) AND NOT pg_temp.conf(33) AND NOT pg_temp.conf(34), 'only the photo that is on the car is confirmed');
-- ALLOW_RAW_TESTIMONY_WRITE: a fixture in the same throwaway local database
INSERT INTO vehicle_images(id, user_id, vehicle_id, file_hash) SELECT pg_temp.u(36), pg_temp.u(2), (r ->> 'vehicle_id')::uuid, 'z' FROM made;
SELECT pg_temp.ok(NOT pg_temp.conf(36), 'a photo a filer put there is not confirmed');
SELECT file_my_photos((SELECT (r ->> 'vehicle_id')::uuid FROM made), ARRAY[pg_temp.u(36), pg_temp.u(31)]);
SELECT pg_temp.ok(pg_temp.conf(36) AND (SELECT count(*) = 2 FROM reattribution_audit), 'until its owner picks it, and a second pick adds nothing');
-- ALLOW_RAW_TESTIMONY_WRITE: stub rows in the same throwaway local database
UPDATE reattribution_audit SET reason = 'signed_in_move: mine; signal=owner_pick' WHERE new_observation_id = pg_temp.u(36);
SELECT pg_temp.ok(NOT pg_temp.conf(36), 'a note a person typed on a move is not a pick');
UPDATE reattribution_audit SET reason = 'confirms existing filing: picked by the photo''s owner; signal=owner_pick' WHERE new_observation_id = pg_temp.u(36);
SELECT pg_temp.ok(pg_temp.conf(36), 'and the real one counts');
UPDATE vehicle_images SET vehicle_id = pg_temp.u(21) WHERE id = pg_temp.u(36);
SELECT pg_temp.ok(NOT pg_temp.conf(36), 'a photo moved off the car is no longer confirmed on it');
CREATE FUNCTION pg_temp.put_back() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.vehicle_id := OLD.vehicle_id; RETURN NEW; END $$;
INSERT INTO vehicle_images(id, user_id, file_hash) VALUES (pg_temp.u(37), pg_temp.u(2), 'gate');
CREATE TRIGGER put_back BEFORE UPDATE ON vehicle_images FOR EACH ROW WHEN (NEW.file_hash = 'gate') EXECUTE FUNCTION pg_temp.put_back();
SELECT pg_temp.ok(file_my_photos((SELECT (r ->> 'vehicle_id')::uuid FROM made), ARRAY[pg_temp.u(37)]) #>> '{photos,0,status}' = 'refused', 'a photo the gate puts back is not reported as filed');
SELECT pg_temp.ok(NOT has_function_privilege('authenticated', 'owner_confirmed_photo(uuid,uuid,uuid)', 'execute'), 'the check is for writers, not browsers');
SELECT pg_temp.ok((SELECT vehicle_id IS NULL FROM vehicle_images WHERE id = pg_temp.u(32)), 'the stranger''s photo did not move');
SELECT pg_temp.raises(format('SELECT file_my_photos(%L, ARRAY[%L]::uuid[])', pg_temp.u(21), pg_temp.u(31)), 'not onto someone else''s car');
SELECT pg_temp.ok(start_my_vehicle('1969 Chevy C10') ->> 'status' = 'started' AND start_my_vehicle('1970 Chevy C10') ->> 'status' = 'started' AND start_my_vehicle('1971 Chevy C10') ->> 'status' = 'too_many', 'five an hour');

\ir ../rollbacks/20261217160000_guest_owner_photo_intake_down.sql
SELECT pg_temp.ok(to_regclass('photo_sharing_choices') IS NULL AND (SELECT count(*) > 0 FROM vehicles), 'reverted; the cars stay');
