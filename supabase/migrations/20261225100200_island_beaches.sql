-- The island's public beaches as rows of v_island_place (kind 'beach'). The 15 columns and every other row stay as they are.
--
-- island.beach  one row per beach, from a page that names it. Positions come from Wikidata only: its data is CC0, so the app
--               owes no credit line. Each was measured at 0 to 25 m from the official IGN coastline on 25 December 2026.
--               Colombier has no free position on its sand, so it has none.
--               area is spelled as v_island_place spells it, so one filter covers both.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE island.beach (
  slug         text PRIMARY KEY,
  name         text NOT NULL,
  area         text NOT NULL,
  lat          float8,
  lon          float8,
  position_url text CHECK (position_url LIKE 'https://www.wikidata.org/wiki/Q%'),
  about        text CHECK (btrim(about) <> '' AND char_length(about) <= 200),
  source_url   text NOT NULL CHECK (btrim(source_url) <> ''),
  read_on      date NOT NULL,
  CHECK (num_nulls(lat, lon, position_url) IN (0, 3))
);
COMMENT ON TABLE island.beach IS
  'Public beaches of St Barth for v_island_place. source_url = the page the name and the line come from; position_url = the Wikidata item (CC0) the point comes from. A point from OpenStreetMap or IGN needs a credit on screen first.';

INSERT INTO island.beach (slug, name, area, lat, lon, position_url, about, source_url, read_on)
SELECT v.slug, v.name, v.area, v.lat, v.lon, 'https://www.wikidata.org/wiki/' || v.item, v.about, v.source_url, DATE '2026-12-25'
  FROM (VALUES
  ('anse-des-cayes', 'Anse des Cayes Beach', 'Anse des Cayes', 17.91197, -62.84429, 'Q127685495',
   'Mostly coral underwater. Popular with surfers.', 'https://www.saintbarth-tourisme.com/discover'),
  ('colombier', 'Colombier Beach', 'Colombier', NULL, NULL, NULL,
   'Reached only by boat, or on foot by the trails from Petite Anse or Colombier. Good for snorkelling.', 'https://www.saintbarth-tourisme.com/locations/colombier'),
  ('corossol', 'Corossol Beach', 'Corossol', 17.90817, -62.8564, 'Q127686522',
   'Brown sand, in a bay of small traditional fishing boats.', 'https://www.saintbarth-tourisme.com/discover'),
  ('flamands', 'Flamands Beach', 'Flamands', 17.91897, -62.85721, 'Q127685446',
   'The island''s largest beach: a long stretch of white sand, with waves for bodyboarding.', 'https://www.saintbarth-tourisme.com/locations/flamands'),
  ('gouverneur', 'Gouverneur Beach', 'Gouverneur', 17.88489, -62.83275, 'Q127686462',
   'A long stretch of pale sand between green hills. Good in places for snorkelling when the sea is calm.', 'https://www.saintbarth-tourisme.com/locations/gouverneur'),
  ('grand-cul-de-sac', 'Grand Cul-de-Sac Beach', 'Grand Cul-de-Sac', 17.90871, -62.80226, 'Q127685568',
   'A calm lagoon, knee-deep a long way out, with turtles and fish.', 'https://www.saintbarth-tourisme.com/locations/grand-cul-de-sac'),
  ('lorient', 'Lorient Beach', 'Lorient', 17.9068, -62.8246, 'Q127685522',
   'Calm, clear water for families, and waves for surfers.', 'https://www.saintbarth-tourisme.com/discover'),
  ('marechal', 'Maréchal Beach', 'Grand Cul-de-Sac', 17.91291, -62.80386, 'Q127685565',
   NULL, 'https://www.wikidata.org/wiki/Q127685565'),
  ('marigot', 'Marigot Beach', 'Marigot', 17.91099, -62.80963, 'Q127685559',
   'Sheltered from the wind, in the marine reserve. Good for snorkelling.', 'https://www.saintbarth-tourisme.com/discover'),
  ('petit-cul-de-sac', 'Petit Cul-de-Sac Beach', 'Petit Cul-de-Sac', 17.90537, -62.79594, 'Q127685573',
   'Small and quiet, with calm water behind a coral reef. Good for a picnic.', 'https://www.saintbarth-tourisme.com/locations/petit-cul-de-sac'),
  ('public', 'Plage de Public', 'Public', 17.90385, -62.85253, 'Q127686511',
   'Calm water, beside a sailing school.', 'https://www.saintbarth-tourisme.com/discover'),
  ('saint-jean', 'Saint-Jean Beach', 'Saint Jean', 17.90397, -62.83935, 'Q127685514',
   'Calm, shallow water and soft sand, lined with beach clubs. Shops are a few steps away.', 'https://www.saintbarth-tourisme.com/locations/saint-jean'),
  ('saline', 'Saline Beach', 'Salines', 17.88754, -62.82162, 'Q127685587',
   'A wide stretch of pale sand, about ten minutes on foot by a sandy path. No shops on the beach.', 'https://www.saintbarth-tourisme.com/locations/grande-saline'),
  ('shell-beach', 'Shell Beach', 'Gustavia', 17.89269, -62.84835, 'Q127686479',
   'Covered in small shells, close to Gustavia''s harbour.', 'https://www.saintbarth-tourisme.com/discover'),
  ('toiny', 'Toiny Beach', 'Toiny', 17.897472, -62.7975, 'Q114084642',
   'Often rough: the tourist office advises against swimming. Surfers come for the waves.', 'https://www.saintbarth-tourisme.com/locations/toiny')
  ) v(slug, name, area, lat, lon, item, about, source_url);

ALTER TABLE island.beach ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.beach FROM PUBLIC, anon, authenticated;
GRANT SELECT ON island.beach TO service_role;

CREATE OR REPLACE VIEW public.v_island_place WITH (security_invoker = true) AS
WITH listed AS (
  SELECT s.org_id, s.name, s.city, s.subcategory, s.website, s.instagram, s.lead_image
    FROM public.concierge_supply_stbarth s
  UNION ALL
  SELECT o.id, o.business_name, o.city, NULL, o.website, o.metadata->>'instagram',
         coalesce(o.metadata->'images'->>0, o.metadata->'photos'->>0)
    FROM island.place_member m
    JOIN public.organizations o ON o.id = m.org_id
   WHERE NOT EXISTS (SELECT 1 FROM public.concierge_supply_stbarth s WHERE s.org_id = m.org_id)
),
placed AS (
  SELECT l.org_id, r.kind, r.label,
         coalesce(m.display_name,
           -- a sole trader registered as "BRAND - SURNAME Firstname" shows the brand only
           CASE WHEN l.name ~ ' - [A-ZÀ-Ý''-]{2,} [A-ZÀ-Ý][a-zà-ÿ''-]+$' THEN split_part(l.name, ' - ', 1) ELSE l.name END) AS name,
         regexp_replace(btrim(coalesce(h.city, l.city)), '^(St\.?|Saint)[ -]Jean$', 'Saint Jean') AS area,
         coalesce(m.lat, h.latitude, o.latitude)::float8 AS lat,
         coalesce(m.lon, h.longitude, o.longitude)::float8 AS lon,
         l.website, l.instagram, l.lead_image AS image,
         (m.lat IS NOT NULL OR h.id IS NOT NULL
          OR coalesce(o.metadata->'geocode'->>'precision', 'address') NOT IN ('locality', 'city_fallback')) AS address_grade,
         o.phone AS phones, btrim(coalesce(h.address, o.address)) AS address,
         coalesce(left(o.metadata->>'scraped_at', 10)::date, o.created_at::date) AS read_on
    FROM listed l
    JOIN public.organizations o ON o.id = l.org_id
    LEFT JOIN island.place_member m ON m.org_id = l.org_id
    LEFT JOIN public.organizations h ON h.id = m.at_org_id
    JOIN island.place_kind_rule r ON r.subcategory = coalesce(m.subcategory, l.subcategory)
   WHERE btrim(l.name) <> ''
),
kept AS (
  SELECT DISTINCT ON (p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g')) p.*
    FROM placed p
   WHERE p.address_grade AND p.lat IS NOT NULL AND p.lon IS NOT NULL
   ORDER BY p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g'), (p.name ~ '''') DESC, p.org_id
),
numbered AS (
  SELECT k.*, c.own_no, c.read_on AS checked_on,
         '+590' || substring(regexp_replace(split_part(k.phones, '/', greatest(c.own_no, 1)), '\D', '', 'g')
                             FROM '^(?:0|590)((?:590|690|691)\d{6})$') AS tel
    FROM kept k
    LEFT JOIN island.place_phone_check c ON c.org_id = k.org_id AND c.phone = k.phones
),
reached AS (
  SELECT n.*,
         CASE WHEN count(*) OVER (PARTITION BY n.tel) = 1
               AND coalesce(n.own_no > 0, n.tel ~ '^\+590590(27|29|51|52|77)') THEN n.tel END AS phone_shown,
         CASE WHEN n.address !~ '@|^B\.P\.'
               AND regexp_replace(lower(translate(n.address, '-', ' ')), '^st ', 'saint ')
                   IS DISTINCT FROM lower(translate(n.area, '-', ' '))
              THEN replace(replace(regexp_replace(n.address, ', B\.P\. \d+', ''), ' ,', ','), '&#039;', '''') END AS address_shown
    FROM numbered n
)
SELECT 'org:' || r.org_id::text AS place_id,
       r.org_id, r.kind, r.label, r.name, r.area, r.lat, r.lon, r.website, r.instagram, r.image,
       r.phone_shown AS phone,
       nullif(r.address_shown, '') AS address,
       a.about,
       CASE WHEN r.phone_shown IS NOT NULL THEN coalesce(r.checked_on, r.read_on)
            WHEN r.address_shown <> '' THEN r.read_on END AS contact_read_on
  FROM reached r
  LEFT JOIN island.place_about a ON a.org_id = r.org_id
UNION ALL
SELECT 'beach:' || b.slug, NULL, 'beach', 'Beach', b.name, b.area, b.lat, b.lon, NULL, NULL, NULL, NULL, NULL, b.about, NULL
  FROM island.beach b;

COMMENT ON VIEW public.v_island_place IS
  'Concierge app place directory: restaurants, shops, hotels, groceries and activities with address-grade points and public links. '
  'Kinds from island.place_kind_rule, exceptions from island.place_member. phone (E.164) is the business''s own line or null, '
  'contact_read_on the day it was read (without a phone, the day the address was read). No email or owner fields. '
  'Beaches come from island.beach: no org_id, no contact, and lat/lon null when no free source places them.';

REVOKE ALL ON public.v_island_place FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_place TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_place RESET (security_invoker);
