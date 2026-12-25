-- The island's public beaches, in a view of their own. v_island_place doesn't change: the build on phones today puts
-- "Request" on every place it lists and doesn't ask for about, so Toiny would show without its warning about swimming.
-- The columns have the names and types they have in v_island_place, so the app reads both with one decoder.
--
-- island.beach  one row per beach, from a page that names it. Positions come from Wikidata only: its data is CC0, so the app
--               owes no credit line. Each was measured at 0 to 25 m from the official IGN coastline on 25 December 2026.
--               Colombier has no free position on its sand, so it has none.
--               area is spelled as v_island_place spells it, so one filter covers both.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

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
  'Public beaches of St Barth, read through v_island_beach. source_url = the page the name and the line come from; position_url = the Wikidata item (CC0) the point comes from. A point from OpenStreetMap or IGN needs a credit on screen first.';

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

CREATE VIEW public.v_island_beach WITH (security_invoker = true) AS
SELECT 'beach:' || b.slug AS place_id, 'beach' AS kind, 'Beach' AS label, b.name, b.area, b.lat, b.lon, b.about
  FROM island.beach b;
COMMENT ON VIEW public.v_island_beach IS
  'Concierge app: the island''s public beaches, with the column names of v_island_place. Show about wherever a beach is '
  'shown: Toiny''s says that swimming is advised against. lat and lon are null when no free source places the beach.';

REVOKE ALL ON public.v_island_beach FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_beach TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.beach (20261210203000 pattern)
ALTER VIEW public.v_island_beach RESET (security_invoker);

COMMIT;
