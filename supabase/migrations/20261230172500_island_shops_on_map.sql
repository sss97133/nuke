-- Four shops the St Barth app had pieces of but no place for stand on its map, and every other such shelf says what was found.
--
-- WHY. 14 shops with 10,957 pieces belonged to no listed place (v_island_shelf, signed out, 2026-12-30), so no guest could reach them from the
-- map. A web shop does not prove a shop on the island. Each was looked up that day on its own store page, then in the hotel or court it would
-- stand in.
--
-- WHAT.
--   island.place_member   four shops whose page names their shop on the island, and the day it was read (read_on) with what it says (basis).
--                         Two stand in the Cour Vendôme and one in the Eden Rock hotel, at that house's point; James Perse has the point of its
--                         own store list. A gallery whose page gives a road and no number is kept without a point: the map does not show it,
--                         and nobody guessed.
--   island.shelf_place    the other ten, and the second record of the restaurant L'Isola: is the shop on the map under another record, are its
--                         goods sold inside another house, or does its own page name no shop on the island. A finding of its day with its page.
--   public.island_shelf_count   a shelf goes to the place that already lists its shop, when that place has no shelf of its own: the House of
--                         Creed's pieces go to CREED, rue de la République. That place keeps its one pin. The rest of the rule is as it was in
--                         20261230063000.
--   organizations         the Cour Vendôme gets the address its listed tenants have, so its new tenants show one.
--   done_checks           the shops that have neither a place nor a finding are counted: the gallery, Agua Bendita and the small ones nobody has
--                         looked up yet.
-- Not on the map: Eric Bompard, Agnona, Fleur du Mal, Assouline and Pierre Cardin name no shop on the island; Fisch, Monday Swimwear and
-- Dr. Barbara Sturm are found inside Eden Rock; for Agua Bendita the pages disagree.
-- Contract: supabase/sql/test_island_shops_on_map.sql
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

ALTER TABLE island.place_member
  ADD COLUMN read_on date,
  ADD COLUMN basis text CHECK (length(btrim(basis)) >= 10),
  ADD CHECK ((read_on IS NULL) = (basis IS NULL));
COMMENT ON COLUMN island.place_member.read_on IS 'The day source_url was read. Null for the four rows of 2026-12-24, which landed without it.';
COMMENT ON COLUMN island.place_member.basis IS 'What that page says, and what else puts the place there.';

INSERT INTO island.place_member (org_id, subcategory, display_name, at_org_id, lat, lon, source_url, read_on, basis) VALUES
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 'vetements-et-accessoires', 'James Perse', NULL, 17.89592998, -62.84803698,
   'https://www.jamesperse.com/pages/store-locator?stockist-query=Gustavia', '2026-12-30',
   'Its store list: 11 Rue Samuel Fahlberg, Gustavia, Monday to Saturday, at this point. The French company register gives the same address and point.'),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 'vetements-et-accessoires', 'Orlebar Brown', '76a39484-4fec-4640-90be-ace6719a6f8b', NULL, NULL,
   'https://orlebarbrown.com/pages/st-barths-store', '2026-12-30',
   'Its page for the shop: Cour Vendôme, Gustavia, Monday to Saturday.'),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 'vetements-et-accessoires', 'Jacques Zolty', '76a39484-4fec-4640-90be-ace6719a6f8b', NULL, NULL,
   'https://jacqueszoltystbarth.com/blogs/barefoot-heritage/boutiques', '2026-12-30',
   'Its page: flagship, Rue de la République, Gustavia. The island guide puts it between Louis Vuitton, which is in the court, and Chopard. That it is in the Cour Vendôme is owner testimony of 2026-07-25, kept on its record.'),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 'vetements-et-accessoires', 'Eden Rock Boutique', 'eaade889-c81f-4113-a83d-df79c867ed71', NULL, NULL,
   'https://www.access.sb/en/st-barts/shopping/ready-to-wear/eden-being/', '2026-12-30',
   'The island guide, on a page last changed 25 January 2024: in the hotel at St Jean Bay, open every day. Fisch''s stockist page, read the same day, names Eden Rock, St Jean. The hotel''s own page for the shop refuses plain readers and was seen in a search result only. Its pieces come from the web shop of the hotel''s group.'),
  ('8e57c2ec-28d8-479a-b770-1e71a9ffe99b', 'galeries-d-art', 'Fergus McCaffrey', NULL, NULL, NULL,
   'https://fergusmccaffrey.com/contact/locations/', '2026-12-30',
   'Its page: Route de Grand Fond, weekday mornings or by appointment, without a number or a point. OpenStreetMap and the company register still have it on Rue du Général de Gaulle, Gustavia. The map waits for its point.');

CREATE TABLE island.shelf_place (
  shelf_org_id uuid PRIMARY KEY REFERENCES public.organizations (id),
  found        text NOT NULL CHECK (found IN ('listed', 'inside', 'none', 'unclear')),
  place_org_id uuid REFERENCES public.organizations (id),
  source_url   text NOT NULL CHECK (source_url ~ '^https?://'),
  read_on      date NOT NULL,
  basis        text NOT NULL CHECK (length(btrim(basis)) >= 10),
  CHECK ((place_org_id IS NOT NULL) = (found IN ('listed', 'inside'))),
  CHECK (place_org_id <> shelf_org_id)
);
CREATE UNIQUE INDEX shelf_place_listed_once ON island.shelf_place (place_org_id) WHERE found = 'listed';
CREATE INDEX shelf_place_place_org_id_idx ON island.shelf_place (place_org_id);
COMMENT ON TABLE island.shelf_place IS
  'Shops and menus of the St Barth app (v_island_shelf) that have no place of their own on its map, and what was found when each was looked up. A finding of read_on with its page, not a closure: read the page again before relying on it. A shop with a place of its own is in island.place_member.';
COMMENT ON COLUMN island.shelf_place.found IS
  'listed: its shop or restaurant is on the map under another record, place_org_id. inside: its goods are sold or used inside another house, place_org_id, and no counter of its own was found. none: its own page names no shop on the island. unclear: the pages disagree.';
ALTER TABLE island.shelf_place ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.shelf_place FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.shelf_place TO service_role;

INSERT INTO island.shelf_place (shelf_org_id, found, place_org_id, source_url, read_on, basis) VALUES
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 'listed', '6e3a09fb-7a79-4cb8-a253-72af439ae2d4',
   'https://www.access.sb/en/le-mag/creed-where-is-the-first-creed-boutique-in-the-caribbean/', '2026-12-30',
   'The island guide, 25 August 2026: the house''s first Caribbean boutique, 12 Rue de la République, on the map as CREED. The pieces come from the house''s United States web shop.'),
  ('96c78b4d-babc-4716-a5bf-d8ab43dfb410', 'listed', 'ffe8a308-e573-4d08-b710-497d1643d833',
   'https://www.lisolastbarth.com', '2026-12-30',
   'One restaurant held twice: the same address, line, site and point. Its menu was read on 2026-07-03 from two pages of that site, once for each record, and the place shows its own.'),
  ('72580e44-116b-47f8-8702-c10add4633f9', 'inside', '385e4f63-a729-40cd-b7f2-8823186d64ce',
   'https://fischswim.com/pages/stockists', '2026-12-30',
   'Its stockist page names one shop on the island: Eden Rock, St Jean.'),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 'inside', '385e4f63-a729-40cd-b7f2-8823186d64ce',
   'https://www.particl.com/monday-swimwear/our-mondayvilla-trip-to-st-barths-felt-like-a-dream.-back-at-our-co-founders-favorite-place-in-t...-1086142-923e701f', '2026-12-30',
   'Its own post of 30 January 2026, as this page keeps it, celebrates being stocked at Eden Rock. Its store and partner pages name no shop on the island.'),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 'inside', 'eaade889-c81f-4113-a83d-df79c867ed71',
   'https://edenspawebshop.edenrockhotel.com/reservations/template/480/', '2026-12-30',
   'The booking page of the hotel''s spa: a facial by Dr. Barbara Sturm. No shop or counter was found, and its own site refuses plain readers.'),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 'none', NULL, 'https://www.eric-bompard.com/pages/store-locator', '2026-12-30',
   'Its store list has none within 60 km of Gustavia.'),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 'none', NULL, 'https://agnona.com/pages/store-locator', '2026-12-30',
   'Its store list has none within 60 km of Gustavia.'),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 'none', NULL, 'https://fleurdumal.com/pages/boutiques', '2026-12-30',
   'Its page lists four boutiques, in New York and Los Angeles. It was sold in a pop-up shop in Gustavia in the winter of 2022 (L''Officiel St Barth, 25 February 2022).'),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 'none', NULL, 'https://www.assouline.com/pages/stores', '2026-12-30',
   'Its page lists 97 boutiques, corners and pop-ups, none on the island.'),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 'none', NULL, 'https://pierrecardin.com/pages/contact', '2026-12-30',
   'Its page names one boutique, in Paris. The French company register has none of its name on the island.'),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 'unclear', NULL,
   'https://www.directory-saintbarth.com/fr/categorie/maillots-de-bain-vetements-de-plage', '2026-12-30',
   'The island directory lists a shop in the Carré d''Or. The brand''s own store list, the island guide, the company register and OpenStreetMap have none of its name there.');

-- Its listed tenants Louis Vuitton, Bulgari and Vilebrequin have this address from the island directory; OpenStreetMap has the court there.
UPDATE public.organizations o
   SET address = v.address,
       metadata = o.metadata || jsonb_build_object('address_provenance', jsonb_build_object('value', v.address, 'trust', 'sourced',
         'method', 'the address the island directory gives its listed tenants', 'evidence', 'https://www.openstreetmap.org/way/364801235', 'observed_at', '2026-12-30'))
  FROM (VALUES ('Cour Vendôme, rue de la République, Gustavia')) v(address)
 WHERE o.id = '76a39484-4fec-4640-90be-ace6719a6f8b' AND o.address IS NULL;

-- The web shop behind the hotel's shop also sells for the group's other hotels. The window keeps to pieces made for Eden Rock or the island: a
-- candle that names neither moves behind them.
UPDATE island.shelf_photo SET place = 7
 WHERE org_id = '385e4f63-a729-40cd-b7f2-8823186d64ce' AND place = 2 AND on_piece LIKE '%/CYPRIUM_MAX16.jpg';

CREATE OR REPLACE VIEW public.island_shelf_count WITH (security_invoker = true) AS
WITH shelf AS MATERIALIZED (
  SELECT cp.org_id, count(*)::integer AS pieces,
         CASE WHEN count(*) FILTER (WHERE cp.kind IN ('dish', 'drink')) * 2 > count(*) THEN 'menu' ELSE 'shop' END AS offers,
         CASE WHEN bool_or(cp.method = 'publication_ocr') THEN to_char(min(cp.observed_at), 'YYYY')
              ELSE to_char(max(cp.observed_at), 'YYYY-MM') END AS as_of
    FROM public.concierge_shelf_piece cp
   GROUP BY cp.org_id
), section AS MATERIALIZED (
  -- A menu's sections by course, from their names in French, English or Italian, then as its reading wrote them: breakfast,
  -- starters, raw and salads and anything unknown, pasta and pizza, mains, sides, desserts, children, drinks. A page of several
  -- menus ("Creole Menu - Starters", "Creole Menu - Desserts") keeps the order it was written in, drinks last.
  SELECT x.org_id, array_agg(x.section ORDER BY CASE
           WHEN x.drinks THEN 9 WHEN x.several THEN 0
           WHEN x.section ~* '(breakfast|petit.d[ée]jeuner|brunch)' THEN 0
           WHEN x.section ~* '\m(kids?|enfants?|children)' THEN 7
           WHEN x.section ~* '(dessert|douceur|dolci|\mglaces?\M|ice cream|fromage|cheese)' THEN 6
           WHEN x.section ~* '(\msides?\M|accompagn|garniture|contorni)' THEN 5
           WHEN x.section ~* '(entr[ée]e|starter|appeti[sz]er|antipast|\msnacks?\M|to start|to share|partager|sur le pouce|amuse|hors d)' THEN 1
           WHEN x.section ~* '(\mplats?\M|\mmains?\M|viande|\mmeat|poisson|\mfish|\mcarni|\mpesci|grill|\mbbq\M|robata|rotisserie|steak|burger|\mtacos?\M|\mproteins|from the (sea|land)|au four)' THEN 4
           WHEN x.section ~* '(\mp[âa]tes?\M|pasta|\mpaste\M|risott|pizz)' THEN 3
           ELSE 2 END, x.first_at, x.first_row) AS sections
    FROM (SELECT g.*, bool_or(g.alike > 1 AND NOT g.drinks) OVER (PARTITION BY g.org_id) AS several
            FROM (SELECT cp.org_id, cp.section, avg((cp.kind = 'drink')::integer) > 0.5 AS drinks, min(cp.created_at) AS first_at, min(cp.written) AS first_row,
                         count(*) FILTER (WHERE cp.section ~ ' [-–—] ') OVER (PARTITION BY cp.org_id, substring(cp.section FROM '^(.+?) [-–—] ')) AS alike
                    FROM public.concierge_shelf_piece cp WHERE cp.kind IN ('dish', 'drink') AND cp.section IS NOT NULL GROUP BY 1, 2) g) x
   GROUP BY x.org_id
), place AS MATERIALIZED (
  SELECT p.org_id, p.kind, lower(regexp_replace(p.name, '[^[:alnum:]]', '', 'g')) AS called,
         lower(substring(p.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)')) AS site
    FROM public.v_island_place p WHERE p.org_id IS NOT NULL
)
SELECT s.org_id AS shelf_org_id, m.org_id, s.offers, s.pieces, s.as_of,
       CASE WHEN s.offers = 'menu' THEN c.sections END AS sections
  FROM shelf s
  LEFT JOIN section c ON c.org_id = s.org_id
  LEFT JOIN public.organizations o ON o.id = s.org_id
  LEFT JOIN island.shelf_place k ON k.shelf_org_id = s.org_id AND k.found = 'listed'
  LEFT JOIN LATERAL (
    SELECT p.org_id FROM place p
     WHERE NOT (p.kind = 'shop' AND s.offers = 'menu')
       AND (p.org_id = s.org_id OR NOT EXISTS (SELECT 1 FROM shelf own WHERE own.org_id = p.org_id) AND (
         p.org_id = k.place_org_id
         OR p.site = lower(substring(o.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)'))
            AND NOT EXISTS (SELECT 1 FROM place other WHERE other.site = p.site AND other.org_id <> p.org_id)
            AND length(p.called) >= 4 AND starts_with(lower(regexp_replace(o.business_name, '[^[:alnum:]]', '', 'g')), p.called)))
     ORDER BY (p.org_id = s.org_id) DESC, (p.org_id = k.place_org_id) DESC NULLS LAST LIMIT 1) m ON true;
SELECT public.island_shelf_board_keep();

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('island-shops-on-the-map-or-explained', 'Every shop whose pieces the St Barth app lists stands on its map, or island.shelf_place says where its goods are sold or that it has no shop there.', 'migration 20261230172500', 7,
   $q$SELECT count(*) FILTER (WHERE s.org_id IS NULL AND NOT EXISTS (SELECT 1 FROM island.shelf_place k WHERE k.shelf_org_id = s.shelf_org_id AND k.found <> 'unclear')) AS left_n, count(*) AS of_n FROM public.v_island_shelf s WHERE s.offers = 'shop'$q$);
COMMIT;
