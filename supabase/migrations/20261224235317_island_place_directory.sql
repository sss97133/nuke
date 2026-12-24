-- The concierge app's place directory: shops, hotels, groceries and things to do, beside the
-- dining rows it already reads.
--
-- Why a new view and not more rows in v_island_pin: installed builds decode an unknown pin kind as
-- a villa (PinKind(loose:)), so a shop there would open as a villa on phones already in use.
--
-- island.place_kind_rule   which directory subcategories a guest browses, and under which kind/label.
--                          A subcategory with no row is not shown (IT services, wholesale, chandlers).
-- island.place_member      per-organization exceptions, each with its source: a place the import
--                          missed (Eden Rock has no metadata.project), a bar with no point of its own
--                          (shown at its hotel), a renamed hotel, a corrected point.
-- public.v_island_place    one row per place, folded on name within a kind, address-grade points only.
--                          No phone, no email, no owner field.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE island.place_kind_rule (
  subcategory text PRIMARY KEY,
  kind        text NOT NULL CHECK (kind IN ('restaurant', 'shop', 'hotel', 'grocery', 'activity')),
  label       text NOT NULL CHECK (btrim(label) <> '')
);
COMMENT ON TABLE island.place_kind_rule IS
  'Directory subcategory (organizations.metadata.subcategory_slug) -> guest-facing kind and label for v_island_place. No row = not shown.';

INSERT INTO island.place_kind_rule (subcategory, kind, label) VALUES
  ('restaurants', 'restaurant', 'Restaurant'),
  ('bars-lounges', 'restaurant', 'Bar'),
  ('bars-a-vins', 'restaurant', 'Wine bar'),
  ('discotheques', 'restaurant', 'Club'),
  ('creperie', 'restaurant', 'Crêperie'),
  ('glaciers', 'restaurant', 'Ice cream'),
  ('restauration-rapide', 'restaurant', 'Casual food'),
  ('vetements-et-accessoires', 'shop', 'Fashion'),
  ('maillots-de-bain-vetements-de-plage', 'shop', 'Swimwear'),
  ('bijouterie-joaillerie-horlogerie', 'shop', 'Jewellery & watches'),
  ('bijouterie-fantaisie', 'shop', 'Jewellery'),
  ('maroquinerie', 'shop', 'Leather goods'),
  ('chaussures', 'shop', 'Shoes'),
  ('lunettes-de-soleil', 'shop', 'Eyewear'),
  ('lingerie', 'shop', 'Lingerie'),
  ('parfumeries-et-cosmetiques', 'shop', 'Perfume & beauty'),
  ('cosmetiques-fabrication', 'shop', 'Perfume & beauty'),
  ('galeries-d-art', 'shop', 'Art gallery'),
  ('artisanat', 'shop', 'Island crafts'),
  ('cadeaux-boutiques', 'shop', 'Gifts'),
  ('decoration-boutiques', 'shop', 'Home'),
  ('librairies', 'shop', 'Books'),
  ('cigares-tabac', 'shop', 'Cigars'),
  ('jouets-et-jeux', 'shop', 'Toys'),
  ('vetements-pour-enfants', 'shop', 'Children'),
  ('plage-articles-detail', 'shop', 'Surf & beach'),
  ('sports-et-loisirs-articles-et-equipements', 'shop', 'Surf & beach'),
  ('t-shirts-textiles-personnalises', 'shop', 'Fashion'),
  ('hotels', 'hotel', 'Hotel'),
  ('residences-de-tourisme-residences-hotelieres', 'hotel', 'Residence'),
  ('chambres-d-hotes', 'hotel', 'Guest house'),
  ('epiceries', 'grocery', 'Grocer'),
  ('supermarches', 'grocery', 'Supermarket'),
  ('boulangeries-patisseries', 'grocery', 'Bakery'),
  ('vins-et-spiritueux', 'grocery', 'Wine'),
  ('location-de-bateaux', 'activity', 'Boats'),
  ('jet-ski-location', 'activity', 'Jet ski'),
  ('plongee-sous-marine', 'activity', 'Diving'),
  ('sports-nautiques-et-aquatiques', 'activity', 'Watersports'),
  ('musees', 'activity', 'Museum'),
  ('esthetique', 'activity', 'Spa & beauty');

CREATE TABLE island.place_member (
  org_id       uuid PRIMARY KEY REFERENCES public.organizations(id),
  subcategory  text REFERENCES island.place_kind_rule(subcategory),
  display_name text,
  at_org_id    uuid REFERENCES public.organizations(id),
  lat          double precision,
  lon          double precision,
  source_url   text NOT NULL CHECK (btrim(source_url) <> ''),
  created_at   timestamptz NOT NULL DEFAULT now(),
  CHECK ((lat IS NULL) = (lon IS NULL)),
  CHECK (at_org_id IS NULL OR at_org_id <> org_id)
);
CREATE INDEX place_member_at_org_id_idx ON island.place_member (at_org_id);
CREATE INDEX place_member_subcategory_idx ON island.place_member (subcategory);
COMMENT ON TABLE island.place_member IS
  'Sourced per-organization exceptions to v_island_place: added places, the hotel a bar sits in (at_org_id), current name, corrected point.';

INSERT INTO island.place_member (org_id, subcategory, display_name, at_org_id, lat, lon, source_url) VALUES
  ('eaade889-c81f-4113-a83d-df79c867ed71', 'hotels', 'Eden Rock', NULL, NULL, NULL,
   'https://www.directory-saintbarth.com/fr/categorie/hotels'),
  ('851e1948-3298-437c-b06d-de84b617ff86', 'restaurants', 'Sand Bar at Eden Rock',
   'eaade889-c81f-4113-a83d-df79c867ed71', NULL, NULL, 'https://www.edenrockhotel.com'),
  ('89795e31-947c-4221-8345-539d34e29cf8', 'bars-lounges', 'Rémy Bar at Eden Rock',
   'eaade889-c81f-4113-a83d-df79c867ed71', NULL, NULL, 'https://www.edenrockhotel.com'),
  ('0358df78-bfd9-4f9e-9475-c795a484c89e', NULL, 'Cheval Blanc', NULL, 17.91914, -62.85449,
   'https://www.openstreetmap.org/node/12469032667');

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['place_kind_rule', 'place_member'] LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END $$;

CREATE VIEW public.v_island_place WITH (security_invoker = true) AS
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
          OR coalesce(o.metadata->'geocode'->>'precision', 'address') NOT IN ('locality', 'city_fallback')) AS address_grade
    FROM listed l
    JOIN public.organizations o ON o.id = l.org_id
    LEFT JOIN island.place_member m ON m.org_id = l.org_id
    LEFT JOIN public.organizations h ON h.id = m.at_org_id
    JOIN island.place_kind_rule r ON r.subcategory = coalesce(m.subcategory, l.subcategory)
   WHERE btrim(l.name) <> ''
)
SELECT DISTINCT ON (p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g'))
       'org:' || p.org_id::text AS place_id,
       p.org_id, p.kind, p.label, p.name, p.area, p.lat, p.lon, p.website, p.instagram, p.image
  FROM placed p
 WHERE p.address_grade AND p.lat IS NOT NULL AND p.lon IS NOT NULL
 ORDER BY p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g'), (p.name ~ '''') DESC, p.org_id;

COMMENT ON VIEW public.v_island_place IS
  'Concierge app place directory: restaurants, shops, hotels, groceries and activities with address-grade points and public links. '
  'Kinds from island.place_kind_rule, exceptions from island.place_member. No phone, email or owner fields.';

REVOKE ALL ON public.v_island_place FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_place TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_place RESET (security_invoker);
