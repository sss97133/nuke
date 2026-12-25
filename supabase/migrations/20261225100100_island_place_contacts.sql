-- What a guest needs to reach a place: phone, address, one plain line about it and the day we read the number,
-- as trailing columns of v_island_place. The first 11 columns are unchanged: older builds read them by name.
--
-- island.place_phone_check  which number in organizations.phone is the business's own line, from a page we opened.
--                           A landline in the exchanges this island's places use (27, 29, 51, 52, 77) shows without a
--                           row. Any other number (a mobile, 87 which Saint-Martin uses too) needs one. own_no 0 hides
--                           a number that is somebody else's or that we can't tell.
--                           The row copies the phone it judged, so correcting organizations.phone voids it.
-- island.place_about        one plain line per place, reworded from the description on the page it names.
-- public.v_island_place     a number two listed places share, a mainland number and an e-mail typed into the
--                           address field are left out; an address that only repeats the area is too.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE island.place_phone_check (
  org_id     uuid PRIMARY KEY REFERENCES public.organizations(id),
  phone      text NOT NULL,
  own_no     smallint NOT NULL CHECK (own_no BETWEEN 0 AND 2),
  source_url text NOT NULL CHECK (btrim(source_url) <> ''),
  read_on    date NOT NULL
);
COMMENT ON TABLE island.place_phone_check IS
  'Which number in organizations.phone (first or second, 0 = neither) is the place''s own business line, and the page that shows it. phone = the value judged; a later correction there voids the row.';

CREATE TABLE island.place_about (
  org_id     uuid PRIMARY KEY REFERENCES public.organizations(id),
  about      text NOT NULL CHECK (btrim(about) <> '' AND char_length(about) <= 200),
  source_url text NOT NULL CHECK (btrim(source_url) <> ''),
  read_on    date NOT NULL
);
COMMENT ON TABLE island.place_about IS
  'One plain line per place for v_island_place.about: reworded from the description on source_url, with praise and people''s names left out.';

-- the first number is the one the place's own site prints
INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on)
SELECT o.id, o.phone, 1, o.website, DATE '2026-12-25'
  FROM public.organizations o
 WHERE o.phone IS NOT NULL AND o.website IS NOT NULL
   AND o.id = ANY (ARRAY[
    'c290d572-96bb-412a-8285-77f065e70367', '5ca34408-c5ab-42bd-b541-cbbd1a16b509', '8191718f-acd3-4b6d-a6b6-23af54a035ec',
    '30f37459-4427-4880-a37e-86d3c62f62bb', '95f8678e-ea96-468e-adbd-8a45bf77f3d5', 'fbc345e2-85f7-4c27-a351-d2ddbf183d60',
    '2d45610f-964a-4432-b492-d654e908f837', '8fb86d8f-23a0-41e2-8ebf-63291145acd6', '3fd76781-9ccc-44de-92c6-bb9a24ecb8ac',
    '49ed450a-0476-4296-9e54-2203deb08246', '535fd1da-5dae-4375-9aaa-4486e08f632c', '28f6e93f-5c6b-4463-adaf-34977762381c',
    '7320eda5-adec-46e3-980c-210643202664', 'ffd58d4d-7d37-4235-a8b6-f678b0a3ac72', 'ede772bd-530d-4fb7-b6a1-3d47290aedca',
    '2967c13a-8067-42ac-8562-a4376d955fcd', '1d684d4e-3ec6-4926-a110-5bffa1da9c24', 'f4dd205b-6f7c-4bc5-963f-16400430e0ad',
    '30069434-967c-46b5-bc9f-8924f6834eb8', 'b896895d-a221-48a7-9a71-c9cf35a5a598', 'acc6b144-0518-43b6-a7ca-26923db3f322',
    '9765ec3d-2879-41b3-afe2-cd65fa1789d4', 'ffe8a308-e573-4d08-b710-497d1643d833', '566b9be3-f707-43ab-a85c-224e851a1061',
    '5b875733-f1d7-4366-ae6f-49ab7e084941', 'ffc63aa1-0c3e-4757-b0b5-cc6cbe4da4ba', '397865fd-f4c3-4280-8a16-3b1f1cfc3e8a',
    '0f010415-5913-4fcd-b2a1-c2959ffe80ee', '20667549-f84a-41ec-8561-50280759a03b', 'c95c463c-7a45-4e96-b7a0-5a3522313a43',
    '6ab47809-a5d5-4493-90d1-41185eabc608', 'a5f8caad-d597-40d4-b928-29b52417fd9b', '5b5a088d-63b9-4837-9e9b-58f417a8c645',
    '1fa73d88-36de-490e-b585-65cb40af5ea8', 'ae5866de-87b6-4ecc-92d0-d833e63381bd', 'caa764f3-02cb-4005-a5c1-2a1a66659809',
    '0068c892-b759-4624-913d-e4797d05313a', 'f38108ff-a7a4-4287-8f36-7c9e7147ff32', 'aee3bd78-3b06-4220-99d3-73e600335389',
    '68ad11fe-281e-42cd-b5e3-79f7c19390ec', 'ee38eb72-309f-41b1-a136-fa01f4f27af2', '9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d',
    'c691e1f6-516a-460b-a2a6-0ed7b2de5215', 'a4160375-fd89-43b3-b8cd-e6e9bd360580', '092a773d-833f-4809-9419-ce78aa4f1095',
    'a5a32676-9a83-4a9a-8a56-89ad7a0feecc', 'd858017e-27d3-4d07-a115-0e795ec6b6ae', '51f5ad94-bcee-4723-aa58-54520e9780af',
    '757e6418-7944-44ba-afe4-50eaa2a52c11', '2d9041c2-4130-4d92-8ce6-8933220a8dbd', 'ace36a12-e54b-45db-aee9-cddc88664695',
    '04825cb5-75ff-4057-a257-302ca6806285', '8c1bbc34-d0fe-4673-831d-3d921bf1fa8c', '84a3aad6-c702-4c39-9e8d-7347c0adf205',
    '1e4cb28a-9a02-4cd6-b8bd-35b10350f95d', '6109d5ad-e6b2-45db-831b-9e1d9df0d45f', '79a75e64-12b0-4523-8859-8687b49970f4',
    '2ec375cc-d63f-45f2-b1aa-4fa32af6c3ed', '884382ab-8de8-48cd-b9d2-fcabeb693fff', 'a817077c-e959-4db9-a447-580f46b7f217',
    '474ceb34-6d89-4c22-ac29-0d2a3d3e56c3'
   ]::uuid[]);

INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on)
SELECT o.id, o.phone, v.own_no, coalesce(v.source_url, o.website), v.read_on
  FROM (VALUES  -- no source_url: the place's own site
  ('6da5bad4-5459-48f7-a7c3-eead7703f381', 2, NULL, DATE '2026-12-25'),  -- SERIAL DIVERS
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 2, NULL, DATE '2026-12-25'),  -- KALINAS & TAINOS
  ('006c61fa-2203-4f7e-96dc-803d17c8e44c', 0, NULL, DATE '2026-12-25'),  -- AMIS ST. BARTH RESTAURANT
  ('cbf12155-b8e3-45c3-8d56-2ea1ca6cece7', 0, NULL, DATE '2026-12-25'),  -- AUBERGE DE LA PETITE ANSE
  ('162ba8e0-f587-400b-9e74-7c4998b80fe7', 0, NULL, DATE '2026-12-25'),  -- BARRY CLUB
  ('bffbd280-7a54-4fed-a83c-68fd628e555d', 0, NULL, DATE '2026-12-25'),  -- FLEUR DE LUNE
  ('42a0c337-18d7-4a91-859c-3bea09dd6ff7', 0, NULL, DATE '2026-12-25'),  -- LE TI ST-BARTH
  ('cb95f317-9164-4eb4-92aa-a9fac616e771', 0, NULL, DATE '2026-12-25'),  -- MODJO
  ('3cb50267-8b37-43a2-a769-1a95732b1d5d', 0, NULL, DATE '2026-12-25'),  -- SEA MEMORY
  ('0e6ae84d-1c43-42ba-b6e0-e9e817368126', 1, 'https://us.louisvuitton.com/eng-us/point-of-sale/france/louis-vuitton-st-barthelemy-gustavia', DATE '2026-12-25'),  -- LOUIS VUITTON
  ('399d631c-a3be-4d42-92eb-02a5d27041e7', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/bar-des-pres-sb/', DATE '2026-07-04'),  -- BAR DES PRES
  ('6b083895-14b0-48ed-b960-f142e7da8130', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/le-papillon-ivre/', DATE '2026-07-04'),  -- LE PAPILLON IVRE
  ('d8e9bb3e-fb19-44ba-82db-06dc388f605e', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/mamo-sb/', DATE '2026-07-04'),  -- MAMO ST BARTH
  ('3140f245-1a6a-4f3c-83fe-d0c225fe1351', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/nyama/', DATE '2026-07-04'),  -- NYAMA ST BARTH
  ('d4025441-da92-4958-b16e-277b789e701c', 1, 'https://www.access.sb/en/st-barts/restaurants/lunch/ticorail/', DATE '2026-07-04'),  -- TI'CORAIL
  ('1c44cb21-1f75-48b3-94d5-660e2ca3ea40', 1, 'https://www.access.sb/en/st-barts/services/sushi-delivery/yosushimania-sb/', DATE '2026-07-04'),  -- YO SUSHI MANIA
  ('d5c57172-e35f-44b0-9c11-63838a51ea12', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/les-bananiers/', DATE '2026-12-25'),  -- LES BANANIERS
  ('beb20810-0e58-492c-a107-497af4315ce1', 0, 'https://www2.luxuryhomes-stbarth.com/contact/', DATE '2026-12-25'),  -- an estate agency at the same address prints it as its own
  ('0eed1de5-4de5-4105-afeb-6e62f54bef44', 0, 'https://www.directory-saintbarth.com/fr/categorie/bijouterie-joaillerie-horlogerie', DATE '2026-01-30')  -- listed under its owner's name
  ) v(org_id, own_no, source_url, read_on)
  JOIN public.organizations o ON o.id = v.org_id::uuid
 WHERE o.phone IS NOT NULL AND coalesce(v.source_url, o.website) IS NOT NULL;

INSERT INTO island.place_about (org_id, about, source_url, read_on)
SELECT o.id, v.about, o.metadata->>'description_source', left(o.metadata->>'description_at', 10)::date
  FROM (VALUES
  ('d8064ea5-0825-4e3b-b037-8ddb3daad224', 'Watersports on Saint-Jean beach, in business since 1983.'),
  ('8f4e4598-92e3-41a0-a5e1-8a899316f9e6', 'Guided jet-ski excursions around St Barth.'),
  ('6109d5ad-e6b2-45db-831b-9e1d9df0d45f', 'Half-day and full-day catamaran excursions around St Barth, with a skipper.'),
  ('f38108ff-a7a4-4287-8f36-7c9e7147ff32', 'Private scuba diving trips on a 15-metre catamaran.'),
  ('092a773d-833f-4809-9419-ce78aa4f1095', 'Guided scuba diving in small groups.'),
  ('6da5bad4-5459-48f7-a7c3-eead7703f381', 'Scuba diving with accredited instructors in the marine reserve.'),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 'Boat rental with a skipper, and private transfers by boat.'),
  ('ace36a12-e54b-45db-aee9-cddc88664695', 'Rents electric water toys (Fliteboard, Seabob, Seawing), crystal paddleboards, kayaks and tubes.'),
  ('8c1bbc34-d0fe-4673-831d-3d921bf1fa8c', 'Massages by a licensed masseur-physiotherapist and a team of therapists.'),
  ('bd5b9629-ae01-4a68-ac5d-f03f7c3c7092', 'Museum of the island''s history and heritage.'),
  ('c290d572-96bb-412a-8285-77f065e70367', 'Grocery with meat, seafood, cheese, charcuterie, dairy, pantry goods and spirits. It delivers.'),
  ('ae5866de-87b6-4ecc-92d0-d833e63381bd', 'Wine cellar, cheese, charcuterie and tapas at Villa Créole in Saint-Jean, with live music evenings.'),
  ('0f010415-5913-4fcd-b2a1-c2959ffe80ee', 'Wine and spirits shop, with bottles from France and elsewhere.'),
  ('00d2f838-b103-406a-8dda-bf98e0d35f03', 'Hotel and restaurant looking over the lagoon.'),
  ('caa764f3-02cb-4005-a5c1-2a1a66659809', 'Resort of 12 beachfront and ocean-view villas on Saint-Jean beach.'),
  ('79a75e64-12b0-4523-8859-8687b49970f4', 'Family-run hotel with 10 rooms in Gustavia, opposite the ferry to St Martin.'),
  ('bffbd280-7a54-4fed-a83c-68fd628e555d', 'Eco-lodge with private lodges near Saline beach.'),
  ('49ed450a-0476-4296-9e54-2203deb08246', 'French and Pan-American restaurant in Gustavia, with nightly DJ sets.'),
  ('9765ec3d-2879-41b3-afe2-cd65fa1789d4', 'Restaurant, café, juice bar and cocktail bar. Also take-out, delivery and catering.'),
  ('fe783426-1726-4aba-b0ed-1d5bc398f107', 'Restaurant with music, and sister restaurants in Saint-Tropez and Biarritz.'),
  ('c691e1f6-516a-460b-a2a6-0ed7b2de5215', 'Organic-milk gelato shop in Gustavia.'),
  ('a5a32676-9a83-4a9a-8a56-89ad7a0feecc', 'Beach club and hotel with rooms, suites and a villa.'),
  ('757e6418-7944-44ba-afe4-50eaa2a52c11', 'Restaurant at Hotel Christopher, on Pointe Milou.'),
  ('2d9041c2-4130-4d92-8ce6-8933220a8dbd', 'Restaurant and bar on the bay of Saint-Jean serving world cuisine.'),
  ('85e5ccfd-e283-4790-a42b-c113f6ae5322', 'Rooftop facing the harbour, with food to share and rum cocktails.'),
  ('ffe8a308-e573-4d08-b710-497d1643d833', 'Italian restaurant in Gustavia, open since 2008.'),
  ('95f8678e-ea96-468e-adbd-8a45bf77f3d5', 'French Mediterranean restaurant.'),
  ('2967c13a-8067-42ac-8562-a4376d955fcd', 'Beach club in Saint-Jean run by the Gyp Sea Hotel.'),
  ('2d45610f-964a-4432-b492-d654e908f837', 'Boutique selling fashion and lifestyle pieces.'),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 'Boutique selling bags and shoes from several fashion brands.'),
  ('c64cb065-77eb-4198-8aeb-07e131758546', 'French swimwear and lingerie brand founded in 1968. Also resortwear and loungewear.'),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 'Watch and jewellery shop, one of nine in the Caribbean.'),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 'French swimwear and beachwear label: one-piece and two-piece swimsuits and beach outfits.'),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 'Concept store selling men''s swimwear and menswear, sunscreen, perfume, jewellery and caps.'),
  ('66a9763f-4ddf-4e9a-af00-b721ef19ab9c', 'Perfume shop: fragrances, skincare and make-up from brands such as Dior, Guerlain, Hermès and Yves Saint Laurent.'),
  ('d858017e-27d3-4d07-a115-0e795ec6b6ae', 'Boutique selling women''s resortwear: dresses, skirts, tops, cover-ups and pants.'),
  ('3cb50267-8b37-43a2-a769-1a95732b1d5d', 'Decorative objects in shagreen (stingray skin), mother-of-pearl and rare materials, since 1997.'),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 'Boutique selling fashion and lifestyle goods.'),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 'Women''s ready-to-wear from a Paris and St Barth fashion house.'),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 'Mid-century furniture, a modern and contemporary art gallery and interior design, in Gustavia.'),
  ('8a3553b7-ade9-4169-ac2d-23085f2a9568', 'Handbags, small leather goods, luggage, shoes and ready-to-wear.'),
  ('30069434-967c-46b5-bc9f-8924f6834eb8', 'Shoes, leather goods and accessories from brands such as Saint Laurent, Gucci and Jimmy Choo.'),
  ('9aff9295-029b-4192-9ebb-eb692a052782', 'Jewellery made from natural seeds.'),
  ('314ba529-e949-4946-8107-721a94426c17', 'Italian beachwear brand: swimwear and casual clothes.'),
  ('360d5faf-e871-4402-96a9-47f998401299', 'Swiss watches and jewellery.'),
  ('5ac3d5f5-50c1-4942-9515-c46fd2e7816c', 'Swimsuits for women and men, beach accessories, towels and bags.'),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 'Women''s and children''s summer clothes: shirts, tops, dresses, tunics and jumpsuits.'),
  ('3360b1e8-b510-4f99-ab06-6bcc46a6ecb8', 'Swiss watchmaker.'),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 'Swim shorts, swimwear and summer clothes for the whole family.'),
  ('2ec375cc-d63f-45f2-b1aa-4fa32af6c3ed', 'Clothes and accessories in a nautical style.'),
  ('1e4cb28a-9a02-4cd6-b8bd-35b10350f95d', 'Contemporary art gallery, with another in New York.')
  ) v(org_id, about)
  JOIN public.organizations o ON o.id = v.org_id::uuid
 WHERE o.metadata->>'description_source' IS NOT NULL AND o.metadata->>'description_at' IS NOT NULL;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['place_phone_check', 'place_about'] LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END $$;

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
  LEFT JOIN island.place_about a ON a.org_id = r.org_id;

COMMENT ON VIEW public.v_island_place IS
  'Concierge app place directory: restaurants, shops, hotels, groceries and activities with address-grade points and public links. '
  'Kinds from island.place_kind_rule, exceptions from island.place_member. phone (E.164) is the business''s own line or null, '
  'contact_read_on the day it was read (without a phone, the day the address was read). No email or owner fields.';

REVOKE ALL ON public.v_island_place FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_place TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_place RESET (security_invoker);
