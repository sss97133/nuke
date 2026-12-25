-- Contract: how to reach a place in v_island_place (20261225100100). Run in a fresh database.
-- Every phone number here is invented.
\set ON_ERROR_STOP on
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
-- as on Supabase: these roles get everything on a new view, and a view they could write through is refused
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
\ir ../migrations/20261014214500_view_write_guard.sql
-- columns public.v_island_place reads
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, phone text, address text, city text, website text, source_url text,
  latitude numeric, longitude numeric, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT '2026-07-04');
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, subcategory text, website text, instagram text, lead_image text);

-- places the two migrations name: a hotel with its two bars, a hotel, then one per kind of phone check
INSERT INTO public.organizations (id, business_name, phone, address, city, website, latitude, longitude, metadata) VALUES
  ('eaade889-c81f-4113-a83d-df79c867ed71', 'HOTEL', '05 90 27 01 01', 'Baie de St Jean, St Jean', 'St Jean', NULL, 17.9, -62.83, '{}'),
  ('851e1948-3298-437c-b06d-de84b617ff86', 'BAR ONE', '05 90 27 01 02', 'Hotel, 97133', 'Gustavia', NULL, NULL, NULL, '{}'),
  ('89795e31-947c-4221-8345-539d34e29cf8', 'BAR TWO', NULL, NULL, 'Gustavia', NULL, NULL, NULL, '{}'),
  ('0358df78-bfd9-4f9e-9475-c795a484c89e', 'OLD NAME', NULL, 'Flamands', 'Flamands', NULL, 17.9, -62.85, '{}'),
  ('c290d572-96bb-412a-8285-77f065e70367', 'FIRST NUMBER', '06 91 00 01 03', NULL, 'Gustavia', 'https://first.test', 17.9, -62.85,
   '{"description": "The best!", "description_source": "https://first.test/about", "description_at": "2026-07-03T00:00:59+00:00"}'),
  ('6da5bad4-5459-48f7-a7c3-eead7703f381', 'SECOND NUMBER', '06 91 00 01 04 / 05 90 70 01 05', NULL, 'Gustavia', 'https://second.test', 17.9, -62.85, '{}'),
  ('bffbd280-7a54-4fed-a83c-68fd628e555d', 'NEITHER NUMBER', '05 90 27 01 06', NULL, 'Gustavia', 'https://neither.test', 17.9, -62.85, '{}'),
  ('480ee528-015d-4185-ab87-ba8f9a46cc05', 'DIRECTORY NUMBER', '05 90 27 01 07', NULL, 'Gustavia', NULL, 17.9, -62.85, '{}'),
  ('1c44cb21-1f75-48b3-94d5-660e2ca3ea40', 'ADDRESS LEFT', '05 90 27 01 08', 'Rue Quittée', 'Gustavia', NULL, 17.9, -62.85, '{}');
UPDATE public.organizations SET source_url = 'https://directory.test/list' WHERE business_name = 'DIRECTORY NUMBER';
INSERT INTO public.concierge_supply_stbarth (org_id, name, city, subcategory, website)
SELECT id, business_name, city, 'restaurants', website FROM public.organizations
 WHERE business_name LIKE '% NUMBER' OR business_name IN ('OLD NAME', 'ADDRESS LEFT');

\ir ../migrations/20261224235317_island_place_directory.sql
CREATE TABLE public.old_columns AS
SELECT attnum, attname::text, atttypid::regtype::text AS type FROM pg_attribute WHERE attrelid = 'public.v_island_place'::regclass AND attnum > 0;
\ir ../migrations/20261225100100_island_place_contacts.sql

BEGIN;
CREATE FUNCTION pg_temp.place(n int, phone text, address text, city text DEFAULT 'Gustavia') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.organizations (id, business_name, phone, address, city, latitude, longitude, metadata)
  VALUES (('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'PLACE ' || n, phone, address, city, 17.9, -62.85,
          '{"scraped_at": "2026-01-30T14:03:17.827Z"}');
  INSERT INTO public.concierge_supply_stbarth (org_id, name, city, subcategory)
  VALUES (('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'PLACE ' || n, city, 'vetements-et-accessoires');
$$;
CREATE FUNCTION pg_temp.vouch(n text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.place_phone_check SELECT id, phone, 1, 'https://place.test', '2026-12-25' FROM public.organizations WHERE business_name = n;
$$;
CREATE FUNCTION pg_temp.shown(n text) RETURNS public.v_island_place LANGUAGE sql AS $$ SELECT * FROM public.v_island_place WHERE name = n $$;
CREATE FUNCTION pg_temp.phone(n int) RETURNS text LANGUAGE sql AS $$ SELECT (pg_temp.shown('PLACE ' || n)).phone $$;
CREATE FUNCTION pg_temp.address(n int) RETURNS text LANGUAGE sql AS $$ SELECT (pg_temp.shown('PLACE ' || n)).address $$;

DO $$
DECLARE r public.v_island_place;
BEGIN
  -- builds already on phones read the first 11 columns
  ASSERT NOT EXISTS (
    SELECT FROM public.old_columns o LEFT JOIN pg_attribute a
      ON a.attrelid = 'public.v_island_place'::regclass AND a.attnum = o.attnum AND a.attname = o.attname AND a.atttypid::regtype::text = o.type
     WHERE a.attnum IS NULL), 'an existing column moved, changed type or lost its name';
  ASSERT (SELECT array_agg(attname::text || ' ' || atttypid::regtype ORDER BY attnum) FROM pg_attribute
           WHERE attrelid = 'public.v_island_place'::regclass AND attnum > 11)
         = ARRAY['phone text', 'address text', 'about text', 'contact_read_on date'], 'the new columns';

  -- phone: a checked landline in E.164, whichever way it was typed
  PERFORM pg_temp.place(1, '05 90 27 00 01', 'Rue du Test, Gustavia'), pg_temp.place(2, '+590 590 27 00 02', NULL);
  PERFORM pg_temp.vouch('PLACE 1'), pg_temp.vouch('PLACE 2');
  ASSERT pg_temp.phone(1) = '+590590270001' AND pg_temp.phone(2) = '+590590270002', 'landline';
  -- not shown: a mainland number, a mobile, an 87 number, half a number, another island's landline
  PERFORM pg_temp.place(3, '+33 1 99 00 00 03', NULL), pg_temp.place(4, '06 91 00 00 04', NULL),
          pg_temp.place(5, '05 90 87 00 00', NULL), pg_temp.place(6, '05 90 27', NULL), pg_temp.place(9, '05 90 70 00 09', NULL);
  ASSERT num_nulls(pg_temp.phone(3), pg_temp.phone(4), pg_temp.phone(5), pg_temp.phone(6), pg_temp.phone(9)) = 5,
         'a number nobody vouches for is shown';
  -- a page doesn't make a mainland number or half a number an island line
  PERFORM pg_temp.vouch('PLACE 3'), pg_temp.vouch('PLACE 6');
  ASSERT num_nulls(pg_temp.phone(3), pg_temp.phone(6)) = 2, 'a number that is not an island line is shown';
  -- a mobile or an 87 number its own page prints is shown
  PERFORM pg_temp.vouch('PLACE 4'), pg_temp.vouch('PLACE 5');
  ASSERT pg_temp.phone(4) = '+590691000004' AND pg_temp.phone(5) = '+590590870000', 'checked number';
  -- one number for two places is nobody's, whether one of them is checked or both
  PERFORM pg_temp.place(7, '05 90 27 00 07', NULL), pg_temp.place(8, '0590.27.00.07 / 05 90 27 00 08', NULL);
  PERFORM pg_temp.vouch('PLACE 7');
  ASSERT pg_temp.phone(7) IS NULL, 'a number an unchecked place holds too is shown';
  PERFORM pg_temp.vouch('PLACE 8');
  ASSERT num_nulls(pg_temp.phone(7), pg_temp.phone(8)) = 2, 'a shared number is shown';
  -- a corrected number is judged again
  UPDATE public.organizations SET phone = '06 91 00 00 09' WHERE business_name = 'PLACE 4';
  ASSERT pg_temp.phone(4) IS NULL, 'a check outlived the number it judged';

  -- the checks the migration lands, each with its page, and what they show
  ASSERT (SELECT array_agg(own_no || ' ' || split_part(source_url, '/', 3) ORDER BY source_url) FROM island.place_phone_check WHERE org_id::text NOT LIKE '0000%')
         = '{1 directory.test,1 first.test,0 neither.test,2 second.test,1 www.access.sb}', 'checks landed for places named in the migration';
  r := pg_temp.shown('FIRST NUMBER');
  ASSERT r.phone = '+590691000103' AND r.contact_read_on = '2026-12-25', 'own site prints the first number';
  ASSERT (pg_temp.shown('SECOND NUMBER')).phone = '+590590700105', 'own site prints the second number';
  r := pg_temp.shown('NEITHER NUMBER');
  ASSERT r.phone IS NULL AND r.contact_read_on IS NULL, 'own site prints another number';
  ASSERT (pg_temp.shown('DIRECTORY NUMBER')).phone = '+590590270107', 'the directory prints it';

  -- address
  PERFORM pg_temp.place(20, NULL, 'Carré d&#039;Or, rue du Test , Gustavia'), pg_temp.place(21, NULL, 'Rue du Test, B.P. 471, Gustavia'),
          pg_temp.place(22, NULL, 'B.P. 162, Gustavia', 'Flamands'), pg_temp.place(23, NULL, 'shop@place.test'),
          pg_temp.place(24, NULL, 'St-Jean', 'St Jean'), pg_temp.place(25, NULL, 'Grand Cul de sac', 'Grand Cul-de-Sac'),
          pg_temp.place(26, NULL, 'Rue du Test', NULL);
  ASSERT pg_temp.address(20) = 'Carré d''Or, rue du Test, Gustavia', 'address spelling';
  ASSERT pg_temp.address(21) = 'Rue du Test, Gustavia', 'post box kept in a street address';
  ASSERT num_nulls(pg_temp.address(22), pg_temp.address(23), pg_temp.address(24), pg_temp.address(25)) = 4,
         'a post box, an e-mail or the bare area is shown as an address';
  ASSERT pg_temp.address(26) = 'Rue du Test', 'a place without an area lost its address';
  PERFORM pg_temp.vouch('BAR ONE');
  r := pg_temp.shown('Sand Bar at Eden Rock');
  ASSERT r.address = 'Baie de St Jean, St Jean' AND r.phone = '+590590270102', 'a bar is at its hotel''s address, with its own number';

  -- the day it was read: the check, else the directory, else the day the row came in
  ASSERT (pg_temp.shown('PLACE 5')).contact_read_on = '2026-12-25', 'day of the check';
  ASSERT (pg_temp.shown('PLACE 20')).contact_read_on = '2026-01-30', 'day of the directory';
  ASSERT (pg_temp.shown('Eden Rock')).contact_read_on = '2026-07-04', 'day the row came in';
  ASSERT (pg_temp.shown('PLACE 3')).contact_read_on IS NULL, 'a date with nothing to date';

  -- about: our line, never the page's own words; no source page, no line
  ASSERT (pg_temp.shown('FIRST NUMBER')).about LIKE 'Grocery with meat%', 'about';
  ASSERT (SELECT source_url || ' ' || read_on FROM island.place_about WHERE org_id = 'c290d572-96bb-412a-8285-77f065e70367')
         = 'https://first.test/about 2026-07-03', 'where the line comes from';
  ASSERT (pg_temp.shown('SECOND NUMBER')).about IS NULL, 'a line without a source';
  BEGIN
    INSERT INTO island.place_about SELECT id, repeat('a', 201), 'https://place.test', '2026-07-03' FROM public.organizations WHERE business_name = 'PLACE 1';
    RAISE EXCEPTION 'a line longer than 200 characters landed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

-- the file lands whole or not at all: stopped before its last line, the view would answer every phone "permission denied"
DO $$ BEGIN
  ASSERT (SELECT count(DISTINCT xmin::text) = 1 FROM pg_class
           WHERE oid IN ('island.place_phone_check'::regclass, 'island.place_about'::regclass, 'public.v_island_place'::regclass)), 'the migration is not one transaction';
END $$;

-- no page, no number, whatever its first digits
DO $$ BEGIN
  PERFORM pg_temp.place(30, '05 90 27 00 30', NULL);
  ASSERT pg_temp.phone(30) IS NULL, 'a landline nobody checked is shown';
END $$;

-- typed another way, a hidden number stays hidden
DO $$ BEGIN
  UPDATE public.organizations SET phone = '0590.27.01.06' WHERE business_name = 'NEITHER NUMBER';
  ASSERT (pg_temp.shown('NEITHER NUMBER')).phone IS NULL, 'a hidden number came back';
END $$;

-- one badly written day doesn't take the list down
DO $$ BEGIN
  PERFORM pg_temp.place(31, NULL, 'Rue du Test');
  UPDATE public.organizations SET metadata = '{"scraped_at": "unknown"}' WHERE business_name = 'PLACE 31';
  ASSERT (pg_temp.shown('PLACE 31')).contact_read_on = '2026-07-04', 'day the row came in, for a day nobody can read';
END $$;

-- an address the place has left stays hidden, whatever happens to its number, until organizations holds another
DO $$ BEGIN
  ASSERT (pg_temp.shown('ADDRESS LEFT')).address IS NULL, 'an address the place has left is shown';
  ASSERT (pg_temp.shown('ADDRESS LEFT')).phone = '+590590270108', 'its number went with the address';
  UPDATE public.organizations SET phone = '05 90 27 01 09' WHERE business_name = 'ADDRESS LEFT';
  ASSERT (pg_temp.shown('ADDRESS LEFT')).address IS NULL, 'a new number brought the old address back';
  UPDATE public.organizations SET address = 'Rue du Test' WHERE business_name = 'ADDRESS LEFT';
  ASSERT (pg_temp.shown('ADDRESS LEFT')).address = 'Rue du Test', 'a corrected address stays hidden';
END $$;

-- a phone reads the view, not the tables behind it, and writes nothing
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    ASSERT has_table_privilege(t, 'public.v_island_place', 'SELECT') AND NOT has_table_privilege(t, 'public.v_island_place', 'INSERT, UPDATE, DELETE'), t;
    ASSERT NOT has_table_privilege(t, 'island.place_phone_check', 'SELECT') AND NOT has_table_privilege(t, 'island.place_about', 'SELECT'), t;
  END LOOP;
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(phone) FROM public.v_island_place) > 0, 'anon reads no phone'; END $$;
ROLLBACK;
