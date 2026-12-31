-- correct_vehicle_vin reads a printed letter O as zero in a 17-character VIN, and nowhere else.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_(refinement|fold)_' THEN RAISE EXCEPTION 'run in a disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, vin text, make text, status text);
CREATE TABLE public.superseded_rows(source_table text, row_id uuid, row_data jsonb, asserted_by text, source jsonb, reason text);
CREATE TABLE public.canonical_makes(canonical_name text, display_name text);
CREATE FUNCTION public.normalize_make(t text) RETURNS text LANGUAGE sql IMMUTABLE AS 'SELECT t';
\i supabase/migrations/20261223190000_correct_vehicle_vin_printed_letter_o.sql
SET statement_timeout = '30s';
INSERT INTO vehicles VALUES
 ('00000000-0000-0000-0000-000000000001','WPOZZZ96ZRS815244','Porsche','active'),
 ('00000000-0000-0000-0000-000000000002','WPOZZZ95ZHS900110','Porsche','active'),
 ('00000000-0000-0000-0000-000000000003','WP0ZZZ95ZHS900110','Porsche',NULL),
 ('00000000-0000-0000-0000-000000000004','AO1234','Alfa','active');
CREATE FUNCTION pg_temp.fix(n int, was text, v text, cited text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  RETURN public.correct_vehicle_vin(('00000000-0000-0000-0000-00000000000'||n)::uuid, was, v,
    jsonb_build_object('type','test','ref','t','chassis_text',cited), 'printed letter O read as zero')->>'status';
EXCEPTION WHEN raise_exception THEN RETURN 'refused';
END $$;
CREATE TEMP TABLE got AS SELECT
  pg_temp.fix(1,'WPOZZZ96ZRS815244','WP0ZZZ96ZRS815245','Chassis no. WPOZZZ96ZRS815244') other_number,
  pg_temp.fix(1,'WPOZZZ96ZRS815244','WP0ZZZ96ZRS815244','Chassis no. WPOZZZ96ZRS815244') fixed,
  pg_temp.fix(2,'WPOZZZ95ZHS900110','WP0ZZZ95ZHS900110','WPOZZZ95ZHS900110') held,
  pg_temp.fix(4,'AO1234','A01234','AO1234') short_number;
DO $$ BEGIN
  IF (SELECT got::text FROM got) <> '(refused,corrected,held_by,refused)' THEN RAISE EXCEPTION 'got %', (SELECT got::text FROM got); END IF;
  IF (SELECT string_agg(coalesce(vin,'-'),' ' ORDER BY id) FROM vehicles) <> 'WP0ZZZ96ZRS815244 WPOZZZ95ZHS900110 WP0ZZZ95ZHS900110 AO1234' THEN RAISE EXCEPTION 'vins %', (SELECT string_agg(vin,' ' ORDER BY id) FROM vehicles); END IF;
  IF (SELECT row_data->>'value' FROM superseded_rows) <> 'WPOZZZ96ZRS815244' THEN RAISE EXCEPTION 'the printed value was not kept'; END IF;
  IF has_function_privilege('anon','public.correct_vehicle_vin(uuid,text,text,jsonb,text)','execute') THEN RAISE EXCEPTION 'anon can run it'; END IF;
END $$;
\i supabase/migrations/20261223190000_correct_vehicle_vin_printed_letter_o.sql
SELECT 'ok' AS correct_vehicle_vin_printed_letter_o;
