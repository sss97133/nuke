-- St Barth's practical places for the guest app: who to call, with a number that a second page printed this week.
--
-- WHY. The app's Search opens on "Practical" and had nothing to read. public.organizations holds the island's directory as it was on
-- 30 January 2026: 208 practical businesses and services, among them duplicates, 37 private taxi drivers, four businesses that have
-- closed, and numbers nobody had looked at since. Each was read again on 30 December 2026, on its own page or an official one.
--
-- WHAT.
--   island.service_member      the businesses that show, one row each: the heading, and what the directory gets wrong about them.
--   island.service_left_out    the others, each with the reason. Together they judge every practical row of the directory.
--   island.service_point       what no organization stands for: the emergency numbers, the taxi stands, a gas station, a vet, the launderettes.
--   island.place_phone_check   (exists) + one row per member: which number is the business's own, the page that prints it, the day.
--   island.place_about         (exists) + one line for the members that need one.
--   public.v_island_service    the list, with the column names and types of v_island_place and v_island_beach.
--
-- THE RULES, and where each one lives.
--   No check, no row: a member without a place_phone_check row is not listed. own_no 0 lists a business that a second page shows to
--   exist, without a number, because none agrees with the directory's.
--   An edit of organizations.phone hides the number until a new check judges it, as in v_island_place.
--   A mobile shows only where own_mobile says that the business itself prints it, and a CHECK refuses own_mobile beside a person's name.
--   Practitioners who share a landline are one row with all their names.
--   v_island_place keeps every row it has: no member is listed there, and neither that view nor its rule tables change.
-- This repository is public: numbers and people's names stay in organizations, and the file names a row by its id.
-- Contract: supabase/sql/test_island_practical_places.sql. Terms: docs/library/reference/dictionary/island-practical-places.md
-- UNDO: drop the view and the three service_ tables, then delete the place_phone_check and place_about rows of 2026-12-30 whose
-- organization v_island_place doesn't list, and the two done_checks rows.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.service_member (
  org_id     uuid PRIMARY KEY REFERENCES public.organizations (id),
  label      text NOT NULL CHECK (btrim(label) <> ''),
  name       text CHECK (btrim(name) <> ''),
  by_person  boolean NOT NULL DEFAULT false,
  own_mobile boolean NOT NULL DEFAULT false,
  place      text NOT NULL DEFAULT 'point' CHECK (place IN ('point', 'address', 'none')),
  at_org_id  uuid REFERENCES public.organizations (id),
  area       text CHECK (btrim(area) <> ''),
  address    text CHECK (btrim(address) <> ''),
  website    text CHECK (website ~ '^https?://[!-~]+$'),
  CONSTRAINT service_member_no_mobile_by_a_name CHECK (NOT (by_person AND own_mobile)),
  CONSTRAINT service_member_name_from_directory CHECK (NOT (by_person AND name IS NOT NULL)),
  CONSTRAINT service_member_stands_at_a_point CHECK (at_org_id IS NULL OR place = 'point')
);
CREATE INDEX service_member_at_org_id_idx ON island.service_member (at_org_id);
COMMENT ON TABLE island.service_member IS
  'The practical businesses of St Barth a guest sees in v_island_service, one row each. A NULL column means the directory has it right (organizations). Its number is judged in island.place_phone_check; without a row there it is not listed.';
COMMENT ON COLUMN island.service_member.label IS 'The heading in the app, in the word a guest looks for.';
COMMENT ON COLUMN island.service_member.by_person IS 'The directory lists a practitioner as "SURNAME Firstname". Shown as "Dr Firstname Surname", with a landline or no number at all.';
COMMENT ON COLUMN island.service_member.own_mobile IS 'True when the number the check picked is a mobile the business prints on its own page, under a trade name that is not a person''s.';
COMMENT ON COLUMN island.service_member.place IS 'How much of the directory''s place to show. address: its point is wrong or was never placed. none: they come to the guest, or the address is a post box, a home or one they have left.';
COMMENT ON COLUMN island.service_member.at_org_id IS 'Stands in another organization''s place and shows its point, area and address: the airport desks in the terminal, a spa in its hotel.';

CREATE TABLE island.service_left_out (
  org_id     uuid PRIMARY KEY REFERENCES public.organizations (id),
  reason     text NOT NULL CHECK (reason IN ('duplicate', 'closed', 'person', 'unconfirmed', 'covered', 'not_for_guests')),
  same_as    uuid REFERENCES public.organizations (id),
  source_url text CHECK (btrim(source_url) <> ''),
  judged_on  date NOT NULL,
  CONSTRAINT service_left_out_duplicate_of_what CHECK ((reason = 'duplicate') = (same_as IS NOT NULL)),
  CONSTRAINT service_left_out_closed_says_who CHECK (reason <> 'closed' OR source_url IS NOT NULL),
  CONSTRAINT service_left_out_not_of_itself CHECK (same_as <> org_id)
);
CREATE INDEX service_left_out_same_as_idx ON island.service_left_out (same_as);
COMMENT ON TABLE island.service_left_out IS
  'The practical rows of the directory a guest doesn''t see, and why. duplicate: same_as is the row that stands for both. closed: source_url says so. person: only a person''s own mobile, or a private driver. unconfirmed: no page read on judged_on shows that it still exists, or none agrees with its number and a guest has nothing else to go by. covered: a row of island.service_point stands for it. not_for_guests: an office no visitor needs, or a trade the magazine doesn''t list.';

CREATE TABLE island.service_point (
  slug         text PRIMARY KEY CHECK (slug ~ '^[a-z0-9-]+$'),
  label        text NOT NULL CHECK (btrim(label) <> ''),
  name         text NOT NULL CHECK (btrim(name) <> ''),
  short_number text CHECK (short_number ~ '^\d{2,4}$'),
  phone_org_id uuid REFERENCES public.organizations (id),
  at_org_id    uuid REFERENCES public.organizations (id),
  area         text CHECK (btrim(area) <> ''),
  address      text CHECK (btrim(address) <> ''),
  lat          float8,
  lon          float8,
  about        text CHECK (btrim(about) <> '' AND char_length(about) <= 200),
  source_url   text NOT NULL CHECK (source_url ~ '^https?://[!-~]+$'),
  read_on      date NOT NULL,
  CONSTRAINT service_point_one_number CHECK (num_nonnulls(short_number, phone_org_id) <= 1),
  CONSTRAINT service_point_whole_point CHECK (num_nulls(lat, lon) IN (0, 2) AND (lat IS NULL OR at_org_id IS NULL))
);
CREATE INDEX service_point_phone_org_id_idx ON island.service_point (phone_org_id);
CREATE INDEX service_point_at_org_id_idx ON island.service_point (at_org_id);
COMMENT ON TABLE island.service_point IS
  'Practical places of St Barth that no organization stands for: emergency numbers from an official page, the taxi stands, and shops the French company register lists as trading and the directory does not have. Read through v_island_service.';
COMMENT ON COLUMN island.service_point.short_number IS 'As it is dialled on the island. A longer number is never typed here: phone_org_id names the organization that holds it, and its check decides.';
COMMENT ON COLUMN island.service_point.lat IS 'Typed only when no organization stands there: the nearest place the directory has on the map, to about ten metres.';

INSERT INTO island.service_member (org_id, label, name, by_person, own_mobile, place, at_org_id, area, address, website)
SELECT o.id, v.label, v.name, v.by_person, v.own_mobile, v.place, v.at_org_id::uuid, v.area, v.address, v.website
  FROM (VALUES
  ('b04bfc47-1642-4433-a394-ce89ce8ff650', 'Emergency', 'Hospital Irénée de Bruyn', false, false, 'point', NULL, NULL, NULL, 'https://chsaintbarth.fr'),
  ('84082bfb-3a11-419a-9bd9-2370c19aa307', 'Emergency', 'Doctor on call', false, false, 'none', NULL, NULL, NULL, 'https://www.sante.fr/guadeloupe-conseils-et-numeros-utiles-en-cas-durgence'),
  ('c776bc14-1596-42a5-9c7d-3087be6f6f56', 'Police', 'Gendarmerie (national police)', false, false, 'point', NULL, NULL, NULL, NULL),
  ('c5d46311-1553-42c7-a623-fcf9ca9b4a03', 'Police', 'Territorial police', false, false, 'point', NULL, NULL, 'Rue du Roi Oscar II, Gustavia', NULL),
  ('f02bb73f-129a-4b0c-8522-b22a10a8efe9', 'Doctors', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('efcf855e-abd6-436a-b11e-a593bc0e7325', 'Doctors', 'Health centre (Maison de la Santé)', false, false, 'address', NULL, 'Saint Jean', 'Centre Elvina, 11, chemin des Sables, St Jean', 'https://www.saintbarth-tourisme.com/travel'),
  ('48c75c2b-d980-4f2f-98c3-91c75657919b', 'Doctors', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('59405877-c36d-4cfc-9ced-216728576934', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('8ce7797f-3470-4194-bc80-b2932478d874', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('006e5aa7-9aef-45ec-a86f-fe88c804dd66', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('bc041774-9645-44c1-ad2c-8066fb02187c', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('01e3c5a9-386d-4cad-bbdc-0890204da5e9', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('d15d0935-a238-4a5d-9a6d-6034b2c7720d', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('7b44b1ab-02a4-4dbd-9119-fb3b775e8cbe', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('44247c1d-d6b0-4150-8cc9-fe403250e421', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('843cf53c-de2a-4b34-96e5-fba3a309ce5f', 'Dentists', NULL, true, false, 'point', NULL, NULL, NULL, NULL),
  ('c3832443-3992-4644-9a7e-5defe9c25ac3', 'Dentists', NULL, true, false, 'none', NULL, NULL, NULL, NULL),
  ('2489ca79-eec7-41b7-90f4-bdccafc1347f', 'Pharmacies', 'Gustavia Pharmacy', false, false, 'point', NULL, NULL, NULL, 'https://www.pharmacie-gustavia-st-barth.com/'),
  ('3474c6ab-4b31-492c-821b-249a31df73ff', 'Pharmacies', 'Airport Pharmacy', false, false, 'point', NULL, NULL, 'Centre commercial la Savane, St Jean', NULL),
  ('8cfda1b1-43cb-4502-881e-2cd7b23f819c', 'Pharmacies', 'Island Pharmacy', false, false, 'point', NULL, NULL, NULL, NULL),
  ('6cac0551-6297-4423-9a7f-6cb608a64b70', 'Lab & scans', 'Medical laboratory (Inovie)', false, false, 'point', NULL, NULL, NULL, 'https://inovie.fr/laboratoires/inovie-biopole-antilles/'),
  ('b5718913-c7f6-4fc0-92c3-8e64c7b47cdf', 'Lab & scans', 'Medical imaging centre (CIMIN)', false, false, 'point', NULL, NULL, NULL, NULL),
  ('2c4eeb6b-f9dc-48d8-98ce-5406f1ad1ea8', 'Vets', 'SBH Véto', false, false, 'address', NULL, NULL, 'Centre commercial L''Ilot, Lorient', NULL),
  ('de1403a8-8aae-4b0c-ab6e-0a0af157f7ec', 'Vets', 'Vet clinic, Saint-Jean', false, false, 'point', NULL, NULL, NULL, NULL),
  ('46e143ef-0ca7-41e4-8140-85d8cdded5a2', 'Private drivers', 'St Barth Sensation', false, true, 'none', NULL, NULL, NULL, NULL),
  ('b30859c2-c996-4eca-8d32-21a5e544ddb2', 'Private drivers', 'St Barth Mobilité', false, false, 'none', NULL, NULL, NULL, NULL),
  ('01ad238f-570e-4e27-9679-2ce0bcb28e40', 'Car rental', 'Alamo and National', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('4339b74d-9cec-4186-b1d2-42c69fa1b2ee', 'Car rental', 'Avis', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('01526f3a-882e-4892-b042-4ca52cf03198', 'Car rental', 'Barth''Loc', false, false, 'point', NULL, NULL, NULL, NULL),
  ('3b30a42a-8ec3-4d65-9e50-90ee0de87c63', 'Car rental', 'Budget', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.budgetstbarth.com/'),
  ('8dc35cc7-c141-4a29-a4f6-2cf9527d99f7', 'Car rental', 'Cool Rental', false, false, 'none', NULL, 'Saint Jean', NULL, NULL),
  ('e68b439f-d8e0-44c4-8f41-1d19000da88d', 'Car rental', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('0becf036-87d2-4cff-ab82-aa79e62f54dc', 'Car rental', 'Hertz', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.hertzstbarth.com/'),
  ('1293b444-e1dd-44dc-9e8b-c934d55d02b7', 'Car rental', 'Béranger Rental', false, false, 'point', NULL, NULL, NULL, 'http://www.beranger-rental.com/index_en.html'),
  ('dc2f8a5c-ce71-44af-a587-72fff5aa5d88', 'Car rental', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('5c388f40-2226-4685-be82-aac4ec39cfdf', 'Car rental', NULL, false, true, 'address', NULL, NULL, 'Rue Samuel Fahlberg, Gustavia', NULL),
  ('5dca5a03-784c-43c3-b56f-ae28a3ca6e29', 'Car rental', NULL, false, true, 'none', NULL, NULL, NULL, NULL),
  ('6861aa6e-65c8-4693-9ff4-9de1e43a816e', 'Car rental', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.sixt.fr/location-voiture/saint-barthelemy/saint-barthelemy/saint-barthelemy-aeroport/'),
  ('baac89bf-d497-4bd7-8c3b-24ac6c5ed270', 'Car rental', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.thrifty.com/us/en/location/saintbarthelemy/saintbarthelemy/sbh'),
  ('506b1b2b-e00d-4e0d-b783-c50722776ac2', 'Car rental', 'Top Loc', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('6def2131-3fc0-42cf-b8e6-f242899cd1db', 'Car rental', 'Turbé Car Rental (Europcar)', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('678057a9-ba7c-4b7e-a37b-28f96dd39652', 'Car rental', NULL, false, true, 'point', NULL, NULL, NULL, NULL),
  ('8e1ad7a2-cec9-4c59-bea8-498d4dc53118', 'Car rental', 'Auto Deal St Barth', false, true, 'address', NULL, 'Gustavia', NULL, NULL),
  ('d56b6f95-1038-42cd-8109-fc673de2b69b', 'Car rental', NULL, false, true, 'none', NULL, 'Flamands', NULL, 'https://zenlocstbarth.com/'),
  ('b6a7aa28-af8e-4fff-ac76-4e52f107a119', 'Scooter rental', NULL, false, true, 'point', NULL, NULL, NULL, NULL),
  ('33201287-7a76-413d-a02f-2747401de435', 'Scooter rental', NULL, false, true, 'none', NULL, NULL, NULL, 'https://www.ezlocstbarth.com/'),
  ('59a1b057-561b-42dc-b1d0-ff66c5d6d466', 'Scooter rental', NULL, false, true, 'address', NULL, 'Gustavia', '65, rue de la Paix, Gustavia', 'https://ridinstbarth.com/'),
  ('9fa02af0-b444-442a-a8fa-6ef9622fa0a3', 'Flights', 'Airport office', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('15db396d-6a0f-4314-ae4e-c8caafea8455', 'Flights', 'St Barth Commuter', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('d6033f7c-a44c-44d6-9a88-9ce45ba4f1c7', 'Flights', 'St Barth Executive', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL),
  ('e9309843-c110-4da6-b2d1-1f644cb4d3bd', 'Flights', 'Winair', false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.winair.sx/'),
  ('76be7446-e657-46cb-a883-544b7934e539', 'Flights', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.flytradewind.com/destination/st-barths/'),
  ('82756c4e-bad0-4430-aff4-a939d129bcde', 'Flights', NULL, false, false, 'point', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, 'https://www.westindieshelicopters.com'),
  ('f9743d81-9d70-4b76-b901-5f0b33168dd5', 'Flights', 'St Barth R Way', false, false, 'point', NULL, NULL, NULL, NULL),
  ('be43af32-28c4-42c8-b876-04a8d09d4614', 'Ferries & port', 'Voyager ferry', false, false, 'point', NULL, NULL, NULL, NULL),
  ('898ba441-c53c-4ceb-8074-3c1e07017a78', 'Ferries & port', 'Great Bay Express ferry', false, false, 'point', NULL, NULL, NULL, NULL),
  ('361efee4-7d7b-44ab-91ca-3a4fdbc393d3', 'Ferries & port', 'Saint Barth Tours & Travel', false, false, 'address', NULL, 'Gustavia', 'Rue de la République, Gustavia', NULL),
  ('363d75d0-4397-42c1-8c17-c0ac96095f66', 'Ferries & port', 'Harbour office', false, false, 'point', NULL, NULL, 'Port de Gustavia', 'https://portdegustavia.fr/'),
  ('65072817-8f15-4018-b2c3-a13cd3afdb86', 'Banks & cash', 'Crédit Agricole', false, false, 'point', NULL, NULL, NULL, NULL),
  ('7ab2ad88-72e3-4528-aba2-95c747c3dd1e', 'Banks & cash', 'BRED', false, false, 'point', NULL, NULL, NULL, 'https://www.bred.fr/les-agences/9166'),
  ('3430ee3b-4a43-4b27-b223-d53d180bd19e', 'Banks & cash', 'BNP Paribas', false, false, 'point', NULL, NULL, NULL, NULL),
  ('18cf4db4-bd74-4a86-aa77-e5e8476b0dc1', 'Banks & cash', 'Caisse d''Épargne', false, false, 'point', NULL, NULL, NULL, NULL),
  ('f2e01d81-7231-4da0-8a22-5924a6c6720e', 'Banks & cash', 'LCL, Gustavia', false, false, 'address', NULL, NULL, NULL, NULL),
  ('21269174-524d-4830-9e4d-8db44eb29d97', 'Banks & cash', 'LCL, Saint-Jean', false, false, 'point', NULL, NULL, NULL, NULL),
  ('95002502-091c-451a-a466-ab7d5ac28324', 'Banks & cash', 'Godot & Fils', false, false, 'point', NULL, NULL, NULL, NULL),
  ('8db97c83-e97a-4362-a95b-2aec7e211c8c', 'Post & parcels', 'Post office (La Poste)', false, false, 'address', NULL, NULL, 'Rue Jeanne d''Arc, Gustavia', 'https://localiser.laposte.fr/guadeloupe/st-barthelemy/saint-barthelemy-971230'),
  ('8612ee46-ce88-48dd-b424-cac08335a47c', 'Post & parcels', 'GPX Logistique (UPS)', false, false, 'point', NULL, NULL, NULL, NULL),
  ('765942a4-1573-48aa-835b-6048988a906a', 'Post & parcels', 'FedEx station', false, false, 'point', NULL, NULL, NULL, 'https://local.fedex.com/en-gp/st-jean/sbha'),
  ('8d295c27-e1fc-460d-ae4c-ae905a018e86', 'Fuel', 'Gas station, airport', false, false, 'point', NULL, NULL, NULL, NULL),
  ('69eec682-a476-43ab-9937-103bf51b19ed', 'Private chefs', 'ChefsXO', false, true, 'none', NULL, NULL, NULL, NULL),
  ('b87ce661-aafb-4127-b09f-19a422be6fb7', 'Private chefs', 'Oui Chef St Barth', false, true, 'none', NULL, NULL, NULL, NULL),
  ('a47525b2-a157-4c30-b924-121a4831c817', 'Private chefs', 'Fabulous Feasts', false, true, 'none', NULL, NULL, NULL, NULL),
  ('453b38de-5f6b-4b4d-bf63-28e5f53b61b4', 'Private chefs', NULL, false, false, 'none', NULL, NULL, NULL, NULL),
  ('1cca266b-89db-465f-af67-78b684ce1a72', 'Private chefs', NULL, false, true, 'none', NULL, NULL, NULL, NULL),
  ('60273f76-c89a-4275-b803-f4d1a7a0719a', 'Private chefs', 'Villa Chef', false, true, 'none', NULL, NULL, NULL, NULL),
  ('df9292a5-0670-4b21-8673-f9acc57fabd9', 'Private chefs', 'Cibum', false, false, 'none', NULL, NULL, NULL, NULL),
  ('e41b91f5-1778-442b-9681-e421f3bd11c5', 'Private chefs', 'Bon Appétit', false, false, 'none', NULL, NULL, NULL, NULL),
  ('c6de2958-e229-41db-8888-5d1f55006a7b', 'Private chefs', 'Private Chef SBH', false, false, 'none', NULL, NULL, NULL, NULL),
  ('53eef7e9-e443-484e-993e-95723dfd69f9', 'Massage', 'Rich''Art Massage', false, true, 'none', NULL, NULL, NULL, NULL),
  ('0322c8bc-ca48-4254-b00e-86930b509db6', 'Massage', NULL, false, false, 'none', NULL, NULL, NULL, NULL),
  ('7d9692dd-1aa3-477b-a07e-a2dcb81a93db', 'Massage', 'Spa of the hotel Le Barthélemy', false, false, 'point', 'f8bcccc7-d452-40f4-b4aa-dc5b5c210704', NULL, NULL, NULL),
  ('226a0bfe-c98a-4207-ae33-89b0c6dfa4f2', 'Babysitters', NULL, false, false, 'none', NULL, NULL, NULL, NULL),
  ('5a59ddaa-56ac-471f-baa3-09c323f67327', 'Babysitters', 'Château de Sable', false, true, 'none', NULL, NULL, NULL, NULL),
  ('e35e1a40-de64-45be-a22e-29a3524c2fcf', 'Babysitters', 'VIP Kids Concierge', false, true, 'none', NULL, NULL, NULL, NULL),
  ('c8cc56c4-9d3e-4ffd-973c-9975ffeaf419', 'Babysitters', 'Halipop', false, false, 'none', NULL, NULL, NULL, NULL),
  ('3e72df79-bab4-42bf-810e-0072b748f479', 'Tourist office', 'Tourist office', false, false, 'point', NULL, NULL, NULL, 'https://www.saintbarth-tourisme.com/')
  ) v(org_id, label, name, by_person, own_mobile, place, at_org_id, area, address, website)
  JOIN public.organizations o ON o.id = v.org_id::uuid;

-- Which number is the business's own: the first or the second, 0 for neither. No page here: its own site, as the directory gives it.
-- recherche-entreprises.api.gouv.fr is the French company register: it lists the business as trading, and holds no numbers.
-- The last row is the taxi stands' line. A map entry prints it as the directory does; the tourist office's page prints a mobile prefix
-- before the same six digits.
INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on)
SELECT o.id, o.phone, v.own_no, coalesce(v.source_url, o.website), DATE '2026-12-30'
  FROM (VALUES
  ('b04bfc47-1642-4433-a394-ce89ce8ff650', 1, 'https://chsaintbarth.fr/?page_id=295'),
  ('84082bfb-3a11-419a-9bd9-2370c19aa307', 1, 'https://www.sante.fr/guadeloupe-conseils-et-numeros-utiles-en-cas-durgence'),
  ('c776bc14-1596-42a5-9c7d-3087be6f6f56', 1, 'https://lannuaire.service-public.gouv.fr/collectivites-d-outre-mer/saint-barthelemy/8b487414-673b-4103-9a2f-4dee57ef3845'),
  ('c5d46311-1553-42c7-a623-fcf9ca9b4a03', 1, 'https://www.saint-barths.com/en/places/information/police-territoriale'),
  ('f02bb73f-129a-4b0c-8522-b22a10a8efe9', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('efcf855e-abd6-436a-b11e-a593bc0e7325', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('48c75c2b-d980-4f2f-98c3-91c75657919b', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('59405877-c36d-4cfc-9ced-216728576934', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('8ce7797f-3470-4194-bc80-b2932478d874', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-extractions-des-donnees-en-libre-acces-des-professionnels-intervenant-dans-le-systeme-de-sante-rpps'),
  ('006e5aa7-9aef-45ec-a86f-fe88c804dd66', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-extractions-des-donnees-en-libre-acces-des-professionnels-intervenant-dans-le-systeme-de-sante-rpps'),
  ('bc041774-9645-44c1-ad2c-8066fb02187c', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('01e3c5a9-386d-4cad-bbdc-0890204da5e9', 1, NULL),
  ('d15d0935-a238-4a5d-9a6d-6034b2c7720d', 1, NULL),
  ('7b44b1ab-02a4-4dbd-9119-fb3b775e8cbe', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('44247c1d-d6b0-4150-8cc9-fe403250e421', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('843cf53c-de2a-4b34-96e5-fba3a309ce5f', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('c3832443-3992-4644-9a7e-5defe9c25ac3', 1, 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('2489ca79-eec7-41b7-90f4-bdccafc1347f', 1, 'https://www.pharmacie-gustavia-st-barth.com/'),
  ('3474c6ab-4b31-492c-821b-249a31df73ff', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('8cfda1b1-43cb-4502-881e-2cd7b23f819c', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('6cac0551-6297-4423-9a7f-6cb608a64b70', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('b5718913-c7f6-4fc0-92c3-8e64c7b47cdf', 1, 'https://www.cimin.fr'),
  ('2c4eeb6b-f9dc-48d8-98ce-5406f1ad1ea8', 0, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=75.00Z&code_postal=97133'),
  ('de1403a8-8aae-4b0c-ab6e-0a0af157f7ec', 1, 'https://alternativi.fr/annuaire/veterinaire/saint-barthelemy-97133'),
  ('46e143ef-0ca7-41e4-8140-85d8cdded5a2', 1, 'http://www.stbarthsensation.com'),
  ('b30859c2-c996-4eca-8d32-21a5e544ddb2', 0, 'https://stbarthmobilite.com/en/contact'),
  ('01ad238f-570e-4e27-9679-2ce0bcb28e40', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('4339b74d-9cec-4186-b1d2-42c69fa1b2ee', 1, 'https://www.avis-sbh.com/contact.html'),
  ('01526f3a-882e-4892-b042-4ca52cf03198', 1, 'https://www.barthloc.com'),
  ('3b30a42a-8ec3-4d65-9e50-90ee0de87c63', 1, 'https://www.budgetstbarth.com/'),
  ('8dc35cc7-c141-4a29-a4f6-2cf9527d99f7', 1, 'https://www.cool-rental.com/'),
  ('e68b439f-d8e0-44c4-8f41-1d19000da88d', 1, 'https://gumbs-car-rental.com/'),
  ('0becf036-87d2-4cff-ab82-aa79e62f54dc', 0, 'https://www.hertzstbarth.com/contact'),
  ('1293b444-e1dd-44dc-9e8b-c934d55d02b7', 0, 'http://www.beranger-rental.com/contact_en.html'),
  ('dc2f8a5c-ce71-44af-a587-72fff5aa5d88', 1, 'https://www.mauricecarrental.com/contact/'),
  ('5c388f40-2226-4685-be82-aac4ec39cfdf', 1, 'https://www.oscarstbarth.com/fr/contact'),
  ('5dca5a03-784c-43c3-b56f-ae28a3ca6e29', 1, 'https://www.platinumstbarth.com'),
  ('6861aa6e-65c8-4693-9ff4-9de1e43a816e', 1, 'https://www.saintbarth-tourisme.com/travel'),
  ('baac89bf-d497-4bd7-8c3b-24ac6c5ed270', 0, 'https://www.saintbarth-tourisme.com/travel'),
  ('506b1b2b-e00d-4e0d-b783-c50722776ac2', 1, 'https://www.toplocstbarth.com/EN/'),
  ('6def2131-3fc0-42cf-b8e6-f242899cd1db', 1, 'https://www.pbsauto.com/'),
  ('678057a9-ba7c-4b7e-a37b-28f96dd39652', 1, 'https://www.welcomesbh.com/en/'),
  ('8e1ad7a2-cec9-4c59-bea8-498d4dc53118', 1, 'https://autodealstbarth.com/contact/'),
  ('d56b6f95-1038-42cd-8109-fc673de2b69b', 1, 'https://zenlocstbarth.com/'),
  ('b6a7aa28-af8e-4fff-ac76-4e52f107a119', 1, 'https://www.neoride-stbarth.com'),
  ('33201287-7a76-413d-a02f-2747401de435', 1, 'https://www.ezlocstbarth.com/'),
  ('59a1b057-561b-42dc-b1d0-ff66c5d6d466', 1, 'https://ridinstbarth.com/'),
  ('9fa02af0-b444-442a-a8fa-6ef9622fa0a3', 1, 'https://www.businessairnews.com/hb_airportpage.html?recnum=6521'),
  ('15db396d-6a0f-4314-ae4e-c8caafea8455', 1, 'https://www.stbarthcommuter.com/en/'),
  ('d6033f7c-a44c-44d6-9a88-9ce45ba4f1c7', 1, 'https://www.stbarthexecutive.com'),
  ('e9309843-c110-4da6-b2d1-1f644cb4d3bd', 1, 'https://www.winair.sx/airport-offices'),
  ('76be7446-e657-46cb-a883-544b7934e539', 0, 'https://www.flytradewind.com/destination/st-barths/'),
  ('82756c4e-bad0-4430-aff4-a939d129bcde', 1, 'https://www.westindieshelicopters.com'),
  ('f9743d81-9d70-4b76-b901-5f0b33168dd5', 1, 'http://www.stbarthrway.com/EN/'),
  ('be43af32-28c4-42c8-b876-04a8d09d4614', 1, 'https://voy12.com/en/contact-us/'),
  ('898ba441-c53c-4ceb-8074-3c1e07017a78', 0, 'https://www.greatbayexpress.com'),
  ('361efee4-7d7b-44ab-91ca-3a4fdbc393d3', 0, 'https://www.sbhferry.com'),
  ('363d75d0-4397-42c1-8c17-c0ac96095f66', 1, 'https://portdegustavia.fr/port-plaisance-gustavia/contacts-port-plaisance'),
  ('65072817-8f15-4018-b2c3-a13cd3afdb86', 1, 'https://agences.credit-agricole.fr/plan/guadeloupe/gustavia/saint-barthelemy-5437.html'),
  ('7ab2ad88-72e3-4528-aba2-95c747c3dd1e', 0, 'https://www.bred.fr/les-agences/9166'),
  ('3430ee3b-4a43-4b27-b223-d53d180bd19e', 0, 'https://www.openstreetmap.org/node/13408441344'),
  ('18cf4db4-bd74-4a86-aa77-e5e8476b0dc1', 0, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=64.19Z&code_postal=97133'),
  ('f2e01d81-7231-4da0-8a22-5924a6c6720e', 0, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=64.19Z&code_postal=97133'),
  ('21269174-524d-4830-9e4d-8db44eb29d97', 0, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=64.19Z&code_postal=97133'),
  ('95002502-091c-451a-a466-ab7d5ac28324', 1, 'https://achat-or-st-barth.com/'),
  ('8db97c83-e97a-4362-a95b-2aec7e211c8c', 0, 'https://localiser.laposte.fr/guadeloupe/st-barthelemy/saint-barthelemy-971230'),
  ('8612ee46-ce88-48dd-b424-cac08335a47c', 1, 'https://www.gpxlogistique.com'),
  ('765942a4-1573-48aa-835b-6048988a906a', 0, 'https://local.fedex.com/en-gp/st-jean/sbha'),
  ('8d295c27-e1fc-460d-ae4c-ae905a018e86', 0, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=47.30Z&code_postal=97133'),
  ('69eec682-a476-43ab-9937-103bf51b19ed', 1, 'https://chefsxo.com/contact'),
  ('b87ce661-aafb-4127-b09f-19a422be6fb7', 1, 'https://www.ouichefstbarths.com/en'),
  ('a47525b2-a157-4c30-b924-121a4831c817', 2, 'https://fabulousfeasts.com/contact-st-barth'),
  ('453b38de-5f6b-4b4d-bf63-28e5f53b61b4', 1, NULL),
  ('1cca266b-89db-465f-af67-78b684ce1a72', 1, 'https://www.luxprivatechef.com'),
  ('60273f76-c89a-4275-b803-f4d1a7a0719a', 1, 'https://www.villachefstbarth.com/booking-private-chef-villa-st-barths/'),
  ('df9292a5-0670-4b21-8673-f9acc57fabd9', 0, 'http://www.cibumsbh.com'),
  ('e41b91f5-1778-442b-9681-e421f3bd11c5', 0, 'https://www.bonappetitsbh.com/en/contact'),
  ('c6de2958-e229-41db-8888-5d1f55006a7b', 0, 'https://privatechefsbh.wixsite.com/private-chef-sbh'),
  ('53eef7e9-e443-484e-993e-95723dfd69f9', 2, 'https://www.richartmassagestbarth.com'),
  ('0322c8bc-ca48-4254-b00e-86930b509db6', 1, NULL),
  ('7d9692dd-1aa3-477b-a07e-a2dcb81a93db', 1, 'https://lebarthelemyhotel.com/fr/bienetre-spa'),
  ('226a0bfe-c98a-4207-ae33-89b0c6dfa4f2', 1, NULL),
  ('5a59ddaa-56ac-471f-baa3-09c323f67327', 1, 'https://chateau-de-sable.com/en'),
  ('e35e1a40-de64-45be-a22e-29a3524c2fcf', 1, 'http://www.vipkidsconcierge.fr/en/vip-kids-service-st-barts/'),
  ('c8cc56c4-9d3e-4ffd-973c-9975ffeaf419', 0, 'https://www.stbartsbabysitting.com/'),
  ('3e72df79-bab4-42bf-810e-0072b748f479', 1, 'https://www.saintbarth-tourisme.com/stay'),
  ('449c53fa-3978-4bc4-81c2-2d468bb776ff', 1, 'https://www.openstreetmap.org/node/5583353921')
  ) v(org_id, own_no, source_url)
  JOIN public.organizations o ON o.id = v.org_id::uuid;

INSERT INTO island.place_about (org_id, about, source_url, read_on)
SELECT o.id, v.about, coalesce(v.source_url, o.website), DATE '2026-12-30'
  FROM (VALUES
  ('b04bfc47-1642-4433-a394-ce89ce8ff650', 'Call 15 before you come: they send help or tell you where to go.', 'https://chsaintbarth.fr/?page_id=295'),
  ('84082bfb-3a11-419a-9bd9-2370c19aa307', 'When doctors'' offices are closed: weekdays 14:00 to midnight, Saturday from 12:00, Sunday and holidays from 8:00. At other times, 15.', 'https://www.sante.fr/guadeloupe-conseils-et-numeros-utiles-en-cas-durgence'),
  ('c776bc14-1596-42a5-9c7d-3087be6f6f56', 'In an emergency, call 17.', 'https://www.gov.uk/foreign-travel-advice/st-martin-and-st-barthelemy/getting-help'),
  ('c5d46311-1553-42c7-a623-fcf9ca9b4a03', 'The island''s own police. In an emergency, call 17.', 'https://www.gov.uk/foreign-travel-advice/st-martin-and-st-barthelemy/getting-help'),
  ('f02bb73f-129a-4b0c-8522-b22a10a8efe9', 'General practitioner.', 'https://www.saintbarth-tourisme.com/travel'),
  ('48c75c2b-d980-4f2f-98c3-91c75657919b', 'Eye doctor.', 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('59405877-c36d-4cfc-9ced-216728576934', 'Dentists and an orthodontist, one practice.', 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('843cf53c-de2a-4b34-96e5-fba3a309ce5f', 'Stomatologist: mouth, teeth and jaw.', 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('c3832443-3992-4644-9a7e-5defe9c25ac3', 'By appointment. Ask for the address when you call.', 'https://www.data.gouv.fr/datasets/annuaire-sante-ameli'),
  ('6cac0551-6297-4423-9a7f-6cb608a64b70', 'Blood tests.', 'https://inovie.fr/laboratoires/inovie-biopole-antilles/'),
  ('b5718913-c7f6-4fc0-92c3-8e64c7b47cdf', 'X-rays, ultrasound and scans.', 'https://www.cimin.fr'),
  ('2c4eeb6b-f9dc-48d8-98ce-5406f1ad1ea8', 'No confirmed number yet.', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=75.00Z&code_postal=97133'),
  ('46e143ef-0ca7-41e4-8140-85d8cdded5a2', 'Airport transfers, group transfers and private drivers.', 'http://www.stbarthsensation.com'),
  ('b30859c2-c996-4eca-8d32-21a5e544ddb2', 'Private drivers and transfers.', 'https://stbarthmobilite.com/en/contact'),
  ('01526f3a-882e-4892-b042-4ca52cf03198', 'Cars and scooters.', 'https://www.barthloc.com'),
  ('1293b444-e1dd-44dc-9e8b-c934d55d02b7', 'Cars and scooters.', 'http://www.beranger-rental.com/index_en.html'),
  ('8e1ad7a2-cec9-4c59-bea8-498d4dc53118', 'Medium and long rentals.', 'https://autodealstbarth.com'),
  ('d56b6f95-1038-42cd-8109-fc673de2b69b', 'Cars, scooters and quads.', 'https://zenlocstbarth.com/'),
  ('b6a7aa28-af8e-4fff-ac76-4e52f107a119', 'Electric scooters and motorbikes.', 'https://www.neoride-stbarth.com'),
  ('15db396d-6a0f-4314-ae4e-c8caafea8455', 'Flights to Sint Maarten, Saint-Martin and Guadeloupe.', 'https://www.stbarthcommuter.com/en/'),
  ('d6033f7c-a44c-44d6-9a88-9ce45ba4f1c7', 'Private charters, scheduled flights between the islands and air ambulance.', 'https://www.stbarthexecutive.com'),
  ('76be7446-e657-46cb-a883-544b7934e539', 'Scheduled flights from San Juan and Antigua.', 'https://www.flytradewind.com/destination/st-barths/'),
  ('82756c4e-bad0-4430-aff4-a939d129bcde', 'Helicopter transfers and tours.', 'https://www.westindieshelicopters.com'),
  ('f9743d81-9d70-4b76-b901-5f0b33168dd5', 'Meet and greet at the airport, and luggage.', 'http://www.stbarthrway.com/EN/'),
  ('be43af32-28c4-42c8-b876-04a8d09d4614', 'Between Gustavia and Marigot, Saint-Martin.', 'https://voy12.com/en/'),
  ('898ba441-c53c-4ceb-8074-3c1e07017a78', 'Between Gustavia and Philipsburg, Sint Maarten.', 'https://www.greatbayexpress.com'),
  ('361efee4-7d7b-44ab-91ca-3a4fdbc393d3', 'Ferry tickets, at the ferry dock. The day''s departure times are on the site.', 'https://www.sbhferry.com'),
  ('363d75d0-4397-42c1-8c17-c0ac96095f66', 'Berths and moorings in Gustavia.', 'https://portdegustavia.fr/port-plaisance-gustavia/contacts-port-plaisance'),
  ('65072817-8f15-4018-b2c3-a13cd3afdb86', 'Has a cash machine.', 'https://agences.credit-agricole.fr/plan/guadeloupe/gustavia/saint-barthelemy-5437.html'),
  ('95002502-091c-451a-a466-ab7d5ac28324', 'Changes foreign currency. Buys and sells gold.', 'https://achat-or-st-barth.com/'),
  ('8db97c83-e97a-4362-a95b-2aec7e211c8c', 'Has a cash machine. This week''s hours are on its page.', 'https://localiser.laposte.fr/guadeloupe/st-barthelemy/saint-barthelemy-971230'),
  ('8612ee46-ce88-48dd-b424-cac08335a47c', 'Express parcels, through UPS.', 'https://www.gpxlogistique.com'),
  ('765942a4-1573-48aa-835b-6048988a906a', 'Its page has the number, the opening hours and the last pickup.', 'https://local.fedex.com/en-gp/st-jean/sbha'),
  ('8d295c27-e1fc-460d-ae4c-ae905a018e86', 'By the shops at the airport. One pump takes bank cards.', 'https://www.superyachtservicesguide.com/20/11221/fuel-station'),
  ('a47525b2-a157-4c30-b924-121a4831c817', 'Private chef and catering.', 'https://fabulousfeasts.com/contact-st-barth'),
  ('226a0bfe-c98a-4207-ae33-89b0c6dfa4f2', 'Babysitting.', NULL),
  ('5a59ddaa-56ac-471f-baa3-09c323f67327', 'Babysitting at your villa, hotel or yacht.', 'https://chateau-de-sable.com/en'),
  ('e35e1a40-de64-45be-a22e-29a3524c2fcf', 'Babysitting and activities for children.', 'http://www.vipkidsconcierge.fr/en/vip-kids-service-st-barts/'),
  ('c8cc56c4-9d3e-4ffd-973c-9975ffeaf419', 'Babysitting and children''s parties.', 'https://www.stbartsbabysitting.com/'),
  ('3e72df79-bab4-42bf-810e-0072b748f479', 'Also has a desk at the ferry terminal in Gustavia.', 'https://www.journaldesaintbarth.com/en/actualites/tourisme/le-cttsb-ouvre-son-point-daccueil-a-la-gare-maritime-202603121642.html')
  ) v(org_id, about, source_url)
  JOIN public.organizations o ON o.id = v.org_id::uuid;

COMMENT ON TABLE island.place_phone_check IS
  'Which number in organizations.phone (first or second, 0 = neither) is the place''s own business line, and the page that shows it. v_island_place shows no number without a row, v_island_service lists no business without one. phone = the value judged: an edit of organizations.phone hides the number until it is judged again.';
COMMENT ON TABLE island.place_about IS
  'One plain line per place for the about of v_island_place and v_island_service: reworded from the description on source_url, with praise and people''s names left out.';

INSERT INTO island.service_left_out (org_id, reason, same_as, judged_on)
SELECT o.id, 'duplicate', v.same_as::uuid, DATE '2026-12-30'
  FROM (VALUES
  ('7b550092-cfa2-48dd-9c29-afdcd58069f4', '3474c6ab-4b31-492c-821b-249a31df73ff'),
  ('3a584971-d32a-45d2-ab2f-27573d9aec9f', 'b5718913-c7f6-4fc0-92c3-8e64c7b47cdf'),
  ('799408a6-5884-4335-b055-a29359231cc7', 'b5718913-c7f6-4fc0-92c3-8e64c7b47cdf'),
  ('6ca46543-82a7-49e0-9af1-2b7af0031dee', '01526f3a-882e-4892-b042-4ca52cf03198'),
  ('886b9f65-f644-4f88-8c5b-2f8c5ba21492', '6def2131-3fc0-42cf-b8e6-f242899cd1db'),
  ('22a15c77-610a-4112-bb0a-bd597c4c0f6a', 'f9743d81-9d70-4b76-b901-5f0b33168dd5'),
  ('e498b869-62d3-4ca4-9714-c042954dd20c', '363d75d0-4397-42c1-8c17-c0ac96095f66'),
  ('c91d0ca0-a047-48f3-82bc-b27119d000be', '8612ee46-ce88-48dd-b424-cac08335a47c'),
  ('94116be7-5660-41c5-a99d-10d4e5ada4c2', '53eef7e9-e443-484e-993e-95723dfd69f9'),
  ('ae4a1dfd-ea01-4f23-b9e4-682867975396', '18cf4db4-bd74-4a86-aa77-e5e8476b0dc1'),
  ('fe93e87a-cb20-481b-98f8-0cd799970425', '8d295c27-e1fc-460d-ae4c-ae905a018e86'),
  ('849df640-b008-4e95-bc04-af58d4075e95', '42f61f42-9a82-4704-a4d9-f7a6be27a0d2'),
  ('50d01e50-8f69-4c33-98d3-2c3d05eaccfc', 'a9948dc9-7ee5-4a9b-b37f-d396c92b713f'),
  ('93442753-db51-49d9-a3ea-e9fcabed49b0', '4df9a80d-15e8-4874-bed1-9558b8ecca9a')
  ) v(org_id, same_as)
  JOIN public.organizations o ON o.id = v.org_id::uuid;

INSERT INTO island.service_left_out (org_id, reason, source_url, judged_on)
SELECT o.id, v.reason, v.source_url, DATE '2026-12-30'
  FROM (VALUES
  ('closed', 'https://www.cours-appel.justice.fr/basse-terre/air-antilles-le-tribunal-rejette-les-offres-de-reprise-faute-de-garanties', ARRAY['2e146be2-009e-4771-874b-48e90933816e']),
  ('closed', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=75.00Z&code_postal=97133', ARRAY['148bee77-4747-44a2-9a19-c174f737bcdd']),
  ('closed', 'https://recherche-entreprises.api.gouv.fr/search?q=bespoke%20massage&code_postal=97133', ARRAY['f2199e48-0d10-48ed-a64d-c20588e02eee']),
  ('closed', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=96.01A,96.01B&code_postal=97133', ARRAY['1a8fe4a9-174f-4a91-a13f-dc083c478f08']),
  ('covered', NULL, ARRAY[
    'd7e9353d-74e1-41f3-9ac2-eacf30e8dc08', 'd7052232-0051-49dd-94f5-edf70a93a313', '73ecd6af-c7f5-4094-b30a-a6b73dfc7756', '449c53fa-3978-4bc4-81c2-2d468bb776ff',
    'ad8c473d-4fa9-42b0-b1f0-d8e2e1ef68ab']),
  ('person', NULL, ARRAY[
    'c02c61df-e4a0-4a6e-b753-c190340f9a7d', '815a7ea5-66e2-4157-b6be-c28e00f85d32', '75e2db27-6b32-4f68-a372-4f9e6feece67', '186b70fd-1f00-4ddc-9e43-1898d678451d',
    '306a8280-25e5-4ec8-88ec-b2c582c82796', '53db779c-6126-44ad-aa9c-16b515a4e376', '55f3ba75-13a1-44a5-9285-cf6569a5ad54', '58dd61db-5b7c-42af-89dc-e2182632de85',
    '66c7f290-a70b-4964-9299-1cbee0bf9cab', '78276179-4fa2-4633-93ca-d7e1dcacf6de', '9700c41c-5e24-46e7-bc98-58ea45f7330b', 'a2a4b131-dab3-47ef-85b4-ecaf8a8d086c',
    '105935d0-530c-4c98-a534-5dd7435b088b', 'deb812ee-54cd-4c40-85e1-1963eb887175', '0893336d-f21d-4855-ab3a-7fdbcde9a0ac', 'b5072bea-03d9-4290-8ff8-db1171de8656',
    '7a1aa568-3b2d-4725-b20d-9bddbafdca61', '7ececb1b-e6e2-4a96-b418-9a28a9c7dd31', '84b57c01-6d1b-4a62-9301-1a11a911e362', '8a51b2df-5e59-4a66-9f92-8b5ce68f862c',
    '90ef51c5-7349-4dad-8361-ba0fbe3ab5fc', '9b3e9abf-9f80-4f59-984b-527a1ea451c9', 'b59c7fd2-e1a4-458a-bf2b-7439479a7551', 'bb048238-075f-47d1-b590-8a674aacb973',
    'caa9734e-6b0e-4e97-a751-3b985628ca8a', 'e099351d-1b52-4df8-b2cd-dfee68148367', '625843f0-1b56-4337-b132-d89511bc7ccf', 'e8a0a034-2133-4586-9b35-f526616828ec',
    '739fd686-df66-4fc7-9ea2-ffbecc81d636', '11a1b63c-f420-4f6b-9715-eb9531416f8f', '1e3bfc89-efe7-4403-a616-800799f60652', '34c2373a-0c30-4c18-80aa-cbdc15176be0',
    '5e76989b-0600-4ec6-bf54-930faffcf8fd', '4aa00e7d-adea-4639-a9ea-3aba15513753', '5dda275c-82e2-45b7-95f4-b5a82de5d6a6', '62fb7d1a-fa21-4a15-9c75-46dda3b8bac6',
    '427dec0b-e77a-47c2-95c8-ef63ffe48f04', '3fc0f3ce-d21f-4cd8-be14-4129cbcf84e9', '14030102-6969-4ba1-b067-6bb77e808aa7', '55500607-5ede-4455-8ace-de70b1d09a5f',
    '249d03f4-04ff-4034-be28-52fbaa6a1778', '7f3ecf03-39a6-4eed-8081-9f58445bc79c', 'c121257f-0efb-4d89-80a7-0706fa4fa052', '9d3dc7f1-cac7-44ce-8ac4-6c93ea48dcf4',
    'dc96f4b7-ee2c-4bc7-af16-7d86285ba6e2']),
  ('unconfirmed', NULL, ARRAY[
    '8ddbd3ef-e568-456f-89cc-7f1b67e994c3', '544890ae-3954-4828-98ac-f2f08dc23229', 'cff38538-2baa-4280-95e7-7721f85bf47c', '59e1e2f5-997d-4895-986b-9edc49fc0613',
    '7aeaa7d7-0742-4887-adf4-f252a07a10b2', 'ae9601dd-08be-409b-a561-1a4545d55030', '290a390e-4174-468f-915c-ef8a65dd2dc3', '79d88799-3123-4e22-942c-ee13df20b9e4',
    'b914d2a3-2801-43ff-bafd-077163ac48f9', '42f61f42-9a82-4704-a4d9-f7a6be27a0d2', 'cedd9173-6ff2-4185-ba7e-29ef932abd59', '7d7f4cd3-4cb8-4c19-901d-36852e3214d4',
    '36235cd6-879f-4130-b8d4-48cb54214189', '385df73f-0a9d-4368-b7cc-8bb3be4d81e8', 'ede4cc4b-a103-4c60-8013-46b781470eb7', 'c9f6041e-1898-41ef-8997-8db8211a0d0d',
    'a9ab7a06-44cd-4550-b98c-e8f258165378', 'a9b24e0f-88bc-4c35-a07b-d88d543f2eb3', 'c329303c-67ce-45ac-87b1-d2df9645c5f7', 'ddf80afe-cf91-492d-814e-5bed0c12ff5c',
    '9b926c94-c704-4ae0-bbaa-370d251939d2', '89493555-261f-4d53-ae8b-8648e05e417c', '8328d47a-19ae-4526-b651-0286c4c9e11a', '87216257-3d72-4db1-aede-3f58491c805f',
    'beed583b-f321-4904-a47e-3421cc9b13af', 'b0df55fe-0059-44bb-99ec-f66f6490d76e', 'ab2eab47-a292-4409-8b4d-8487bc46b357', '5ef2c635-b10d-4b5a-8f64-f8ec31aec098',
    'a9948dc9-7ee5-4a9b-b37f-d396c92b713f', '6e552e57-6b7c-4002-b983-b8b13c32f81d', 'a840e5eb-3593-4ef8-8f46-2bb3921b4443', '8bc1e24e-5424-4d6c-ac22-77bb5e89e049',
    'fd39259b-46c4-4f16-964c-ee411612f145', '9ef08abf-0607-49da-8042-287145515558', 'dd951e3a-be50-460f-a00e-e9c37aedab71', 'b4d50d83-a586-4e90-9665-421cc52c347c',
    '9473ad12-9429-4218-9b12-69fd741ab7d5', 'bfcbf2f8-7ea5-457f-ad0c-cfe276f7492c', '51ddcb88-0b9c-4629-bdeb-22f6cdd0b007', 'caeea409-98a0-4fb6-a267-b9d0f7b2fa11',
    '10fef96d-f795-4b2d-a972-3eb2a46d579a', 'f4ffac00-561c-4b1b-85b7-9f2f2322d432', '3a019cc0-24b4-4c9f-985e-aed8bb370d26', '1fa59894-3043-414b-bca6-7edef301534f',
    '0cb697e8-a683-47c5-a8f4-9263a7b82a0e', '4b5eaab4-75da-4df2-be93-1e90270d4546', '31d32c0e-cd40-4994-8909-a05371ced9c9', 'd4dcf2ae-2ff9-4c01-b6ec-82d0667ab594',
    'fcdc62bb-ae79-4553-83f1-627bc94f9c49', '508c43c0-c063-4823-95a2-e7cde85a80ce', 'e529ca02-6c09-4719-b938-123f75b2a7f5', '1abeb2d1-759d-4396-84a7-e8c1c72b9cc5',
    '8bb74aa5-cc41-4b98-895c-f58f991f8c8a', 'c6f78835-1d39-4a95-b7f9-c7ea05b8483e']),
  ('not_for_guests', NULL, ARRAY[
    '9f7e0808-c4ad-4c97-b4d6-e09534d188e1', '278ac42c-1726-4989-a896-e5535219f159', '8b8cd9a3-d8fd-4ea9-8dba-d8c903e2dc1f', '84ee9c07-3e82-449f-83fd-23ea63983ae6',
    '805f4d90-a866-400d-a542-5bc59b3de94d', '0a9c89df-6021-4710-8377-222cf1d071aa', '86c709d3-2164-4260-ac3c-d7f7b5dc3030', '944a6c92-dc95-4152-a610-a1a9cbd4b91c',
    '47f6d132-2260-40d2-a1ad-af6d00d2d24b', '4df9a80d-15e8-4874-bed1-9558b8ecca9a', 'efe25206-cb4f-4489-8a2e-9c76c6272588'])
  ) v(reason, source_url, ids)
  JOIN public.organizations o ON o.id = ANY (v.ids::uuid[]);

INSERT INTO island.service_point (slug, label, name, short_number, phone_org_id, at_org_id, area, address, lat, lon, about, source_url, read_on)
SELECT v.slug, v.label, v.name, v.short_number, p.id, h.id, v.area, v.address, v.lat, v.lon, v.about, v.source_url, DATE '2026-12-30'
  FROM (VALUES
  ('ambulance', 'Emergency', 'Ambulance', '15', NULL, NULL, NULL, NULL, NULL::float8, NULL::float8,
   'Medical emergencies, day and night. Free from any phone.', 'https://chsaintbarth.fr/?page_id=295'),
  ('police', 'Emergency', 'Police emergency', '17', NULL, NULL, NULL, NULL, NULL, NULL,
   NULL, 'https://www.gov.uk/foreign-travel-advice/st-martin-and-st-barthelemy/getting-help'),
  ('fire', 'Emergency', 'Fire and rescue', '18', NULL, NULL, NULL, NULL, NULL, NULL,
   NULL, 'https://www.gov.uk/foreign-travel-advice/st-martin-and-st-barthelemy/getting-help'),
  ('any-emergency', 'Emergency', 'Any emergency', '112', NULL, NULL, NULL, NULL, NULL, NULL,
   'Ambulance, fire or police. If you can''t hear or speak, text 114.', 'https://www.sante.fr/guadeloupe-conseils-et-numeros-utiles-en-cas-durgence'),
  ('sea-rescue', 'Emergency', 'Sea rescue', '196', NULL, NULL, NULL, NULL, NULL, NULL,
   'From the shore, free from any phone. At sea, call on VHF channel 16.', 'https://www.dm.guadeloupe.developpement-durable.gouv.fr/IMG/pdf/support-sensibilisation-loisir-nautique-crossag-guadeloupe.pdf'),
  ('taxi-airport', 'Taxis', 'Taxi stand, airport', NULL, '449c53fa-3978-4bc4-81c2-2d468bb776ff', 'f9743d81-9d70-4b76-b901-5f0b33168dd5', NULL, NULL, NULL, NULL,
   'One line for both stands. Book ahead for the evening.', 'https://www.saintbarth-tourisme.com/travel'),
  ('taxi-gustavia', 'Taxis', 'Taxi stand, ferry dock', NULL, '449c53fa-3978-4bc4-81c2-2d468bb776ff', NULL, 'Gustavia', 'Rue de la République, Gustavia', 17.8997, -62.8511,
   'One line for both stands. Book ahead for the evening.', 'https://www.saintbarth-tourisme.com/travel'),
  ('fuel-lorient', 'Fuel', 'Gas station, Lorient', NULL, NULL, NULL, 'Lorient', NULL, NULL, NULL,
   NULL, 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=47.30Z&code_postal=97133'),
  ('vet-oasis', 'Vets', 'Vet clinic, Lorient', NULL, NULL, NULL, 'Lorient', 'Centre commercial de l''Oasis, Lorient', NULL, NULL,
   'No confirmed number yet.', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=75.00Z&code_postal=97133'),
  ('laundry-gustavia', 'Laundry', 'La Tite Laverie', NULL, NULL, 'ad8c473d-4fa9-42b0-b1f0-d8e2e1ef68ab', NULL, '36, rue Jeanne d''Arc, Gustavia', NULL, NULL,
   'Launderette. No confirmed number yet.', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=96.01A,96.01B&code_postal=97133'),
  ('laundry-saint-jean', 'Laundry', 'J&J Laverie', NULL, NULL, NULL, 'Saint Jean', 'Les Galeries du Commerce, St Jean', NULL, NULL,
   'Launderette. No confirmed number yet.', 'https://recherche-entreprises.api.gouv.fr/search?activite_principale=96.01A,96.01B&code_postal=97133')
  ) v(slug, label, name, short_number, phone_org_id, at_org_id, area, address, lat, lon, about, source_url)
  LEFT JOIN public.organizations p ON p.id = v.phone_org_id::uuid
  LEFT JOIN public.organizations h ON h.id = v.at_org_id::uuid;

DO $rights$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['service_member', 'service_left_out', 'service_point'] LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END
$rights$;

CREATE VIEW public.v_island_service WITH (security_invoker = true) AS
WITH line AS (
  -- the number each check picked, for as long as the directory holds the value it judged
  SELECT c.org_id, c.read_on,
         '+590' || substring(regexp_replace(split_part(c.phone, '/', c.own_no), '\D', '', 'g') FROM '^(?:0|5900?)((?:590|690|691)\d{6})$') AS tel
    FROM island.place_phone_check c
    JOIN public.organizations o ON o.id = c.org_id AND o.phone = c.phone
   WHERE c.own_no > 0
),
member AS (
  SELECT m.org_id, m.label, m.by_person, o.business_name AS listed_as,
         CASE WHEN m.by_person THEN 'Dr ' || initcap(regexp_replace(btrim(o.business_name), '^(.+)\s(\S+)$', '\2 \1') COLLATE "und-x-icu")
              ELSE coalesce(m.name, o.business_name) END AS name,
         coalesce(m.area, CASE WHEN m.place <> 'none'
           THEN regexp_replace(btrim(coalesce(h.city, o.city)), '^(St\.?|Saint)[ -]Jean$', 'Saint Jean') END) AS area,
         CASE WHEN h.id IS NOT NULL THEN h.latitude
              WHEN m.place = 'point' AND o.metadata -> 'geocode' ->> 'precision' = 'address' THEN o.latitude END::float8 AS lat,
         CASE WHEN h.id IS NOT NULL THEN h.longitude
              WHEN m.place = 'point' AND o.metadata -> 'geocode' ->> 'precision' = 'address' THEN o.longitude END::float8 AS lon,
         coalesce(m.website, o.website) AS website,
         CASE WHEN l.tel LIKE '+590590%' OR m.own_mobile THEN l.tel END AS phone,
         coalesce(m.address, CASE WHEN m.place <> 'none'
           THEN replace(regexp_replace(btrim(coalesce(h.address, o.address)), ', B\.P\. \d+', ''), '&#039;', '''') END) AS address,
         a.about, c.read_on
    FROM island.service_member m
    JOIN public.organizations o ON o.id = m.org_id
    JOIN island.place_phone_check c ON c.org_id = m.org_id
    LEFT JOIN line l ON l.org_id = m.org_id
    LEFT JOIN public.organizations h ON h.id = m.at_org_id
    LEFT JOIN island.place_about a ON a.org_id = m.org_id
   -- reported closed on the island: the rule of concierge_supply_stbarth
   WHERE NOT EXISTS (
     SELECT 1 FROM public.user_observations u
      WHERE u.kind = 'availability'::public.user_observation_kind AND NOT coalesce(u.is_superseded, false)
        AND u.structured_data ->> 'org_id' = m.org_id::text AND u.structured_data ->> 'status' = 'closed')
),
practice AS (
  -- practitioners on one landline are one row, under the first of them
  SELECT DISTINCT ON (d.desk) d.*, string_agg(d.name, ', ') OVER (PARTITION BY d.desk ORDER BY d.listed_as, d.org_id
                                                                  ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS names
    FROM (SELECT m.*, CASE WHEN m.by_person AND m.phone IS NOT NULL THEN m.label || m.phone ELSE m.org_id::text END AS desk FROM member m) d
   ORDER BY d.desk, d.listed_as, d.org_id
)
SELECT 'org:' || p.org_id::text AS place_id, p.org_id, 'service' AS kind, p.label, p.names AS name, p.area, p.lat, p.lon, p.website, p.phone,
       CASE WHEN p.address !~* '@|^(B\.?P\.? |c/o )' AND lower(translate(p.address, '-', ' ')) IS DISTINCT FROM lower(translate(p.area, '-', ' '))
            THEN p.address END AS address,
       p.about, p.read_on AS contact_read_on
  FROM practice p
UNION ALL
SELECT 'service:' || s.slug, NULL, 'service', s.label, s.name,
       coalesce(s.area, regexp_replace(btrim(h.city), '^(St\.?|Saint)[ -]Jean$', 'Saint Jean')),
       coalesce(s.lat, h.latitude::float8), coalesce(s.lon, h.longitude::float8), NULL,
       coalesce(s.short_number, CASE WHEN l.tel LIKE '+590590%' THEN l.tel END),
       coalesce(s.address, h.address), s.about, coalesce(l.read_on, s.read_on)
  FROM island.service_point s
  LEFT JOIN line l ON l.org_id = s.phone_org_id
  LEFT JOIN public.organizations h ON h.id = s.at_org_id;

COMMENT ON VIEW public.v_island_service IS
  'Concierge app: the practical places of St Barth, with the column names of v_island_place. kind is always service and label is the heading (Emergency, Doctors, Taxis, Car rental...). phone is +590 and nine digits, or a short number as it is dialled; contact_read_on is the day a second page printed the number, or showed that the business is there. A row without a phone has no island number that a page confirms: open its website or go by its address. No e-mail, no private person''s number.';

REVOKE ALL ON public.v_island_service FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_service TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read the island schema (20261210203000 pattern)
ALTER VIEW public.v_island_service RESET (security_invoker);

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('sbh-practical-places-judged',
   'Every practical row of the St Barth directory is shown in v_island_service or left out with a reason.',
   $q$WITH judged AS (SELECT org_id FROM island.service_member UNION ALL SELECT org_id FROM island.service_left_out),
      kinds AS (SELECT DISTINCT o.metadata ->> 'subcategory_slug' AS slug FROM judged j JOIN public.organizations o ON o.id = j.org_id
                 WHERE o.metadata ->> 'subcategory_slug' NOT IN ('collectivite', 'agences-de-voyages'))
      SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM judged j WHERE j.org_id = o.id)) AS left_n, count(*) AS of_n
        FROM public.organizations o JOIN kinds k ON k.slug = o.metadata ->> 'subcategory_slug'
       WHERE o.metadata ->> 'project' = 'lofficiel-concierge'$q$,
   'supabase/migrations/20261230181500_island_practical_places.sql', 7),
  ('sbh-practical-numbers-read-again',
   'Every number in v_island_service was read on a second page within the last six months.',
   $q$SELECT count(*) FILTER (WHERE contact_read_on < current_date - 183) AS left_n, count(*) AS of_n
        FROM public.v_island_service WHERE phone IS NOT NULL$q$,
   'supabase/migrations/20261230181500_island_practical_places.sql', 0);

COMMIT;
