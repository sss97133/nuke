-- Contract: the practical places of St Barth in v_island_service (20261230181500, corrected by 20261230203000 and
-- 20261230213000). Run in a fresh database.
-- Every number, person and address here is invented; the ids of the first rows are some that the migration names.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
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

-- the columns v_island_place and v_island_service read
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, phone text, address text, city text, website text, source_url text,
  latitude numeric, longitude numeric, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT '2026-07-04');
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, subcategory text, website text, instagram text, lead_image text);
CREATE TYPE public.user_observation_kind AS ENUM ('availability', 'note');
CREATE TABLE public.user_observations (id bigint GENERATED ALWAYS AS IDENTITY, kind public.user_observation_kind, is_superseded boolean, structured_data jsonb);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0),
  said_done_in text, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));

CREATE FUNCTION public.directory(id text, slug text, name text, phone text, address text, city text, website text DEFAULT NULL, grade text DEFAULT 'address')
RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.organizations (id, business_name, phone, address, city, website, latitude, longitude, metadata)
  VALUES (id::uuid, name, phone, address, city, website, 17.9, -62.85,
          jsonb_build_object('project', 'lofficiel-concierge', 'subcategory_slug', slug, 'geocode', jsonb_build_object('precision', grade)));
$$;
DO $$ BEGIN
  -- a doctor: the landline of the practice first, their own mobile second
  PERFORM public.directory('f02bb73f-129a-4b0c-8522-b22a10a8efe9', 'medecins', 'DE LESSAI Anne-Rose', '05 90 00 02 01 / 06 90 00 02 01', 'Rue du Test, St Jean', 'St Jean');
  -- three dentists on one line, typed three ways, and one on another line
  PERFORM public.directory('59405877-c36d-4cfc-9ced-216728576934', 'dentistes', 'CARIE Zoé', '05 90 00 02 02', 'Rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('8ce7797f-3470-4194-bc80-b2932478d874', 'dentistes', 'BRIDGE Alma', '0590.00.02.02', 'Rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('006e5aa7-9aef-45ec-a86f-fe88c804dd66', 'dentistes', 'AGRAFE Luc', '+590 590 00 02 02', 'Rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('843cf53c-de2a-4b34-96e5-fba3a309ce5f', 'dentistes', 'MOLAIRE Ode', '05 90 00 02 03', 'Rue du Test, Gustavia', 'Gustavia');
  -- a chef under a first name, whose own page prints this mobile
  PERFORM public.directory('453b38de-5f6b-4b4d-bf63-28e5f53b61b4', 'chefs-prives', 'CHEZ ZOE', '06 90 00 02 04', 'Maison Test, Flamands', 'Flamands', 'https://zoe.test');
  -- a trade name with its own mobile, and a trade name made from its owner's first name, with that name behind it
  PERFORM public.directory('46e143ef-0ca7-41e4-8140-85d8cdded5a2', 'transports', 'DRIVERS', '06 90 00 02 05', 'Maison Test, Colombier', 'Colombier', 'https://drivers.test');
  PERFORM public.directory('53eef7e9-e443-484e-993e-95723dfd69f9', 'massages', 'BRAND - TEST Eve', '05 90 00 02 06 / 06 91 00 02 06', 'Chez Eve, Lurin', 'Lurin', 'https://massage.test');
  -- a chef with a website and nothing else, an agency at an address it borrows, a bank known by its initials, two kinds of police
  PERFORM public.directory('c6de2958-e229-41db-8888-5d1f55006a7b', 'chefs-prives', 'TEST Ivo - CHEF', '06 90 00 02 40', NULL, 'St Jean', 'https://ivo.test');
  PERFORM public.directory('59a1b057-561b-42dc-b1d0-ff66c5d6d466', 'scooters', 'SCOOTERS', '06 90 00 02 41', '65, rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('7ab2ad88-72e3-4528-aba2-95c747c3dd1e', 'banques', 'BANK', '05 90 00 02 42', 'Centre du Test, St Jean', 'St Jean');
  PERFORM public.directory('c776bc14-1596-42a5-9c7d-3087be6f6f56', 'police', 'NATIONAL', '05 90 00 02 43', 'Rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('c5d46311-1553-42c7-a623-fcf9ca9b4a03', 'police', 'TERRITORIAL', '05 90 00 02 44', 'Rue du Test, Gustavia', 'Gustavia');
  -- the airport: the desk that stands for the terminal, an agency there, and one whose number no page confirms
  PERFORM public.directory('f9743d81-9d70-4b76-b901-5f0b33168dd5', 'aeroport', 'WELCOME', '05 90 00 02 07', 'Aéroport du Test, St Jean', 'St Jean', 'https://welcome.test');
  PERFORM public.directory('e68b439f-d8e0-44c4-8f41-1d19000da88d', 'voitures', 'TEST CAR RENTAL', '05 90 00 02 08', 'Lorient', 'Lorient', 'https://cars.test', 'locality');
  PERFORM public.directory('0becf036-87d2-4cff-ab82-aa79e62f54dc', 'voitures', 'OTHER CARS', '05 90 00 02 09', 'Lorient', 'Lorient', 'https://other.test', 'locality');
  -- the line of the taxi stands, a private driver, a launderette under its old name, a pharmacy listed twice
  PERFORM public.directory('449c53fa-3978-4bc4-81c2-2d468bb776ff', 'taxis', 'STATION', '05 90 00 03 10', 'Gustavia', 'Gustavia');
  PERFORM public.directory('caa9734e-6b0e-4e97-a751-3b985628ca8a', 'taxis', 'CONDUIT Max', '06 90 00 02 11', 'Marigot', 'Marigot');
  PERFORM public.directory('ad8c473d-4fa9-42b0-b1f0-d8e2e1ef68ab', 'laveries', 'OLD NAME', NULL, '36, rue du Test, Gustavia', 'Gustavia');
  PERFORM public.directory('3474c6ab-4b31-492c-821b-249a31df73ff', 'pharmacies', 'PHARMACIE', '05 90 00 02 12', 'Centre du Test, St Jean', 'St Jean');
  PERFORM public.directory('7b550092-cfa2-48dd-9c29-afdcd58069f4', 'pharmacies', 'PHARMACIE BIS', '05 90 00 02 12', 'Centre du Test, St Jean', 'St Jean');
  -- the lists of v_island_place: the hotels and bars its own migration names, and two restaurants, one with a number judged there
  PERFORM public.directory('eaade889-c81f-4113-a83d-df79c867ed71', 'hotels', 'HOTEL', NULL, 'Rue du Test, St Jean', 'St Jean');
  PERFORM public.directory('851e1948-3298-437c-b06d-de84b617ff86', 'bars', 'BAR ONE', NULL, NULL, 'Gustavia');
  PERFORM public.directory('89795e31-947c-4221-8345-539d34e29cf8', 'bars', 'BAR TWO', NULL, NULL, 'Gustavia');
  PERFORM public.directory('0358df78-bfd9-4f9e-9475-c795a484c89e', 'hotels', 'OLD HOTEL', NULL, 'Flamands', 'Flamands');
  PERFORM public.directory('00000000-0000-4000-8000-000000000001', 'restaurants', 'TABLE', '05 90 00 02 13', 'Rue du Test, Gustavia', 'Gustavia', 'https://table.test');
  PERFORM public.directory('00000000-0000-4000-8000-000000000002', 'restaurants', 'TERRASSE', '05 90 00 02 14', 'Rue du Test, Gustavia', 'Gustavia');
END $$;
INSERT INTO public.concierge_supply_stbarth (org_id, name, city, subcategory, website)
SELECT id, business_name, city, 'restaurants', website FROM public.organizations WHERE metadata ->> 'subcategory_slug' = 'restaurants';

\ir ../migrations/20261224235317_island_place_directory.sql
\ir ../migrations/20261225100100_island_place_contacts.sql
INSERT INTO island.place_phone_check SELECT id, phone, 1, 'https://table.test', '2026-12-25' FROM public.organizations WHERE business_name = 'TABLE';
CREATE TABLE public.places_before AS SELECT * FROM public.v_island_place;
\ir ../migrations/20261230181500_island_practical_places.sql
DO $$ BEGIN
  ASSERT (SELECT count(DISTINCT xmin::text) = 1 FROM pg_class WHERE oid IN ('island.service_member'::regclass, 'island.service_point'::regclass, 'public.v_island_service'::regclass)),
         'the migration is not one transaction';
END $$;
\ir ../migrations/20261230203000_island_practical_places_sources.sql
\ir ../migrations/20261230213000_island_taxi_line_unsettled.sql

BEGIN;
CREATE FUNCTION pg_temp.id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-9000-' || lpad(n::text, 12, '0'))::uuid $$;
-- a business of the directory that shows, with its number judged on its own page
CREATE FUNCTION pg_temp.member(n int, name text, phone text, own_no int DEFAULT 1, by_person boolean DEFAULT false, own_mobile boolean DEFAULT false,
  address text DEFAULT 'Rue du Test, Gustavia', grade text DEFAULT 'address', place text DEFAULT 'point', city text DEFAULT 'Gustavia') RETURNS void LANGUAGE sql AS $$
  SELECT public.directory(pg_temp.id(n)::text, 'test', name, phone, address, city, NULL, grade);
  INSERT INTO island.service_member (org_id, label, by_person, own_mobile, place) VALUES (pg_temp.id(n), 'Test', by_person, own_mobile, place);
  INSERT INTO island.place_phone_check VALUES (pg_temp.id(n), phone, own_no, 'https://test.test', '2026-12-30');
$$;
CREATE FUNCTION pg_temp.shown(id text) RETURNS public.v_island_service LANGUAGE sql AS $$
  SELECT s FROM public.v_island_service s WHERE s.place_id IN (id, 'org:' || id) $$;
CREATE FUNCTION pg_temp.shown(n int) RETURNS public.v_island_service LANGUAGE sql AS $$ SELECT pg_temp.shown(pg_temp.id(n)::text) $$;

-- the app reads it like the other two lists: same names, same types
DO $$ BEGIN
  ASSERT (SELECT array_agg(attname::text || ' ' || format_type(atttypid, atttypmod) ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_service'::regclass AND attnum > 0)
       = '{place_id text,org_id uuid,kind text,label text,name text,area text,lat double precision,lon double precision,website text,phone text,address text,about text,contact_read_on date}',
         'the columns the app decodes';
  ASSERT NOT EXISTS (SELECT FROM pg_attribute a JOIN pg_attribute b ON b.attname = a.attname AND b.attrelid = 'public.v_island_place'::regclass
                      WHERE a.attrelid = 'public.v_island_service'::regclass AND a.attnum > 0 AND a.atttypid <> b.atttypid), 'a column has another type in v_island_place';
  ASSERT (SELECT bool_and(kind = 'service') FROM public.v_island_service), 'the app puts a request button on every other kind';
END $$;

-- the list of places is what it was
DO $$ BEGIN
  ASSERT (SELECT count(phone) = 1 AND count(*) > 4 FROM public.places_before), 'the test has no places to compare';
  ASSERT NOT EXISTS ((TABLE public.places_before EXCEPT TABLE public.v_island_place) UNION ALL (TABLE public.v_island_place EXCEPT TABLE public.places_before)),
         'v_island_place changed';
END $$;

-- a person's mobile stays hidden, whoever confirmed it
DO $$
DECLARE r public.v_island_service;
BEGIN
  r := pg_temp.shown('f02bb73f-129a-4b0c-8522-b22a10a8efe9');
  ASSERT r.name = 'Dr Anne-Rose De Lessai' AND r.phone = '+590590000201', 'a doctor and the landline of the practice';
  UPDATE island.place_phone_check SET own_no = 2 WHERE org_id = 'f02bb73f-129a-4b0c-8522-b22a10a8efe9';
  r := pg_temp.shown('f02bb73f-129a-4b0c-8522-b22a10a8efe9');
  ASSERT r.place_id IS NOT NULL AND r.phone IS NULL, 'the mobile of a doctor is shown';

  r := pg_temp.shown('453b38de-5f6b-4b4d-bf63-28e5f53b61b4');
  ASSERT r.name = 'CHEZ ZOE' AND r.website = 'https://zoe.test' AND r.phone IS NULL, 'the mobile of someone who trades under a first name is shown';
  ASSERT (SELECT own_no FROM island.place_phone_check WHERE org_id = r.org_id) = 1, 'the test needs a mobile that its page confirms';

  PERFORM pg_temp.member(1, 'SANS Rien', '06 90 00 02 21', by_person => true);
  ASSERT (pg_temp.shown(1)).name = 'Dr Rien Sans' AND (pg_temp.shown(1)).phone IS NULL, 'the mobile of a practitioner is shown';
  BEGIN
    UPDATE island.service_member SET own_mobile = true WHERE org_id = pg_temp.id(1);
    RAISE EXCEPTION 'a mobile was allowed next to a person''s name';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  ASSERT pg_temp.shown('caa9734e-6b0e-4e97-a751-3b985628ca8a') IS NULL, 'a private driver is listed';
  ASSERT (SELECT reason FROM island.service_left_out WHERE org_id = 'caa9734e-6b0e-4e97-a751-3b985628ca8a') = 'person', 'and nothing says why not';
END $$;

-- the mobile of a business shows when it says that it is its own, under the trade name alone
DO $$
DECLARE r public.v_island_service;
BEGIN
  ASSERT (pg_temp.shown('46e143ef-0ca7-41e4-8140-85d8cdded5a2')).phone = '+590690000205', 'own mobile';
  r := pg_temp.shown('53eef7e9-e443-484e-993e-95723dfd69f9');
  ASSERT r.website = 'https://massage.test' AND r.name !~* 'eve|test' AND r.phone IS NULL, 'the mobile or the name of someone who trades under a play on their first name is shown';
  ASSERT (SELECT own_no FROM island.place_phone_check WHERE org_id = r.org_id) = 2, 'the test needs a mobile that its page confirms';
  PERFORM pg_temp.member(17, 'TWO NUMBERS', '05 90 00 02 37 / 06 91 00 02 37', own_no => 2, own_mobile => true);
  ASSERT (pg_temp.shown(17)).phone = '+590691000237', 'the second number is the one';
  PERFORM pg_temp.member(2, 'MOBILE', '06 90 00 02 22');
  ASSERT (pg_temp.shown(2)).place_id IS NOT NULL AND (pg_temp.shown(2)).phone IS NULL, 'a mobile nobody called the business''s own is shown';
END $$;

-- no check, no row; a number no page confirms, no number; an island number or nothing
DO $$ BEGIN
  PERFORM pg_temp.member(3, 'ONE', '05 90 00 02 23'), pg_temp.member(4, 'MAINLAND', '+33 1 99 00 02 24'), pg_temp.member(5, 'HALF', '05 90 00'),
          pg_temp.member(6, 'FREE', '0800 00 02 26'), pg_temp.member(7, 'THREE', '+590 0590 00 02 27');
  ASSERT (pg_temp.shown(3)).phone = '+590590000223' AND (pg_temp.shown(7)).phone = '+590590000227', 'landline';
  ASSERT num_nulls((pg_temp.shown(4)).phone, (pg_temp.shown(5)).phone, (pg_temp.shown(6)).phone) = 3 AND (pg_temp.shown(4)).place_id IS NOT NULL, 'a number that is not an island line is shown';
  ASSERT (pg_temp.shown('0becf036-87d2-4cff-ab82-aa79e62f54dc')).website IS NOT NULL AND (pg_temp.shown('0becf036-87d2-4cff-ab82-aa79e62f54dc')).phone IS NULL, 'a number that no page confirms is shown';
  DELETE FROM island.place_phone_check WHERE org_id = pg_temp.id(3);
  ASSERT pg_temp.shown(3) IS NULL, 'a business nobody looked at is listed';
  -- an edit is judged again
  UPDATE public.organizations SET phone = '05 90 00 02 99' WHERE id = pg_temp.id(7);
  ASSERT (pg_temp.shown(7)).place_id IS NOT NULL AND (pg_temp.shown(7)).phone IS NULL, 'a check outlived the number it judged';
END $$;

-- one practice, one row
DO $$
DECLARE r public.v_island_service;
BEGIN
  r := pg_temp.shown('006e5aa7-9aef-45ec-a86f-fe88c804dd66');
  ASSERT r.name = 'Dr Luc Agrafe, Dr Alma Bridge, Dr Zoé Carie' AND r.phone = '+590590000202', 'three dentists on one line, by surname';
  ASSERT (SELECT count(*) FROM public.v_island_service WHERE label = 'Dentists') = 2, 'a practice is listed once, a dentist with another line stays apart';
  -- two shops can share a line and two practitioners can lack one: neither makes a practice
  PERFORM pg_temp.member(8, 'SHOP A', '05 90 00 02 28'), pg_temp.member(9, 'SHOP B', '05 90 00 02 28');
  PERFORM pg_temp.member(10, 'SEUL Un', '05 90 00 02 30', 0, true), pg_temp.member(11, 'SEUL Deux', '05 90 00 02 30', 0, true);
  ASSERT (SELECT count(*) FROM public.v_island_service WHERE org_id IN (pg_temp.id(8), pg_temp.id(9), pg_temp.id(10), pg_temp.id(11))) = 4, 'rows that are not one practice were joined';
  ASSERT (SELECT count(*) = count(DISTINCT place_id) FROM public.v_island_service), 'a place is listed twice';
END $$;

-- numbers no organization holds: dialled as they are, and one line for both taxi stands
DO $$
DECLARE r public.v_island_service; v text; n bigint; of_n bigint;
BEGIN
  ASSERT (SELECT string_agg(phone, ' ' ORDER BY phone) FROM public.v_island_service WHERE place_id LIKE 'service:%' AND label = 'Emergency') = '112 15 17 18 196', 'emergency numbers';
  ASSERT (SELECT bool_and(org_id IS NULL AND contact_read_on = '2026-12-30') FROM public.v_island_service WHERE label = 'Emergency'), 'nothing to do with an organization';
  FOREACH v IN ARRAY ARRAY['https://www.gov.uk/foreign-travel-advice', 'https://notgouv.fr/17', 'https://www.gouv.fr.test/17', 'http://www.sante.fr/17', 'https://test.test/www.sante.fr/17'] LOOP
    BEGIN
      UPDATE island.service_point SET source_url = v WHERE short_number = '17';
      RAISE EXCEPTION 'an emergency number rests on %', v;
    EXCEPTION WHEN check_violation THEN NULL;
    END;
  END LOOP;
  -- the tourist office prints another line than the directory: the stands keep their place, the number waits, and a count rings
  SELECT count_sql INTO STRICT v FROM public.done_checks WHERE key = 'sbh-practical-taxi-line';
  EXECUTE v INTO n, of_n;
  ASSERT (n, of_n) = (2, 2), 'nobody hears that the taxi line is open';
  r := pg_temp.shown('service:taxi-airport');
  ASSERT r.phone IS NULL AND r.address = 'Aéroport du Test, St Jean' AND r.area = 'Saint Jean' AND r.lat = 17.9 AND r.contact_read_on = '2026-12-30', 'the stand at the airport';
  r := pg_temp.shown('service:taxi-gustavia');
  ASSERT r.phone IS NULL AND r.area = 'Gustavia' AND r.lat = 17.8997, 'the stand at the ferry dock';
  ASSERT (SELECT count(*) = 2 AND bool_and(about ~ '^No confirmed number yet') FROM public.v_island_service WHERE label = 'Taxis'), 'two stands and nothing else, and they say why there is no number';
  -- once it is settled both show it, for as long as the directory holds that landline
  UPDATE island.place_phone_check SET own_no = 1 WHERE org_id = '449c53fa-3978-4bc4-81c2-2d468bb776ff';
  ASSERT (SELECT count(*) = 2 AND bool_and(phone = '+590590000310') FROM public.v_island_service WHERE label = 'Taxis'), 'one line for both stands';
  EXECUTE v INTO n, of_n;
  ASSERT (n, of_n) = (0, 2), 'a settled line still counts as open';
  UPDATE public.organizations SET phone = '05 90 00 03 99' WHERE business_name = 'STATION';
  ASSERT (SELECT count(*) = 2 AND count(phone) = 0 FROM public.v_island_service WHERE label = 'Taxis'), 'the stands kept a line that changed';
  UPDATE public.organizations SET phone = '06 90 00 02 98' WHERE business_name = 'STATION';
  UPDATE island.place_phone_check SET phone = '06 90 00 02 98' WHERE org_id = '449c53fa-3978-4bc4-81c2-2d468bb776ff';
  ASSERT (SELECT count(phone) = 0 FROM public.v_island_service WHERE label = 'Taxis'), 'a mobile stands for the taxi stands';
  ASSERT (pg_temp.shown('service:laundry-gustavia')).lat = 17.9 AND (pg_temp.shown('service:laundry-gustavia')).phone IS NULL, 'the launderette stands where the old one did';
  BEGIN
    INSERT INTO island.service_point (slug, label, name, short_number, source_url, read_on) VALUES ('long', 'Test', 'Long', '0590000299', 'https://test.test', '2026-12-30');
    RAISE EXCEPTION 'a long number was typed into service_point';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

-- where it is: its own point when the directory placed the address, the terminal for a desk there, nothing for those who come to you
DO $$
DECLARE r public.v_island_service;
BEGIN
  r := pg_temp.shown('e68b439f-d8e0-44c4-8f41-1d19000da88d');
  ASSERT (r.area, r.address, r.lat) = ('Saint Jean', 'Aéroport du Test, St Jean', 17.9), 'a desk in the terminal';
  r := pg_temp.shown('46e143ef-0ca7-41e4-8140-85d8cdded5a2');
  ASSERT num_nulls(r.area, r.address, r.lat, r.lon) = 4, 'the home of someone who comes to the guest is shown';
  PERFORM pg_temp.member(12, 'ROUGH', '05 90 00 02 32', address => 'Test d&#039;Or, B.P. 471, Gustavia', grade => 'locality'),
          pg_temp.member(13, 'WRONG POINT', '05 90 00 02 33', place => 'address'),
          pg_temp.member(14, 'BOX', '05 90 00 02 34', address => 'B.P. 162, Gustavia'), pg_temp.member(15, 'MAIL', '05 90 00 02 35', address => 'shop@place.test'),
          pg_temp.member(16, 'BARE', '05 90 00 02 36', address => 'Grand Cul de Sac', city => 'Grand Cul-de-Sac');
  r := pg_temp.shown(12);
  ASSERT r.address = 'Test d''Or, Gustavia' AND r.lat IS NULL AND r.lon IS NULL, 'an address without its post box, and no point for a rough one';
  ASSERT (pg_temp.shown(13)).address IS NOT NULL AND (pg_temp.shown(13)).lat IS NULL, 'a point known to be wrong is shown';
  ASSERT num_nulls((pg_temp.shown(14)).address, (pg_temp.shown(15)).address, (pg_temp.shown(16)).address) = 3, 'a post box, an e-mail or the bare area is shown as an address';
END $$;

-- a website that answers is not a business that trades, and a borrowed address is not a place to walk into
DO $$
DECLARE r public.v_island_service;
BEGIN
  ASSERT pg_temp.shown('c6de2958-e229-41db-8888-5d1f55006a7b') IS NULL, 'a chef nobody can confirm is listed';
  ASSERT (SELECT reason FROM island.service_left_out WHERE org_id = 'c6de2958-e229-41db-8888-5d1f55006a7b') = 'unconfirmed'
     AND NOT EXISTS (SELECT FROM island.place_phone_check WHERE org_id = 'c6de2958-e229-41db-8888-5d1f55006a7b'), 'left out, with its reason and without a check';
  r := pg_temp.shown('59a1b057-561b-42dc-b1d0-ff66c5d6d466');
  ASSERT r.area = 'Gustavia' AND r.phone = '+590690000241' AND num_nulls(r.address, r.lat, r.lon) = 3, 'a guest is sent to a borrowed address';
  ASSERT (pg_temp.shown('7ab2ad88-72e3-4528-aba2-95c747c3dd1e')).name = 'BRED Banque Populaire', 'initials alone, which the app writes as a word';
  ASSERT (SELECT count(*) = 2 AND bool_and(a.source_url ~ '^https://[a-z.-]+\.gouv\.fr/') FROM public.v_island_service s JOIN island.place_about a USING (org_id) WHERE s.label = 'Police'),
         'the line that says call 17 rests on another page';
END $$;

-- reported closed on the island, it goes; a report that was withdrawn changes nothing
DO $$ BEGIN
  INSERT INTO public.user_observations (kind, is_superseded, structured_data) VALUES
    ('availability', true, jsonb_build_object('org_id', '46e143ef-0ca7-41e4-8140-85d8cdded5a2', 'status', 'closed')),
    ('availability', NULL, jsonb_build_object('org_id', '53eef7e9-e443-484e-993e-95723dfd69f9', 'status', 'closed'));
  ASSERT (pg_temp.shown('46e143ef-0ca7-41e4-8140-85d8cdded5a2')).place_id IS NOT NULL AND pg_temp.shown('53eef7e9-e443-484e-993e-95723dfd69f9') IS NULL, 'closed businesses';
END $$;

-- what is left out says why
DO $$
DECLARE v text;
BEGIN
  ASSERT (SELECT same_as FROM island.service_left_out WHERE org_id = '7b550092-cfa2-48dd-9c29-afdcd58069f4') = '3474c6ab-4b31-492c-821b-249a31df73ff', 'which row stands for both';
  ASSERT NOT EXISTS (SELECT FROM island.service_left_out JOIN island.service_member USING (org_id)), 'shown and left out';
  FOREACH v IN ARRAY ARRAY['''duplicate'', NULL, NULL', '''person'', pg_temp.id(1), NULL', '''closed'', NULL, NULL', '''lazy'', NULL, NULL'] LOOP
    BEGIN
      EXECUTE format('INSERT INTO island.service_left_out (org_id, reason, same_as, source_url, judged_on) SELECT pg_temp.id(2), %s, DATE ''2026-12-30''', v);
      RAISE EXCEPTION 'left out without a reason that holds: %', v;
    EXCEPTION WHEN check_violation THEN NULL;
    END;
  END LOOP;
END $$;

-- the two counts that ring: a row of the directory nobody judged, and a number read too long ago
DO $$
DECLARE q text; n bigint; of_n bigint;
BEGIN
  SELECT count_sql INTO STRICT q FROM public.done_checks WHERE key = 'sbh-practical-places-judged';
  EXECUTE q INTO n, of_n;
  ASSERT n = 0 AND of_n > 0, format('%s of %s rows nobody judged', n, of_n);
  PERFORM public.directory(pg_temp.id(20)::text, 'taxis', 'NEW ONE', NULL, NULL, 'Gustavia');
  EXECUTE q INTO n, of_n;
  ASSERT n = 1, 'a new row of the directory went unnoticed';
  SELECT count_sql INTO STRICT q FROM public.done_checks WHERE key = 'sbh-practical-numbers-read-again';
  UPDATE island.place_phone_check SET read_on = current_date - 10;
  UPDATE island.service_point SET read_on = current_date - 10;
  EXECUTE q INTO n, of_n;
  ASSERT n = 0 AND of_n > 0, format('%s of %s numbers are old', n, of_n);
  UPDATE island.place_phone_check SET read_on = current_date - 200 WHERE org_id = 'e68b439f-d8e0-44c4-8f41-1d19000da88d';
  EXECUTE q INTO n, of_n;
  ASSERT n = 1, 'an old number went unnoticed';
END $$;

-- a phone reads the view, not the tables behind it, and writes nothing; every number it reads has its day
DO $$
DECLARE r text; t text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    ASSERT has_table_privilege(r, 'public.v_island_service', 'SELECT') AND NOT has_table_privilege(r, 'public.v_island_service', 'INSERT, UPDATE, DELETE, TRUNCATE'), r;
    FOREACH t IN ARRAY ARRAY['island.service_member', 'island.service_left_out', 'island.service_point'] LOOP
      ASSERT has_table_privilege(r, t, 'SELECT') = (r = 'service_role') AND NOT has_table_privilege(r, t, 'INSERT, UPDATE, DELETE, TRUNCATE'), r || ' on ' || t;
      ASSERT (SELECT relrowsecurity FROM pg_class WHERE oid = t::regclass), t || ' has no row security';
    END LOOP;
  END LOOP;
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(phone) > 5 AND count(*) FILTER (WHERE phone IS NOT NULL AND contact_read_on IS NULL) = 0 FROM public.v_island_service), 'anon reads no number, or one without its day';
END $$;
ROLLBACK;
