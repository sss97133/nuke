-- vehicles.vin never takes a word. Run on an empty disposable database (dm_refinement_*), from the repo root.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_(refinement|fold)_' THEN RAISE EXCEPTION 'disposable database only'; END IF;
END $$;
DO $$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vin text, make text);
CREATE TABLE public.vin_revert_guard_log (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id uuid NOT NULL, -- guardrail-allow(center-key-fk): vin_revert_guard_log.vehicle_id: test stub of the live log, which has no key either
  kept_vin text, blocked_vin text, app_writer text, application_name text, db_user text, query_head text,
  blocked_at timestamptz NOT NULL DEFAULT now(), kind text NOT NULL);
\ir ../migrations/20261223180000_vehicles_refuse_word_vin.sql
\ir ../migrations/20261223180000_vehicles_refuse_word_vin.sql
\ir ../migrations/20261224080000_vehicles_refuse_padded_vin.sql
\ir ../migrations/20261224080000_vehicles_refuse_padded_vin.sql

DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['ROADART','SEEMS','/','-AND-FORK/','None','WAUZZZ','SLDNBS','FL26S22BOS','W67BOS','M5.1BOS',
                           'BILLOFSALEM11','NOVINSTK7788','NOTITLEGRB15716',
                           '0000138570F131004','00000000000306096','11111111111111111','12345671234567812','1234567891011','123456789IIUU'] LOOP
    ASSERT public.vin_is_word(v), v || ' should be refused';
  END LOOP;
  FOREACH v IN ARRAY ARRAY['1G1YY22P0R5100001','194677S100001','12','DB4/1/R','AM300/1234','WP0ZZZ91ZDS100001','A208Q17325',
                           'SMTD54HF5PTBA7993','NO1234','118TBAF25MRC79628','00867S108306','0001234','11111','10912345678901','11304412345672','','  '] LOOP
    ASSERT NOT public.vin_is_word(v), v || ' should be kept';
  END LOOP;
  ASSERT NOT public.vin_is_word(NULL), 'null is not a word';
END $$;

INSERT INTO vehicles(make, vin) VALUES ('new', 'ROADART'), ('blank', NULL), ('real', '194677S100001'), ('gets_real', NULL);
UPDATE vehicles SET vin = 'SEEMS' WHERE make = 'blank';
UPDATE vehicles SET vin = 'HTTPS' WHERE make = 'real';
UPDATE vehicles SET vin = '194677S100002' WHERE make = 'gets_real';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM vehicles) = 4, 'every row lands';
  ASSERT (SELECT vin FROM vehicles WHERE make = 'new') IS NULL, 'insert of a word lands blank';
  ASSERT (SELECT vin FROM vehicles WHERE make = 'blank') IS NULL, 'a blank is not filled with a word';
  ASSERT (SELECT vin FROM vehicles WHERE make = 'real') = '194677S100001', 'a real serial is kept over a word';
  ASSERT (SELECT vin FROM vehicles WHERE make = 'gets_real') = '194677S100002', 'a real serial still fills a blank';
  ASSERT (SELECT array_agg(blocked_vin ORDER BY id) FROM vin_revert_guard_log WHERE kind = 'not_a_serial')
         = ARRAY['ROADART','SEEMS','HTTPS'], 'each refusal is logged once';
END $$;
SET app.vin_revert_ok = 'on';
UPDATE vehicles SET vin = 'SEEMS' WHERE make = 'blank';
RESET app.vin_revert_ok;
DO $$ BEGIN ASSERT (SELECT vin FROM vehicles WHERE make = 'blank') = 'SEEMS', 'a sanctioned restore passes'; END $$;
UPDATE vehicles SET vin = 'WASVERY' WHERE make = 'blank';
DO $$ BEGIN ASSERT (SELECT vin FROM vehicles WHERE make = 'blank') IS NULL, 'a word does not survive as the kept value'; END $$;
SET app.vin_revert_ok = 'on';
INSERT INTO vehicles(make, vin) VALUES ('padded', '0000138570F131004');
RESET app.vin_revert_ok;
UPDATE vehicles SET vin = '0000138570F131004' WHERE make = 'padded';
DO $$ BEGIN ASSERT (SELECT vin FROM vehicles WHERE make = 'padded') = '0000138570F131004', 'repeating a stored padded value does not blank it'; END $$;
UPDATE vehicles SET vin = '138570F131004' WHERE make = 'padded';
UPDATE vehicles SET vin = '0000138570F131004' WHERE make = 'padded';
DO $$ BEGIN ASSERT (SELECT vin FROM vehicles WHERE make = 'padded') = '138570F131004', 'the corrected serial is kept over its padded form'; END $$;
\echo ok
