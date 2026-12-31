-- 142 more St Barth villas get a photo in the app, and a villa opens on its pool or view instead of a bathroom.
--
-- WHY. 273 of the 600 villas in v_unit_listing had no photo on 2026-12-30. Sibarth lists 154 of them and property_images
-- already holds its pictures, but as originals of up to 12,288 px and 49 MB. Its own pages show visitors smaller copies named
-- after the picture's proportions (<name>-1600x1067.avif), so an address can be built once the original's size is known.
-- The 327 villas that did have photos had four faults: 79 opened on a room by the agency's own label (eight on a bathroom, by
-- eye), three adverts for Eden Rock's services stood in up to 134 galleries, 94 Le Barth galleries showed one picture twice,
-- and 21 addresses no longer load, two of them a first photo.
--
-- WHAT.
--   island.photo_size      how an agency's server names its phone-sized copies, one row per address shape. No row, no photo.
--   island.photo_word      what a room label or a file name says a picture shows; the lowest step that matches decides.
--                          It reads names only, never a picture: for the order, and to drop plans and icons.
--   island.photo_address   what we know of one stored address (by md5): the original's pixels, or that it is left out: gone, or too heavy.
--   island.villa_photo     the answer: up to 12 photos per villa, from one listing, with the site to credit.
--   public.island_fold_villa_photos()   writes villa_photo from property_images, once a day after the morning landing.
--   public.v_unit_listing  same 13 columns; its photo columns now come from villa_photo by key.
-- First photo: what a name says is outside, a pool or a view; else the agency's own first; a bathroom only when there is
-- nothing else. An agency that marks exactly one picture as its cover keeps it when the name says nothing (Eden Rock, 42
-- villas; by eye 39 of those covers are outside). The rest keeps the agency's order.
-- WIMCO refuses the request and Airbnb is never shown: neither has a photo_size row, and a constraint keeps Airbnb out.
-- Rows of property_images are not touched. Contract: supabase/sql/test_island_villa_photo_kept.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

CREATE TABLE island.photo_size (
  host     text NOT NULL REFERENCES island.host (code) CHECK (host <> 'airbnb'),
  address  text NOT NULL,
  from_px  integer NOT NULL CHECK (from_px >= 0),
  wide_px  integer NOT NULL CHECK (wide_px BETWEEN 800 AND 2000),
  wide     text NOT NULL,
  small_px integer NOT NULL CHECK (small_px BETWEEN 300 AND 1000),
  small    text NOT NULL,
  PRIMARY KEY (host, address, from_px)
);
COMMENT ON TABLE island.photo_size IS
  'How an agency''s own server names the smaller copies of its photos: one row per host, address shape and least width of the original. Rows come by migration. A host without a row shows no photo in the app.';
COMMENT ON COLUMN island.photo_size.address IS 'Regular expression the whole stored address must match.';
COMMENT ON COLUMN island.photo_size.from_px IS 'The original must be at least this wide (0: any, also unknown); the largest that fits is used.';
COMMENT ON COLUMN island.photo_size.wide IS 'regexp_replace() replacement for the large copy; {h} becomes the height of a copy wide_px wide.';
COMMENT ON COLUMN island.photo_size.small IS 'The same for the small copy of a list row, small_px wide.';

CREATE TABLE island.photo_word (
  step  smallint PRIMARY KEY,
  shows text NOT NULL CHECK (shows IN ('no photo', 'bathroom', 'bedroom', 'outside', 'inside')),
  words text NOT NULL
);
COMMENT ON TABLE island.photo_word IS
  'What an agency''s room label or file name says a photo shows, matched in order of step on plain lower-case words. Reads names, never pictures; orders the photos of a villa and drops plans, icons and policies.';

CREATE TABLE island.photo_address (
  address_md5 text PRIMARY KEY CHECK (address_md5 ~ '^[0-9a-f]{32}$'),
  width       integer CHECK (width > 0),
  height      integer CHECK (height > 0),
  left_out_at timestamptz,
  basis       text NOT NULL CHECK (length(btrim(basis)) >= 10),
  CHECK ((width IS NULL) = (height IS NULL)),
  CHECK (width IS NOT NULL OR left_out_at IS NOT NULL)
);
COMMENT ON TABLE island.photo_address IS
  'What is known of one photo address in property_images, by md5 of the address: the original''s pixel size where the row has none, or since when the app leaves it out and why (basis): its copies no longer load, or weigh too much for a phone. Keyed by address because the loaders delete and rewrite their rows.';

CREATE TABLE island.villa_photo (
  villa_id    uuid PRIMARY KEY REFERENCES island.villa (id) ON DELETE CASCADE,
  property_id uuid NOT NULL REFERENCES public.properties (id) ON DELETE CASCADE,
  site        text NOT NULL CHECK (site ~ '^[a-z0-9.-]+\.[a-z]{2,}$' AND site !~ 'airbnb'),
  photos      text[] NOT NULL CHECK (cardinality(photos) BETWEEN 1 AND 12 AND array_position(photos, NULL) IS NULL),
  photo_thumb text NOT NULL,
  first_shows text,
  changed_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE island.villa_photo IS
  'The photos the app shows for a villa: up to 12 phone-sized addresses from one listing, the best first, and the site to credit. Written only by island_fold_villa_photos(); read through v_unit_listing.';
COMMENT ON COLUMN island.villa_photo.first_shows IS 'What the first photo''s label or file name says it shows (island.photo_word); NULL when they say nothing.';

ALTER TABLE island.photo_size ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.photo_word ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.photo_address ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.villa_photo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.photo_size, island.photo_word, island.photo_address, island.villa_photo FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.photo_size, island.photo_word, island.photo_address, island.villa_photo TO service_role;

INSERT INTO island.photo_size (host, address, from_px, wide_px, wide, small_px, small) VALUES
  -- Eden Rock resizes on request. Its PNGs are icons, plans and drawings.
  ('edenrock', '^https://www\.edenrockvillarental\.com/media/.+\.(jpe?g|webp)$', 0, 1200, '\&?width=1200&quality=75', 400, '\&?width=400&quality=70'),
  -- Le Barth has a large_ copy only of pictures wider than 1000 px; a narrower one is shown as it is.
  ('lebarth', '^(https://backend\.lebarthvillas\.com/uploads/)([^/]+)$', 1001, 1000, '\1large_\2', 500, '\1small_\2'),
  ('lebarth', '^(https://backend\.lebarthvillas\.com/uploads/)([^/]+)$', 750, 1000, '\&', 500, '\1small_\2'),
  -- Sibarth: every picture has a 1600 and an 800 px copy, also when the original is smaller (13,202 names checked on its pages).
  ('sibarth', '^https://cms\.sibarth\.com/api/villa_images/file/([^/]+)\.\w+$', 1, 1600, 'https://sibarth.com/assets/villa_images/\1-1600x{h}.avif', 800, 'https://sibarth.com/assets/villa_images/\1-800x{h}.avif');

INSERT INTO island.photo_word (step, shows, words) VALUES
  (1, 'no photo', '( floor)? plans? | (policy|policies|logos?|icons?|maps?|removebg|brochure|certificate|placeholder|top down) '),
  (2, 'bathroom', 'bath ?room| (baths?|bathtub|showers?|douches?|toilets?|wc|powder|sdb|lavabo|vanity|washroom|restroom|salles? de bains?|salle d eau|en ?suite) '),
  (3, 'bedroom',  'bed ?room| (beds?|chambres?|suites?|bunks?|master|dortoir|guest ?rooms?|kids ?rooms?) '),
  (4, 'outside',  'out ?door| (outsides?|outisde|exteriors?|exterieure?s?|terr?ass?es?|terraces?|decks?|gardens?|jardins?|patios?|verandas?|pergola|gazebo|balcony|balconies|balcon|aerial|aerien|aerienne|drone|dji|facades?|sunbeds?|loungers?|transats?|barbecue|bbq) '),
  (5, 'inside',   ' (living|livingroom|lounge|salons?|sejour|kitchen|kitchenette|cuisine|dining|dinning|diningroom|salle a manger|office|bureau|gym|fitness|cinema|theater|theatre|tv|laundry|closet|dressing|entrance|entree|hallway|hall|stairs?|staircase|escalier|cellar|interiors?|interieure?s?|inside|indoors?|bar|library|massage|spa|sauna|hammam|games?|gaming|billiard|breakfast|table|details?|decoration|staff|parking|garage|mezzanine|media|rooms?) '),
  (6, 'outside',  ' (pools?|poolside|piscines?|swimming|infinity|jacuzzi|hot ?tub|views?|vues?|seaview|panorama|panoramic|panoramique|sunsets?|sunrise|beach|beachfront|plage|ocean|oceanfront|sea|seafront|bay|lagoon|horizon|landscape) ');

INSERT INTO island.photo_address (address_md5, width, height, basis)
SELECT x.m, x.w, x.h, 'Sibarth original: pixels from its villa page or the picture''s own header, read 2026-12-30'
  FROM (VALUES
  ('02a8d5711f4b61d3cd26c8fc136d0b85',6000,4000), ('03b65268b0610e8adf989cb95e8df450',8256,5504), ('0414129e7a7707e90633606c4e06b68e',4032,2268),
  ('045cd68e565bcf9d813886acaa99a908',1400,933), ('06f9d165054c3e68f8a4f3547f632572',7328,4891), ('080146378ea3ab46c5605230a24925a2',3841,2556),
  ('08036260696ab6428df7c06b668cd525',7360,4912), ('0847643232f0ea5d489f00cddce4e490',5760,3840), ('0abba48950850b813fe45813c7fa64c2',1348,899),
  ('0b4600ac376094e272d0dc728183683a',5760,3840), ('0c0c9c818ac111a3c4aeae3f4ed25d42',6750,4205), ('0da13333a02b5b02522e0ddf34071e77',5973,3987),
  ('0e428ee0bdc56fdaf4d4c3dd9e9b068d',4953,3302), ('104a26e339feffa875fb22a444019b66',1920,1280), ('117b880f14fbd536ec4b42dd936d01c6',6960,4640),
  ('1546c5f55a1707a07470ff8d95fb74ed',5333,3000), ('16068990581f5218ade90a1cc4e291bd',4928,3280), ('183a17381fb9d9220813a9d13253cad6',1348,899),
  ('1adbf3735cb28c5756a45a7fbd5685f6',5038,3359), ('1b220b16c6e8f19324d5176baff586d5',1920,1280), ('1bc3a57964be3d2f572f81faf07a8359',8256,5504),
  ('1bcdd1b8ff2e595ed87d392c1f59e950',7504,5003), ('1d03df6df2116ff2fbf9d6549d435a8d',5472,3648), ('1e6574baf698cbeae2e611be19415fdb',1400,935),
  ('1f9f79739de4c96a0a49fae7255b2f84',1920,1280), ('21214dc43f92142785b7ac67f836ac6e',4252,2835), ('2338ceb87397f263412553ce31c7870b',2500,1667),
  ('240c52dca219c8eb94c6cbc62a5eb5a7',3495,2180), ('285d80830f6121334186eb79a574251e',1200,800), ('28f933ccd673bd3a0fedee55a1da26f6',7922,5281),
  ('2a40e7a3675b0336daea6b5fa499dc38',1200,800), ('2b986ff122969bbe707839594a884c17',1920,1280), ('2c57db1296c9941cacae8e5b24c571a8',2500,1669),
  ('2d1fce01e278d9096566ec488c4481fc',4000,2666), ('301693348db03db39027f90c1b73a484',2000,1333), ('38bfc8bf39ec57006b0557d5c04148be',8256,5504),
  ('3d6c3ce8be128c02e93eebeee1047e1b',5779,3853), ('3fd8c7b49c20a0df17312b6baa53e25a',5956,3963), ('4057c5098ff0af3120562624fb483196',1600,1067),
  ('43b14533702bf3a2d990eea6baceb97c',2104,1400), ('44d4ce20ca0885d2241f1017195aa1b6',1920,1280), ('44e2c27059fd9f5883c4931313e75f24',5472,3648),
  ('45f2a6257855a9980b120e8acb9dd9be',4928,3280), ('478d4036b8e276bbbc966ccc6837c945',5624,3749), ('49aaf0206bee4d75ab33ddb32e213803',1619,1080),
  ('4e63939c5f6958d058a9f7bf0d898e3f',1280,855), ('516b416671a2578ded1b09aebe809406',1400,933), ('527e9f76776533fec807b241c98161a9',1500,1000),
  ('52aab6f71d3ab7eb1993290f07d1249a',4128,2752), ('54c9ba3bd2a4ec0d3486d0af0cb1978e',4928,3280), ('55a8cdc9731435491b1c6ae33b7ec33a',8256,5504),
  ('5b1ce2f253a9e8714587ef55c879eb96',8256,5504), ('5b2f43cd5a777b91a939e3edaa22918d',2400,1597), ('5b6cb10ef5df7ea9b3152b5740ef2679',2104,1400),
  ('5cff4e4c5b866117903326390095a274',5656,3771), ('5e16af923d416ef21b2cd9fb48dac3d1',1400,933), ('61dcba0ff5ad44396d6cfba909ca7b0c',7360,4912),
  ('61f533781e47c0c20f2f065586d041f5',1400,933), ('63647ae1282d7c74d69de5ce396feb06',2400,1600), ('653d81d2e684228b6ddcbf22dd71f5e7',6026,4009),
  ('65a1befbe060d8a153138c966dfc452c',6000,4000), ('65e5401fbefc3a2c17ee169d962f2449',4259,2832), ('67594d55995190587e9d33f299e60449',1125,697),
  ('67d150a97f9a74bd052f5961e4f5e4f5',3992,2992), ('6cb7fdfe55aac35aaad6b609a424342f',2500,1668), ('6f52c617821ad34def4aa08086de3644',1348,899),
  ('6fd5b642feb3adf52fbaa9291f46b5b3',6000,4000), ('728d04bfcd0872db357cfccf4a109ec9',8256,5504), ('7572e293b0b2f51966ce6580d11838f3',4000,3000),
  ('75c8a7218ad682984960776709fb3836',5902,3927), ('7641626853a8cbd388ec03c62f87de6e',8256,5504), ('775aa4f23b5eab787a5cdd3ac4d157e8',1920,1280),
  ('7849195336109df32236416c1ebca77c',4500,3000), ('7abf4cb138dd8c29a7f8c393543b4d67',8000,6154), ('7cd45a1ae3d9d4c0b7a7d7010ad882f3',6068,3413),
  ('7e286790835e4eb37f2a47de99ec7d58',1920,1280), ('7f53eefd213a7053b34ab725e79daabd',1920,1280), ('85e572b15630bc14bad824439139bf93',5760,3840),
  ('86632b1bf263fd54d31cb0ea3e105490',1200,800), ('88576999803954cc6a2dcd1ec398d0e8',1920,1280), ('8929d19090617d293c7a3ff696b0379e',3863,2170),
  ('8ad376978b5d8df7349f87c8136fa682',3216,2136), ('8b3e38a7873c3b448e4281c66d0bc921',5333,3000), ('8b64796eebfc97082d7d7f193f51d823',5333,3000),
  ('8e5dc7992d8d8c2936074581c8f68581',5760,3840), ('912e421a1bcef4b0ba82eb9d9a43b186',2739,1800), ('9139624c01873132e379b106f1c7e3a5',2566,1916),
  ('922dfffbe58ce100a8d9f5b1d5efb04d',1804,1200), ('944bcb5f48a766f175cf730679e998fd',8256,5504), ('98e4d9f6ddb948521b08a55b8b2ff102',1920,1280),
  ('9a10484361dfba3baa4114290f4aa56c',5015,3269), ('9bbb654d2426419e3e384c970c0ed43f',4928,3280), ('9c03bb7be4f3098d28fe4d34f0934a61',7360,4912),
  ('9c90d21f89af9926a6dcca3535bc726e',2000,1500), ('9fd13b0f3a537e484fc705a13bd1c970',4961,3307), ('a63f71db899ec21b5f20170a79eea7c3',4928,3280),
  ('a6ae3127511588388a3a1ebb44f9e077',1400,933), ('a716be1910d3c574a0199d72c1d555fe',1200,797), ('a77084ba08df59050d990f6b5585be90',2285,1500),
  ('a91637dea96ddc62b7e82580410b0a82',1400,933), ('a9d61c0e06b933dbe5f81a24c039e740',1280,960), ('aff8a9ba8cc5d11c67b696bc06755205',8256,5504),
  ('b1961e248f17f8375d1db7ee216eda81',8000,5405), ('b1a851ab88c461350c0689f0ea3e6fb7',1348,899), ('b44b2def025349616b9ab1e5a262b1be',6243,4162),
  ('b7c6760d395a4d280ae1c6d8596e82f9',5967,4080), ('b81971097fe30946cf4074966cc43d35',1348,899), ('baa08ba2563e4585fee87e5875877cbd',10666,6000),
  ('bec39ab760a98666f7aac83230293bab',1200,800), ('c25ba7aaf2f73c8480816a2aa7d47802',1920,1280), ('c8189de094f82ac8ccdbc93b0fad6a9b',4024,2683),
  ('c99e6dc08ebc6f0172ab79884214a7e8',5333,3000), ('cb17fc47b41d3baf7ed6d00c4f537274',2000,1500), ('cb2e5bee0da864b4b0ed70a11287fba4',1348,757),
  ('cc685f34ad4a9e2b689a7d0ad6f2f432',1200,797), ('ce287e97767d06fcab44f36bce49a72c',12288,6912), ('d01403bef8b152f6b8a253d7f7e58367',2400,1597),
  ('d01ccbd04be7ec91f3681ae353105454',2400,1597), ('d06a5b6fc037734df99e35ce2bdae19b',1200,799), ('d1de42b2d42acb098d7c59c7b7c98c31',2000,1333),
  ('d72a415b9eac44064c91979534ab7e2c',1200,800), ('d94c90715669b2dc34033dd002500836',1920,1280), ('d9a1a4618a1f3bdf1fa129c9124797e0',2000,1333),
  ('dad9d3081a8d99026fad40dc6d8d6cc2',1920,1280), ('db354f37357029becf41688cf28d9512',8256,5504), ('dc28cb82d75c1852fc3072fe79386f76',2400,1597),
  ('e0bd3614a8341c1952dffd486088156b',8256,5504), ('e31696c250c05a2b6613691e70683cc8',1920,1280), ('e437da61f4f0a1f8c904768de98ec686',4729,2660),
  ('eaebd400e9a9d8d546e04c54eab7661d',5377,3585), ('eb186b8946805941846d5bc2b53c2ce2',1621,1080), ('ec08903ea5d00240149bbdcc5d7fc8d9',1280,865),
  ('ec73a282b605e8b56aecac6f78853da8',1920,1280), ('edfba801abd2cf1d503796f98da78e43',2000,1333), ('eee729a9fa5d1f276d3b6f43eb2681b6',1920,1280),
  ('f07319c5868df41c585f4323f7560e11',1400,933), ('f4565f77ed69a30551e3d1b6720a226d',4252,2835), ('f4ba526b3a6794992e370ed6e73af1a2',2000,1333),
  ('f88a87db027ce505ded56e3d3018e95b',5745,3830), ('f8e8f2a2861d1ef962d3141b8c4ca7f3',8889,5000), ('fa3b68eb9a6bb416966b6c22ad9f76ba',8256,5504),
  ('fb916e4599c7ac2759cbe0f2c69b2e35',4032,2901)
  ) x(m, w, h);
INSERT INTO island.photo_address (address_md5, left_out_at, basis)
SELECT x.m, now(), 'the agency''s server answered 404 signed out, 2026-12-30' FROM (VALUES
  ('06a2e73db05c31557d7f2148363a9d4e'), ('1624a64908931fa16ba2c3b789700123'), ('19e9b3c8012dff5d0200e703d684f184'), ('26500822235d65726efb0a851eacbd4a'),
  ('48fe5068f0e9c2dd2a3ec09623001e27'), ('4c457c582d11e67bfbbc5f2c82a16ba6'), ('712424e711ea12226f253060d0b65497'), ('7794d0a71f55cf6d3e82f3dd02a6358d'),
  ('824a0a6bc1757d1a98e2ab6c9da44593'), ('85f53e43ca4e6b1c665c9825d0fd6eeb'), ('8e2d9c590ccf3065a7763d26c3280d0c'), ('8f23879cae28fa34c631a1d63b4ffe49'),
  ('a41e190c0b6ffafe7242edd4960ad551'), ('be21ff5a8c394e6e4008572b345f2912'), ('d4ff6de9ee541fd4f1f8ec64720dffa4'), ('d910e715b299aaaaa990168c3c091087'),
  ('e2732430298dbfacdf5bbc02c51aa23b'), ('ea1e6ad87b983a2effbd48d3e45a46e2'), ('ea605c294af264ee185a9f8d3ae88587'), ('f1aba264f9e78e7b1de49af7bcba65c1'),
  ('fa4d19929a2f408484e46f5b5f7faf92')
  ) x(m);
UPDATE island.photo_address SET left_out_at = now(), basis = 'its smallest copy weighs 149 kB, a list row allows 120; 2026-12-30'
 WHERE address_md5 = '240c52dca219c8eb94c6cbc62a5eb5a7';

CREATE FUNCTION public.island_fold_villa_photos(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_before int; v_after int; v_changed int; v_removed int;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_villa_photos', true);
  DROP TABLE IF EXISTS pg_temp._held, pg_temp._single, pg_temp._said, pg_temp._shown;

  -- every photo of a villa's current listings that its agency serves at phone size and that still loads
  CREATE TEMP TABLE _held ON COMMIT DROP AS
  SELECT lv.villa_id, v.canonical_name AS called, lv.property_id, p.listing_host AS host, i.url, i.category, s.wide, s.small,
         regexp_replace(regexp_replace(i.url, '^.*/', ''), '\.\w+$', '') AS file,
         row_number() OVER (PARTITION BY lv.property_id ORDER BY i.is_primary DESC NULLS LAST, i.sort_order, i.id) AS stored_place,
         count(*) OVER (PARTITION BY lv.property_id) AS stored,
         count(*) FILTER (WHERE i.is_primary) OVER (PARTITION BY lv.property_id) AS covers
    FROM island.listing_villa lv
    JOIN island.villa v ON v.id = lv.villa_id AND v.superseded_by IS NULL
    JOIN public.properties p ON p.id = lv.property_id
    JOIN public.property_images i ON i.property_id = lv.property_id
    LEFT JOIN island.photo_address a ON a.address_md5 = md5(i.url)
   CROSS JOIN LATERAL (SELECT coalesce(i.width, a.width) AS w, coalesce(i.height, a.height) AS h) px
   CROSS JOIN LATERAL (
     SELECT replace(regexp_replace(i.url, z.address, z.wide), '{h}', coalesce(round(z.wide_px * px.h::numeric / px.w)::text, '{h}')) AS wide,
            replace(regexp_replace(i.url, z.address, z.small), '{h}', coalesce(round(z.small_px * px.h::numeric / px.w)::text, '{h}')) AS small
       FROM island.photo_size z
      WHERE z.host = p.listing_host AND coalesce(px.w, 0) >= z.from_px AND i.url ~ z.address
      ORDER BY z.from_px DESC
      LIMIT 1
   ) s
   WHERE lv.superseded_by IS NULL AND a.left_out_at IS NULL AND strpos(s.wide || s.small, '{h}') = 0;
  ANALYZE _held;

  -- a picture on three or more villas' pages is an advert or a logo; one stored twice under the same name counts once
  CREATE TEMP TABLE _single ON COMMIT DROP AS
  SELECT o.* FROM (
    SELECT h.*, row_number() OVER (PARTITION BY h.property_id, CASE WHEN length(t.stem) >= 8 THEN t.stem ELSE h.url END ORDER BY h.stored_place) AS twin
      FROM _held h
     CROSS JOIN LATERAL (SELECT lower(regexp_replace(h.file, '_[0-9a-f]{10}$', '')) AS stem) t
     WHERE h.url NOT IN (SELECT m.url FROM _held m GROUP BY m.url HAVING count(DISTINCT m.villa_id) > 2)
  ) o WHERE o.twin = 1;
  ANALYZE _single;

  -- one listing per villa, so one credit covers the gallery. A full gallery stays with the agency it has now.
  -- Then the room label and the file name as plain words, without the villa's own name, and what they say.
  CREATE TEMP TABLE _said ON COMMIT DROP AS
  WITH chosen AS (
    SELECT DISTINCT ON (c.villa_id) c.villa_id, c.property_id
      FROM (SELECT s.villa_id, s.property_id, max(s.stored) AS stored, count(*) AS n FROM _single s GROUP BY 1, 2) c
      LEFT JOIN island.villa_photo was ON was.villa_id = c.villa_id AND was.property_id = c.property_id
     ORDER BY c.villa_id, least(c.n, 12) DESC, (was.villa_id IS NOT NULL) DESC, c.stored DESC, c.property_id
  )
  SELECT s.villa_id, s.property_id, s.host, s.wide, s.small, s.stored_place, s.covers,
         (SELECT d.shows FROM island.photo_word d WHERE q.label ~ d.words ORDER BY d.step LIMIT 1) AS by_label,
         (SELECT d.shows FROM island.photo_word d WHERE q.file ~ d.words ORDER BY d.step LIMIT 1) AS by_file
    FROM chosen c
    JOIN _single s ON s.villa_id = c.villa_id AND s.property_id = c.property_id
   CROSS JOIN LATERAL (
     SELECT max(r.t) FILTER (WHERE r.k = 1) AS label, max(r.t) FILTER (WHERE r.k = 2) AS file
       FROM (SELECT x.k, replace(replace(replace(replace(w.words, own.words, ' '), ' sun bed', ' sunbed'), ' day bed', ' daybed'), ' pool table ', ' billiard ') AS t
               FROM (VALUES (1, s.category), (2, s.file)) x(k, said)
              CROSS JOIN LATERAL (SELECT ' ' || btrim(regexp_replace(translate(lower(regexp_replace(regexp_replace(x.said,
                  '(?=[a-z0-9]*[0-9])[a-z0-9]{24,}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{22,}|_[0-9a-f]{10}$', ' ', 'g'),
                  '([a-z])([A-Z])', '\1 \2', 'g')), 'àâäáãåéèêëíîïìóôöõòúûüùçñ', 'aaaaaaeeeeiiiiooooouuuucn'), '[^a-z]+', ' ', 'g')) || ' ' AS words) w
              CROSS JOIN LATERAL (SELECT CASE WHEN length(s.called) > 2 THEN ' ' || btrim(regexp_replace(translate(lower(s.called),
                  'àâäáãåéèêëíîïìóôöõòúûüùçñ', 'aaaaaaeeeeiiiiooooouuuucn'), '[^a-z]+', ' ', 'g')) || ' ' ELSE '~' END AS words) own) r
     OFFSET 0
   ) q;
  ANALYZE _said;

  CREATE TEMP TABLE _shown ON COMMIT DROP AS
  WITH placed AS (
    SELECT s.*, CASE WHEN 'bathroom' IN (s.by_label, s.by_file) THEN 'bathroom' ELSE coalesce(s.by_label, s.by_file) END AS shows,
           row_number() OVER (PARTITION BY s.villa_id ORDER BY s.stored_place) AS place
      FROM _said s
     WHERE s.by_label IS DISTINCT FROM 'no photo' AND s.by_file IS DISTINCT FROM 'no photo'
  ), led AS (
    -- the agency's one marked cover when its name says nothing, then what a name says is outside, a bathroom last
    SELECT l.*, row_number() OVER (PARTITION BY l.villa_id ORDER BY
             CASE WHEN l.place = 1 AND l.covers = 1 AND l.shows IS NULL THEN 0 WHEN l.shows = 'outside' THEN 1 WHEN l.shows = 'bathroom' THEN 3 ELSE 2 END,
             l.place) AS lead
      FROM placed l
  ), seated AS (
    SELECT l.*, row_number() OVER (PARTITION BY l.villa_id ORDER BY (l.lead = 1) DESC, l.place) AS seat FROM led l
  )
  SELECT s.villa_id, s.property_id, regexp_replace(h.domain, '^(www2?|fr|booking)\.', '') AS site,
         array_agg(s.wide ORDER BY s.seat) AS photos, max(s.small) FILTER (WHERE s.seat = 1) AS photo_thumb,
         max(s.shows) FILTER (WHERE s.seat = 1) AS first_shows
    FROM seated s
    JOIN island.host h ON h.code = s.host AND h.domain IS NOT NULL
   WHERE s.seat <= 12
   GROUP BY s.villa_id, s.property_id, h.domain;

  SELECT count(*) INTO v_before FROM island.villa_photo;
  SELECT count(*) INTO v_after FROM _shown;
  -- a half-loaded property_images must not empty the app
  IF v_after < v_before * 0.9 AND p ->> 'accept_fewer' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'island_fold_villa_photos: % villas have photos now, this run finds only %; nothing was changed', v_before, v_after;
  END IF;

  INSERT INTO island.villa_photo AS k (villa_id, property_id, site, photos, photo_thumb, first_shows)
  SELECT o.villa_id, o.property_id, o.site, o.photos, o.photo_thumb, o.first_shows FROM _shown o
  ON CONFLICT (villa_id) DO UPDATE SET property_id = EXCLUDED.property_id, site = EXCLUDED.site, photos = EXCLUDED.photos,
     photo_thumb = EXCLUDED.photo_thumb, first_shows = EXCLUDED.first_shows, changed_at = now()
   WHERE (k.property_id, k.site, k.photos, k.photo_thumb, k.first_shows)
         IS DISTINCT FROM (EXCLUDED.property_id, EXCLUDED.site, EXCLUDED.photos, EXCLUDED.photo_thumb, EXCLUDED.first_shows);
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  DELETE FROM island.villa_photo k WHERE NOT EXISTS (SELECT 1 FROM _shown o WHERE o.villa_id = k.villa_id);
  GET DIAGNOSTICS v_removed = ROW_COUNT;
  RETURN jsonb_build_object('villas', v_after, 'changed', v_changed, 'removed', v_removed, 'before', v_before);
END
$$;
COMMENT ON FUNCTION public.island_fold_villa_photos(jsonb) IS
  'Fold: island.villa_photo from property_images, photo_size, photo_word and photo_address (changed villas only). Refuses to drop more than a tenth of the villas unless {"accept_fewer": true}. Daily by pg_cron island-fold-villa-photos. service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_villa_photos(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_villa_photos(jsonb) TO service_role;

-- the first fold, held against the view as it stands: no villa may lose its photos
DO $first$
DECLARE v_lost text;
BEGIN
  PERFORM public.island_fold_villa_photos();
  SELECT string_agg(l.unit_id, ', ' ORDER BY l.unit_id) INTO v_lost
    FROM public.v_unit_listing l
    JOIN island.villa v ON v.villa_key = l.unit_id
   WHERE l.photo_thumb IS NOT NULL AND NOT EXISTS (SELECT 1 FROM island.villa_photo k WHERE k.villa_id = v.id);
  IF v_lost IS NOT NULL THEN RAISE EXCEPTION 'villas that would lose their photos: %', v_lost; END IF;
END
$first$;

CREATE OR REPLACE VIEW public.v_unit_listing AS
SELECT v.villa_key AS unit_id,
       v.canonical_name AS name,
       initcap(replace(v.area, '-', ' ')) AS area,
       v.bedrooms::int AS bedrooms,
       ag.guests,
       pic.photos[1] AS lead_image,
       pic.site AS lead_image_source,
       ag.listed_by,
       NULL::uuid AS org_id,
       ag.listed_by_org_ids,
       ag.listed_by_hosts,
       pic.photos,
       pic.photo_thumb
  FROM island.villa v
  LEFT JOIN LATERAL (
    SELECT array_agg(DISTINCT coalesce(h.name, p.listing_host)) AS listed_by,
           array_agg(DISTINCT h.organization_id) FILTER (WHERE h.organization_id IS NOT NULL) AS listed_by_org_ids,
           array_agg(DISTINCT p.listing_host) AS listed_by_hosts,
           max((SELECT max(s.said::int) FROM (VALUES (p.specs ->> 'capacity'), (p.specs ->> 'sleeps'), (p.specs ->> 'max_guests')) s(said)
                 WHERE s.said ~ '^[1-9][0-9]?$')) FILTER (WHERE p.listing_host <> 'airbnb') AS guests
      FROM island.listing_villa lv
      JOIN public.properties p ON p.id = lv.property_id
      LEFT JOIN island.host h ON h.code = p.listing_host
     WHERE lv.villa_id = v.id AND lv.superseded_by IS NULL
  ) ag ON true
  LEFT JOIN island.villa_photo pic ON pic.villa_id = v.id
 WHERE v.superseded_by IS NULL;
COMMENT ON VIEW public.v_unit_listing IS
  'Per villa: name, area, bedrooms, how many it sleeps, up to 12 phone-sized agency photos (photos), the first of them '
  '(lead_image, and photo_thumb for a list) and the site they are on (never Airbnb), and the listing agencies as names '
  '(listed_by), organization ids (listed_by_org_ids) and host codes (listed_by_hosts). Current villas only '
  '(superseded_by IS NULL). No owner fields. The photos are kept in island.villa_photo by island_fold_villa_photos(). Reads '
  'its tables as the view''s owner: a security_invoker view in here would come back empty for guests.';

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'island-fold-villa-photos';
  PERFORM cron.schedule('island-fold-villa-photos', '49 14 * * *', $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.island_fold_villa_photos()$cmd$);
END
$job$;
SELECT public.job_registry_register('island-fold-villa-photos', 'skylar',
  'Chooses and orders the photos the St Barth app shows for each villa, so v_unit_listing reads them by key.',
  60000, 2, 0.34, interval '7 days', 0.002,
  'One run a day. It took 3.1 and 4.9 s on a copy of the 28,187 photo rows and 6,289 listing edges of production, 2026-12-30; a minute covers a cold start. A run that fails, or finds a tenth fewer villas, leaves the photos as they were.',
  'migration 20261230104700_island_villa_photo_kept', false, 3, 'supabase/migrations/20261230104700_island_villa_photo_kept.sql');

-- what this leaves undone: villas a reachable agency lists and that still show no photo
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('sbh-villas-show-a-photo', 'Every St Barth villa on the page of an agency that lets us read it shows a real photo in the app.',
   $q$SELECT count(*) FILTER (WHERE l.photo_thumb IS NULL) AS left_n, count(*) AS of_n FROM public.v_unit_listing l
       WHERE l.listed_by_hosts && ARRAY['sibarth','myvilla','corcoran','icietla','bucketlistvilla','idealstbarth','marlavillas','premier','elan','stbarthdreamvilla',
             'terredestbarth','sbhrealty','barnes','luxuryhomes-stbarth','missimmo','lebarth','edenrock','lecollectionist','realstbarth']$q$,
   'supabase/migrations/20261230104700_island_villa_photo_kept.sql')
ON CONFLICT (key) DO NOTHING;

COMMIT;
