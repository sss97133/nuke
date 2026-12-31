-- St Barth's practical places: six things found wrong when the live list was read against its sources again (20261230181500).
--
-- WHY.
--   17 and 18 are French numbers, and the page cited for them was the British government's. France's own page prints both. That an
--   emergency number needs an official page was a sentence in a comment, and nothing refused another page.
--   A private chef was listed because a free website still answers. Its pictures date from June 2024, and neither the company register
--   nor the tourist office knows the business on the island, so nothing shows that it still trades.
--   One massage business is a single person under a play on their own first name, and their mobile showed. The three others like it
--   show their site alone.
--   A scooter agency stood at 65, rue de la Paix, the door of a firm that lends companies an address: 16 of our organizations share it.
--   Its own page gives that street without a number and the tourist office another street. Both are in Gustavia, and that much shows.
--   "One line for both stands" stood beside the taxis. The directory says so; the tourist office prints two lines.
--   The app writes a name typed in capitals as words, so a bank's initials read "Bred".
--
-- WHAT. Tables island.service_point, service_member, service_left_out, place_about and place_phone_check: corrections to rows that
-- 20261230181500 wrote, by id, and one new CHECK, service_point_short_number_is_official. public.v_island_service keeps its columns and
-- its text and shows 91 rows instead of 92. No organization changes, and no row of v_island_place: it lists none of these businesses.
-- This repository is public: no number and no person's name here.
-- Contract: supabase/sql/test_island_practical_places.sql. Terms: docs/library/reference/dictionary/island-practical-places.md
-- UNDO: drop the CHECK; 20261230181500 holds each row as it was.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE island.service_point SET source_url = 'https://www.service-public.gouv.fr/particuliers/vosdroits/F33954' WHERE slug IN ('police', 'fire');
UPDATE island.place_about SET source_url = 'https://www.service-public.gouv.fr/particuliers/vosdroits/F33954'
 WHERE org_id IN ('c776bc14-1596-42a5-9c7d-3087be6f6f56', 'c5d46311-1553-42c7-a623-fcf9ca9b4a03');
ALTER TABLE island.service_point ADD CONSTRAINT service_point_short_number_is_official
  CHECK (short_number IS NULL OR source_url ~ '^https://([a-z0-9-]+\.)*(gouv|sante|chsaintbarth|comstbarth)\.fr/');
COMMENT ON COLUMN island.service_point.short_number IS
  'As it is dialled on the island. Its source_url is a page of the French state, its health service, the hospital or the Collectivité: a CHECK refuses another. A longer number is never typed here: phone_org_id names the organization that holds it, and its check decides.';

-- the chef: from the list to the ones left out
WITH gone AS (DELETE FROM island.service_member WHERE org_id = 'c6de2958-e229-41db-8888-5d1f55006a7b' RETURNING org_id)
INSERT INTO island.service_left_out (org_id, reason, judged_on) SELECT org_id, 'unconfirmed', DATE '2026-12-30' FROM gone;
DELETE FROM island.place_phone_check WHERE org_id = 'c6de2958-e229-41db-8888-5d1f55006a7b' AND own_no = 0;
COMMENT ON COLUMN island.service_left_out.reason IS
  'unconfirmed needs more than a website that answers: something dated on it, the tourist office''s list, an official branch page or a running company on the island.';

UPDATE island.service_member SET own_mobile = false WHERE org_id = '53eef7e9-e443-484e-993e-95723dfd69f9';
COMMENT ON COLUMN island.service_member.own_mobile IS
  'True when the number the check picked is a mobile the business prints on its own page, under a trade name that is neither a person''s nor made from one.';

UPDATE island.service_member SET place = 'none', address = NULL WHERE org_id = '59a1b057-561b-42dc-b1d0-ff66c5d6d466';
COMMENT ON COLUMN island.service_member.place IS
  'How much of the directory''s place to show. address: its point is wrong or was never placed. none: they come to the guest, or the address is a post box, a home, a firm that lends its address, or one they have left.';

UPDATE island.service_point SET about = 'Book ahead for the evening.' WHERE slug IN ('taxi-airport', 'taxi-gustavia');
UPDATE island.service_member SET name = 'BRED Banque Populaire' WHERE org_id = '7ab2ad88-72e3-4528-aba2-95c747c3dd1e';

-- each correction reached its row, read where the app reads it
DO $check$
DECLARE wrong text;
BEGIN
  SELECT string_agg(c.what, '; ') INTO wrong
    FROM (VALUES
      ('17 or 18 cites another page', (SELECT count(*) FROM island.service_point WHERE phone_org_id IS NULL AND short_number IN ('17', '18') AND source_url LIKE 'https://www.service-public.gouv.fr/%') = 2),
      ('a police line cites another page', (SELECT count(*) FROM island.place_about JOIN public.v_island_service USING (org_id) WHERE label = 'Police' AND source_url LIKE 'https://www.service-public.gouv.fr/%') = 2),
      ('the chef is listed, or nothing says why not', (SELECT count(*) FROM island.service_left_out l WHERE l.org_id = 'c6de2958-e229-41db-8888-5d1f55006a7b' AND l.reason = 'unconfirmed'
         AND NOT EXISTS (SELECT FROM public.v_island_service s WHERE s.org_id = l.org_id)) = 1),
      ('the mobile shows', (SELECT count(*) FROM public.v_island_service WHERE org_id = '53eef7e9-e443-484e-993e-95723dfd69f9' AND phone IS NULL AND website IS NOT NULL) = 1),
      ('the borrowed address shows', (SELECT count(*) FROM public.v_island_service WHERE org_id = '59a1b057-561b-42dc-b1d0-ff66c5d6d466' AND area = 'Gustavia' AND address IS NULL AND phone IS NOT NULL) = 1),
      ('the taxi stands claim one line', (SELECT count(*) FROM public.v_island_service WHERE label = 'Taxis' AND about = 'Book ahead for the evening.') = 2),
      ('the bank reads as a word', (SELECT count(*) FROM public.v_island_service WHERE org_id = '7ab2ad88-72e3-4528-aba2-95c747c3dd1e' AND name <> upper(name)) = 1)
    ) c(what, holds)
   WHERE NOT c.holds;
  IF wrong IS NOT NULL THEN RAISE EXCEPTION 'practical places: %', wrong; END IF;
END
$check$;

COMMIT;
