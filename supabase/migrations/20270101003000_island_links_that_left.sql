-- Eleven places of the island guide stood under a link that no longer leads to them.
--
-- WHY. public.v_island_place prints organizations.website as the place's "Website". Each of these was opened on 31 December
-- 2026: one address was taken over and opens a gambling page, one is for sale, one shows an empty host page, one opens
-- another restaurant, two open the front page of a hotel group that names no place on the island, four places have moved to
-- a new address, and one hotel had no link on its row.
--
-- SHAPE. Five links are emptied, five follow the place, one is added, each only while the row still holds what was read. The
-- former address, the reason and the day stay on the row, as 20261230235830 did it (metadata.website_gone, website_moved).
-- One name follows too: the hotel's own page says "Airelles Le Guanahani, Saint-Barthélemy" and no longer names Rosewood.
-- A link that is left without a place is never guessed: a place with no page of its own shows none.
--
-- Rows changed: eleven in organizations. None is added or deleted.
-- Contract: supabase/sql/test_island_links_that_left.sql. Undo: supabase/rollbacks/20270101003000_island_links_that_left_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

WITH read(org_id, was, leads, why) AS (VALUES
  ('ad796691-fbc8-478a-b25a-b7177acd5803'::uuid, 'https://lisolettastbarth.com', NULL::text, 'somebody else holds the address now: it opens a gambling page'),
  ('bfd4e989-4598-4d75-a593-14dd21d617cd', 'https://maisonedgar.fr', NULL, 'the address is for sale'),
  ('526c28c4-6942-4013-a7dd-81e9a639e1fb', 'https://www.bijouxdelamer.com/', NULL, 'the address shows its host''s empty start page'),
  ('006c61fa-2203-4f7e-96dc-803d17c8e44c', 'https://amisrestaurant.com', NULL, 'the address sends visitors to another restaurant'),
  ('2558d800-125d-4bf8-b089-f48866a1a95c', 'https://www.rosewoodhotels.com', NULL, 'the front page of a hotel group, which names no place on the island'),
  ('97b59b8e-fd47-451c-9eec-66f557a7a8bf', 'https://www.naobeachclub.com', 'https://www.nao-restaurants.com/en/saint-barthelemy', 'the old address does not answer'),
  ('f4dd205b-6f7c-4bc5-963f-16400430e0ad', 'http://www.hotelbaiedesanges.fr', 'https://www.hotel-baie-des-anges.com/', 'the old address sends visitors here'),
  ('f32d272d-7887-4eb8-b0f8-f4ee33e02450', 'http://www.tropicalhotel-stbarth.com/', 'https://www.tropical-saintbarth.com/', 'the old address answers with an error'),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 'https://terramandarine.com', 'https://shopmandarine.com/', 'the old address sends visitors here'),
  ('9177d233-cd26-4e89-a416-f4ee88306aac', 'https://www.rosewoodhotels.com', 'https://airelles.com/en/destination/saint-barthelemy', 'another group runs the hotel now; this is the hotel''s own page'),
  ('f8bcccc7-d452-40f4-b4aa-dc5b5c210704', NULL, 'https://lebarthelemyhotel.com/en', 'the hotel''s own page; the row had none')
)
UPDATE public.organizations o
   SET website = r.leads,
       metadata = coalesce(o.metadata, '{}') || jsonb_build_object(CASE WHEN r.leads IS NULL THEN 'website_gone' ELSE 'website_moved' END,
         jsonb_strip_nulls(jsonb_build_object('was', r.was, 'now', r.leads, 'why', r.why, 'seen', '2026-12-31'))),
       updated_at = now()
  FROM read r
 WHERE o.id = r.org_id AND nullif(o.website, '') IS NOT DISTINCT FROM r.was;

UPDATE public.organizations o
   SET business_name = 'AIRELLES LE GUANAHANI ST. BARTH',
       metadata = coalesce(o.metadata, '{}') || jsonb_build_object('name_changed', jsonb_build_object('was', o.business_name,
         'why', 'the hotel''s own page gives its name', 'source_url', 'https://airelles.com/en/destination/saint-barthelemy', 'seen', '2026-12-31')),
       updated_at = now()
 WHERE o.id = '9177d233-cd26-4e89-a416-f4ee88306aac' AND o.business_name = 'ROSEWOOD LE GUANAHANI ST. BARTH';

COMMIT;
