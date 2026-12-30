-- The St Barth app's list of shops and menus answers from a kept list, with each shop's photographs, kinds of goods and the day it was read.
--
-- WHY. v_island_shelf counted 30,605 pieces for every phone that asked: 2.10 s, then 1.04 to 1.22 s, signed out on 2026-12-30. The answer is
-- 82 rows and changes when a shop is read. It also named no photograph, so the app's shop windows had nothing to show.
--
-- WHAT.
--   public.island_shelf_count         the counting query, moved out of v_island_shelf as it is live (its text: 20261230063000). Not for phones.
--   island.shelf_photo                photographs chosen by eye for a shop's window, best first. Each was loaded signed out.
--   public.island_shelf_board         the kept list, one row per shelf.
--   public.island_shelf_board_keep()  writes it twice an hour, four minutes after the partner shops' feeds are read (cron island-shelf-board).
--   public.v_island_shelf             the same six columns, then photos, kinds and read_on. It reads the kept list and nothing else.
-- A photograph shows only while a piece on that shop's shelf carries it. A shop read in the last 30 days (the five partner feeds,
-- daily) fills the places left with the first photograph of its newest pieces, one per kind of goods, the largest kinds first.
-- Without a photograph: shops whose pieces carry none, three with nothing good enough (two under 600 px, one a drawing), and four whose
-- addresses no longer load (tried 2026-12-30: Carla 86 of 86, Tawa B'Art 40 of 40, NG Creation 28 of 28, Carib Waterplay 27 of 27).
-- done_checks counts them. Contract: supabase/sql/test_island_shelf_kept.sql
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

-- Moved, not retyped, so the list keeps counting by the rule that is live. A second run stops at the name.
DO $move$
BEGIN
  EXECUTE 'CREATE VIEW public.island_shelf_count WITH (security_invoker = true) AS ' || pg_get_viewdef('public.v_island_shelf'::regclass);
END
$move$;
COMMENT ON VIEW public.island_shelf_count IS
  'Counts every public shop and menu (concierge_shelf_piece) and names the listed island place it belongs to: about 0.8 s. island_shelf_board_keep() runs it; phones read v_island_shelf.';
REVOKE ALL ON public.island_shelf_count FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.island_shelf_count TO service_role;

CREATE TABLE island.shelf_photo (
  org_id   uuid NOT NULL REFERENCES public.organizations (id) ON DELETE CASCADE,
  place    smallint NOT NULL CHECK (place BETWEEN 1 AND 9),
  on_piece text COLLATE "C" NOT NULL CHECK (on_piece ~ '^https://[^?#\s]+$'),
  shown    text NOT NULL CHECK (shown ~ '^https://[!-~]+$'),
  width    integer NOT NULL,
  height   integer NOT NULL,
  basis    text NOT NULL CHECK (length(btrim(basis)) >= 10),
  PRIMARY KEY (org_id, place),
  UNIQUE (org_id, on_piece),
  CHECK (width >= CASE WHEN place = 1 THEN 600 ELSE 400 END AND height >= 400)
);
COMMENT ON TABLE island.shelf_photo IS
  'Photographs chosen by eye for a shop''s window in the St Barth app, best first: an editor''s choice, not a fact about the shop. One shows only while a piece on that shop''s shelf carries it. Rows come by migration; island_shelf_board_keep() reads them.';
COMMENT ON COLUMN island.shelf_photo.place IS '1 opens the window: a piece worn, or on a clean ground, that fills an upright frame. Four show; the rest stand in when a piece leaves.';
COMMENT ON COLUMN island.shelf_photo.on_piece IS 'The photograph''s address as the piece carries it (concierge_products.media), without the query.';
COMMENT ON COLUMN island.shelf_photo.shown IS 'The copy the app loads: about 800 px wide where the shop''s server makes copies. width and height are its pixels.';
ALTER TABLE island.shelf_photo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.shelf_photo FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.shelf_photo TO service_role;

INSERT INTO island.shelf_photo (org_id, place, on_piece, shown, width, height, basis)
SELECT v.org::uuid, v.place, v.on_piece, CASE WHEN v.rest ~ '^https://' THEN v.rest ELSE v.on_piece || v.rest END, v.width, v.height,
       'chosen by eye; this copy loaded signed out, 2026-12-30'
  FROM (VALUES
  -- mc2-pipiri-boutique
  ('314ba529-e949-4946-8107-721a94426c17', 1, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/UID_EYDI00108978L_EDITORIAL_3.jpg', '?v=1786102169&width=800', 800, 1067),
  ('314ba529-e949-4946-8107-721a94426c17', 2, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/HRP001_04610F_woman-paisley-blouse-cotton-voile-1.jpg', '?v=1712766438&width=800', 800, 1067),
  ('314ba529-e949-4946-8107-721a94426c17', 3, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/UID_GAR000200147L-MAN-T-SHIRT-GREEN-MC2-MC2_2.jpg', '?v=1773912836&width=800', 800, 1067),
  ('314ba529-e949-4946-8107-721a94426c17', 4, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/UID_LIG000300069L-MAN-SWIMSHORT-GREEN-MC2-MC2_3.jpg', '?v=1773137931&width=800', 800, 1067),
  ('314ba529-e949-4946-8107-721a94426c17', 5, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/UID_ARN000100287M-MAN-T-SHIRT-GREY-MC2-MC2_2.jpg', '?v=1790177249&width=800', 800, 1067),
  ('314ba529-e949-4946-8107-721a94426c17', 6, 'https://cdn.shopify.com/s/files/1/0568/2495/5064/files/UID_ARN000100254M-MAN-T-SHIRT-WHITE-MC2-MC2_1.jpg', '?v=1796296896&width=800', 800, 1067),
  -- james-perse-st-barth
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 1, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/WPKO6010_BRBA_1396_ab0130a6-1ee6-4461-a708-dd282248d87b.jpg', '?v=1782777151&width=800', 800, 800),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 2, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/MOCC3887_BRWS_5085_326367d8-8ca1-4218-a955-b7ba6ca77d85.jpg', '?v=1782528350&width=800', 800, 800),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 3, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/WMPS6998_PHT_0997_f2da1c63-628a-4fcb-90ff-c460a9f75589.jpg', '?v=1783462154&width=800', 800, 800),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 4, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/MSPS4297_LKKP_4072_v2.jpg', '?v=1783463476&width=800', 800, 800),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 5, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/WMCF3180_ABM_2006_78f47052-4806-4261-91d2-a916b6f06ab9.jpg', '?v=1783464524&width=800', 800, 800),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 6, 'https://cdn.shopify.com/s/files/1/0498/5713/4756/files/WCOE3175_BLK_3967_ae457d1c-58f4-47af-b1c4-9d2e0c07f345.jpg', '?v=1783463380&width=800', 800, 800),
  -- goldfinger-st-barths
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 1, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/02-62-s706-11_653947839.webp', '', 600, 450),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 2, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/02-54-0411-11.webp', '', 600, 450),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 3, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/03-37-s026-10.webp', '', 600, 450),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 4, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/03-34-s027-11-1.webp', '', 600, 450),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 5, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/r-461172_1.webp', '', 600, 600),
  ('ede772bd-530d-4fb7-b6a1-3d47290aedca', 6, 'https://www.jewelrygoldfinger.com/images/com_hikashop/upload/03-37-s178-11-2-2.webp', '', 600, 450),
  -- eric-bompard
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 1, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_F_MO4332_1TR_01A.jpg', '?v=1771372054&width=800', 800, 1000),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 2, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_F_MO4321_001_01A.jpg', '?v=1771372054&width=800', 800, 1000),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 3, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_H_MO4444_1U8_01A.jpg', '?v=1782945909&width=800', 800, 1000),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 4, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_F_MO4364_002_01A.jpg', '?v=1783464347&width=800', 800, 1000),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 5, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_F_MO3761_1TR_01A.jpg', '?v=1771372053&width=800', 800, 1000),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 6, 'https://cdn.shopify.com/s/files/1/0872/7858/4097/files/eric-bompard_H_MO4349_0EA_01A.jpg', '?v=1771372055&width=800', 800, 1000),
  -- monday-swimwear
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 1, 'https://cdn.shopify.com/s/files/1/2352/6823/files/1_f69c8926-6d26-4c37-bd5e-05e6e20d11ca.jpg', '?v=1730145869&width=800', 800, 1199),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 2, 'https://cdn.shopify.com/s/files/1/2352/6823/files/FS---POND-M-2.jpg', '?v=1775436717&width=800', 800, 1199),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 3, 'https://cdn.shopify.com/s/files/1/2352/6823/files/20260304_Monday_Azure_0187.jpg', '?v=1774639050&width=800', 800, 1199),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 4, 'https://cdn.shopify.com/s/files/1/2352/6823/files/HOT---POND-M-2.jpg', '?v=1775168177&width=800', 800, 1199),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 5, 'https://cdn.shopify.com/s/files/1/2352/6823/files/2_9dbd76d2-82c9-4a6e-86b9-01c6cac523e5.jpg', '?v=1729020611&width=800', 800, 1199),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 6, 'https://cdn.shopify.com/s/files/1/2352/6823/files/3_54ffb197-e1bc-459d-90dc-9a30a62e2df7.jpg', '?v=1759447386&width=800', 800, 1199),
  -- artists-of-saint-barth
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 1, 'https://cdn.shopify.com/s/files/1/1989/7499/files/Phare_St_Barth_119x89cm_5_600.jpg', '?v=1747234457&width=800', 800, 1036),
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 2, 'https://cdn.shopify.com/s/files/1/1989/7499/files/Tortue_de_mer_2.jpg', '?v=1734523093&width=800', 576, 682),
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 3, 'https://cdn.shopify.com/s/files/1/1989/7499/products/A_Gustavia.jpg', '?v=1494647333&width=800', 800, 1195),
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 4, 'https://cdn.shopify.com/s/files/1/1989/7499/products/4l.jpg', '?v=1616879492&width=800', 709, 709),
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 5, 'https://cdn.shopify.com/s/files/1/1989/7499/files/Colibri1.jpg', '?v=1734523395&width=800', 745, 751),
  ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 6, 'https://cdn.shopify.com/s/files/1/1989/7499/files/Screenshot2026-07-17at11.40.52.png', '?v=1784302887&width=800', 800, 1005),
  -- cult-gaia-st-barths
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 1, 'https://cdn.shopify.com/s/files/1/0336/7793/files/SARAPANT_ETSUKOTOPCOASTAL_2_WEBBED_ac8d5af4-1e9d-4a89-be2b-4b01779dc11a.jpg', '?v=1772145742&width=800', 800, 1192),
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 2, 'https://cdn.shopify.com/s/files/1/0336/7793/files/260319_DR_CG_47_CHANTEL_SKIRT_0012_WEBBED.jpg', '?v=1774382661&width=800', 800, 1199),
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 3, 'https://cdn.shopify.com/s/files/1/0336/7793/files/260319_DR_CG_35_OSLO_TOP_KERALA_PANT_FARIM_JACKET_OFW_0046_WEBBED.jpg', '?v=1775078048&width=800', 800, 1199),
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 4, 'https://cdn.shopify.com/s/files/1/0336/7793/files/260421_DR_CG_ECOM_RSHTS_11_KATARA_KNIT_DRESS_RED_0006_WEBBED.jpg', '?v=1777071762&width=800', 800, 1199),
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 5, 'https://cdn.shopify.com/s/files/1/0336/7793/files/251118_DR_CG_PF26_LB_131_MAIA_DRESS_OW_0008_WEBBED.jpg', '?v=1776295022&width=800', 800, 1198),
  ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 6, 'https://cdn.shopify.com/s/files/1/0336/7793/files/251117_DR_CG_PF26_LB_40_VAYDA_TOP_DANY_SKIRT_BLK_0055copy_WEBBED_784fd217-cd49-4f26-a7ad-77977baab9bc.jpg', '?v=1779924632&width=800', 800, 1198),
  -- orlebar-brown
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 1, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-GOLDEN-GUN-SAFARI-SHIRT-IVORY_272087_MODEL_FRONT_OB.jpg', '?v=1712762185&width=800', 800, 1000),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 2, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-BETTER-THAN-YOU-BOYFRIEND-S-SHIRT-MORPHEUS-PLACEE-ORANGE_280001_KEYLOOK_FRONT_OB.jpg', '?v=1725522964&width=800', 800, 1000),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 3, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-JACKIE-SHIRT-WHITSUN-PLACEE-BLUE_280002_MODEL_FRONT_OB.jpg', '?v=1725522928&width=800', 800, 1000),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 4, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-SEBASTIAN-TAILORED-TOWELLING-CADDIE-GREEN_280281_FRONT_OB_2d82fcc8-a50c-4d54-83a8-c05493b7a038.jpg', '?v=1737364671&width=800', 800, 1000),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 5, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-SPRINGER-III-RIVIERA-II_274378_FRONT_OB.jpg', '?v=1711435103&width=800', 800, 1000),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 6, 'https://cdn.shopify.com/s/files/1/0679/6564/9115/files/ORLEBAR-BROWN-BETTER-THAN-YOU-BOYFRIEND-S-SHIRT-DRAGONFLOWER-PLACEE-RED_280000_MODEL_FRONT_OB.jpg', '?v=1725522909&width=800', 800, 1000),
  -- poupette-st-barth
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 1, 'https://cdn.shopify.com/s/files/1/0752/1983/files/long-dress-collina-green-palmrott__0__24720640737326.jpg', '?v=1793708398&width=800', 800, 1200),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 2, 'https://cdn.shopify.com/s/files/1/0752/1983/files/poupette-st-barth-long-dresses-xs-black-toucan-cotton-long-dress-eren-black-touc_orig.png', '?v=1791988712&width=800', 800, 1200),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 3, 'https://cdn.shopify.com/s/files/1/0752/1983/files/mini-dress-maja-green-calathea__0__25862071517230.png', '?v=1793708426&width=800', 800, 1200),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 4, 'https://cdn.shopify.com/s/files/1/0752/1983/files/poupette-st-barth-long-dresses-xs-blue-palm-leaf-cotton-eyelet-stripe-long-dress-kora-blue-palm-leaf-25317541216302.png', '?v=1786688990&width=800', 800, 1200),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 5, 'https://cdn.shopify.com/s/files/1/0752/1983/files/LONGDRESSCOLLINAYELLOWPALMROTT1.png', '?v=1797320024&width=800', 800, 1192),
  ('4f3b572e-931a-4db7-878f-6a54b3964609', 6, 'https://cdn.shopify.com/s/files/1/0752/1983/files/LongDressSuzanne-BlueAustral3.png', '?v=1794905637&width=800', 800, 1192),
  -- fleur-du-mal
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 1, 'https://cdn.shopify.com/s/files/1/1312/6537/files/FDM_050225_0521_full.jpg', '?v=1771532093&width=800', 800, 1091),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 2, 'https://cdn.shopify.com/s/files/1/1312/6537/files/look_4-32__campaign-flat.jpg', '?v=1783714454&width=800', 800, 1091),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 3, 'https://cdn.shopify.com/s/files/1/1312/6537/files/FDM_112125_36631_full_3120c069-2660-4e34-ad3a-a46d43e66738.jpg', '?v=1778016712&width=800', 800, 1091),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 4, 'https://cdn.shopify.com/s/files/1/1312/6537/files/look_4-17__campaign.jpg', '?v=1783694373&width=800', 800, 1091),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 5, 'https://cdn.shopify.com/s/files/1/1312/6537/files/FDM_012724_16387copyfull.jpg', '?v=1761162728&width=800', 800, 1091),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 6, 'https://cdn.shopify.com/s/files/1/1312/6537/files/FDM_112124_108398full.jpg', '?v=1738872264&width=800', 800, 1091),
  -- pain-de-sucre
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 1, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E25_LUIZA_16_JADE_2.jpg', '?v=1733515216&width=800', 800, 1223),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 2, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E26_RANDA_14_NEON_2.jpg', '?v=1766356013&width=800', 800, 1223),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 3, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E25_NATT_45_JADE_2.jpg', '?v=1739742817&width=800', 800, 1223),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 4, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E25_LICIE_45_NOIR_2.jpg', '?v=1741178470&width=800', 800, 1223),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 5, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E25_ANTON_61_ORANGE_2.jpg', '?v=1773850771&width=800', 800, 1223),
  ('c49c0d02-0b79-4673-a841-521e145a76a6', 6, 'https://cdn.shopify.com/s/files/1/0313/9865/8181/files/PDS_E25_TAKO_61_PURPLE_7.jpg', '?v=1771404449&width=800', 800, 1223),
  -- pasha-st-barth
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 1, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/Captured_ecran2024-11-26a16.04.14.png', '?v=1732651494&width=800', 800, 964),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 2, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/Captured_ecran2023-09-09a10.52.14.png', '?v=1694271188&width=800', 616, 666),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 3, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/F2DD2A97-2B5A-4EF3-8EBA-659D639A5966.jpg', '?v=1734708672&width=800', 800, 969),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 4, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/Captured_ecran2023-09-12a14.50.37.png', '?v=1694544648&width=800', 800, 920),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 5, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/Capture_d_ecran_2024-11-26_a_15.56.24.png', '?v=1732651037&width=800', 800, 948),
  ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 6, 'https://cdn.shopify.com/s/files/1/0810/3375/6971/files/Captured_ecran2023-09-27a10.22.24.png', '?v=1695824551&width=800', 800, 1017),
  -- vilebrequin
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 1, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dwb3eecc45/images/MSOEF113-432/MSOEF113-432-front-3240x4050.jpg', '?sw=800', 800, 1000),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 2, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dw957f3765/images/HARZ3U51-607/HARZ3U51-607-front-3240x4050.jpg', '?sw=800', 800, 1000),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 3, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dw2b3845c4/images/MOOED203-618/MOOED203-618-front-3240x4050.jpg', '?sw=800', 800, 1000),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 4, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dwaff07706/images/MAHEJ336-805/MAHEJ336-805-front-3240x4050.jpg', '?sw=800', 800, 1000),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 5, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dw8a24b520/images/GAZDH124-390/GAZDH124-390-front-3240x4050.jpg', '?sw=800', 800, 1000),
  ('713bd025-51eb-42ae-97d4-5ef3aaf869fc', 6, 'https://www.vilebrequin.com/dw/image/v2/BLGH_PRD/on/demandware.static/-/Sites-vilebrequin-catalog-master/default/dw5f6f8bf5/images/RBSEU103-619/RBSEU103-619-front-3240x4050.jpg', '?sw=800', 800, 1000),
  -- assouline
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 1, 'https://cdn.shopify.com/s/files/1/2131/2399/files/MUSTIQUEICON_Classic_01.jpg', '?v=1758032409&width=800', 800, 1000),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 2, 'https://cdn.shopify.com/s/files/1/2131/2399/files/saudi-dates-a-portrait-of-the-sacred-fruit-assouline-1.jpg', '?v=1707852368&width=800', 800, 1000),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 3, 'https://cdn.shopify.com/s/files/1/2131/2399/files/GUCCITheArtofSilk_Legend_02.jpg', '?v=1744224494&width=800', 800, 1000),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 4, 'https://cdn.shopify.com/s/files/1/2131/2399/files/Allure_1_4a925979-2922-4c38-9031-682fc20ac196.jpg', '?v=1757511545&width=800', 800, 1000),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 5, 'https://cdn.shopify.com/s/files/1/2131/2399/files/PebbleTrio.jpg', '?v=1749241670&width=800', 800, 1000),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 6, 'https://cdn.shopify.com/s/files/1/2131/2399/files/Yves-Saint-Laurent-IC_01_1c24180e-3bea-487f-ae85-c86a875dc8c9.jpg', '?v=1709310600&width=800', 800, 1000),
  -- kalinas-tainos
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 1, 'https://kalinasperles.com/wp-content/uploads/2024/09/Collier-ras-du-cou-ajustable-avec-perle-de-Tahiti-baroque-personnalisable_result.webp', '', 700, 700),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 2, 'https://kalinasperles.com/wp-content/uploads/2024/09/creoles-pearls-multicolore.jpg', '', 660, 660),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 3, 'https://kalinasperles.com/wp-content/uploads/2024/09/bague-tressee-perle-australie-doree.jpg', '', 660, 660),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 4, 'https://kalinasperles.com/wp-content/uploads/2024/09/Bracelet-Ajustable-Perle-Eau-douce-Ronde_result.webp', '', 700, 700),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 5, 'https://kalinasperles.com/wp-content/uploads/2024/09/australian-golden-pearl-earrings.jpg', '', 660, 660),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 6, 'https://kalinasperles.com/wp-content/uploads/2024/09/1-necklace-white-australian-pearl.jpg', '', 660, 660),
  -- calypso
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 1, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/OPTION_2_copy_2.png', '?v=1779923992&width=800', 800, 1202),
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 2, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/Linen_Hand_Embroidered_Top-blue.jpg', '?v=1788987448&width=800', 800, 1161),
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 3, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/LolaTop-ParachuteSkirtS26_5a3612d0-1406-496d-ab2e-46d39923181e.png', '?v=1779998763&width=800', 800, 1202),
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 4, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/Lauren-dress-teal-front.jpg', '?v=1790116919&width=800', 800, 1220),
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 5, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/rowena_tunic_675e3a08-2fae-4565-abdd-4cff2817d2f6.png', '?v=1793328688&width=800', 800, 1202),
  ('98d8d079-831f-4181-bd9f-fe53445e48ff', 6, 'https://cdn.shopify.com/s/files/1/0551/1567/7890/files/unnamed.jpg', '?v=1779484189&width=800', 800, 1202),
  -- agua-bendita-saint-barth
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 1, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Bleu-Indira-Dress-22591-_HOVER.jpg', '?v=1779908904&width=800', 800, 1201),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 2, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Batik-Vestido-Amonita-20526-2-HOVER.jpg', '?v=1756228877&width=800', 800, 1201),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 3, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Batik-Camisa-Jack-19788-2-HOVER.jpg', '?v=1756228723&width=800', 800, 1201),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 4, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Basket-Camisa-Anastasia-20724-_HOVER.jpg', '?v=1776723905&width=800', 800, 1201),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 5, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Quilt-Vestido-Gabriella-19714-1.jpg', '?v=1755289747&width=800', 800, 1201),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 6, 'https://cdn.shopify.com/s/files/1/0674/0629/9314/files/Alina-Leny-Dress-20746-1.jpg', '?v=1779919213&width=800', 800, 1201),
  -- pierre-cardin
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 1, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/jupiter_dress.png', '?v=1740127566&width=800', 800, 1200),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 2, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/PC_24_D5_7697.jpg', '?v=1762525436&width=800', 800, 1200),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 3, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/9_2459.png', '?v=1752157589&width=800', 800, 1200),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 4, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/PC_29_5_2023_pm_2705.jpg', '?v=1730207279&width=800', 800, 1200),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 5, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/PC_29_5_2023_pm_2990.jpg', '?v=1730213894&width=800', 800, 1200),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 6, 'https://cdn.shopify.com/s/files/1/0894/2901/6922/files/45_36732.png', '?v=1767785196&width=800', 800, 1200),
  -- maison-pelican
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 1, 'https://maisonpelican.com/wp-content/uploads/2021/08/miroir_osier_ovale_DTR.png', '', 1000, 1000),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 2, 'https://maisonpelican.com/wp-content/uploads/2023/10/Suspension-22Jungle22-115x140cm-12500E.jpg', '', 768, 768),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 3, 'https://maisonpelican.com/wp-content/uploads/2021/06/chaises_Graffi_DTR.png', '', 1000, 1000),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 4, 'https://maisonpelican.com/wp-content/uploads/2021/08/miroir_bambou_ovale_DTR.png', '', 1000, 1000),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 5, 'https://maisonpelican.com/wp-content/uploads/2022/03/Table_Capron_DTR.png', '', 1000, 1000),
  ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 6, 'https://maisonpelican.com/wp-content/uploads/2023/10/Lampe-ADLC-platre-x2-88x41cm-1700E.png', '', 433, 577),
  -- eden-being
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 1, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/DSC_7469.jpg', '?v=1781605673&width=800', 800, 800),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 2, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/CYPRIUM_MAX16.jpg', '?v=1761140579&width=800', 800, 1000),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 3, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/AndreaFerola_framed.jpg', '?v=1772703498&width=800', 800, 1098),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 4, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/STBARTHS02_framed.jpg', '?v=1772703570&width=800', 800, 952),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 5, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/PONTOONPARADISE_framed.jpg', '?v=1772703762&width=800', 800, 1023),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 6, 'https://cdn.shopify.com/s/files/1/0226/7099/9632/files/SEEYOUIN15_framed.jpg', '?v=1772703725&width=800', 800, 1023),
  -- jacques-zolty-st-barth
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 1, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/files/26_Peter_dark_n_Noah_cotton_sky_b.jpg', '?v=1782387730&width=800', 800, 1199),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 2, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/files/31_Jacques_petrol_B_Nicolas_linen_watercress.jpg', '?v=1782387789&width=800', 800, 1199),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 3, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/files/20_Vicky_keyla_blue_3.jpg', '?v=1783464911&width=800', 800, 1199),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 4, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/products/D7A65123.jpg', '?v=1777560731&width=800', 800, 1200),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 5, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/files/22_Patrick_dark_N_Alain_sky_b.jpg', '?v=1782387729&width=800', 800, 1199),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 6, 'https://cdn.shopify.com/s/files/1/0638/3042/5857/files/53_Leon_w_Kai_jungle_navy.jpg', '?v=1782387729&width=800', 800, 1199),
  -- terra
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 1, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/CHAPEAU_PAILLE_LEANDRO_NATURAL6.jpg', '?v=1769964900&width=800', 800, 1067),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 2, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/19540.jpg', '?v=1772474327&width=800', 800, 1067),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 3, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/img45865_src.webp', '?v=1784125410&width=800', 800, 1200),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 4, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/freepik__place-this-gorgeous-woman-in-img1-her-face-hair-an__15331.png', '?v=1774978158&width=800', 800, 1074),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 5, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/CAMILLA_00041403_SHAPED_WAISTBAND_MIDI_DRESS_VA_VA_VINTAGE_MODEL_1.jpg', '?v=1778600209&width=800', 800, 1200),
  ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 6, 'https://cdn.shopify.com/s/files/1/0825/8132/4074/files/21486.jpg', '?v=1781709038&width=800', 800, 1067),
  -- agnona
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 1, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_TD1108_Y_U3049_N00_02.jpg', '?v=1765466220&width=800', 800, 1091),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 2, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_TR1102_X_U5075_N02_02.jpg', '?v=1765275813&width=800', 800, 1091),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 3, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_KR11038_7C080P_K09_02_8527ce93-3b26-4baf-866d-d5fa537617ba.jpg', '?v=1764760534&width=800', 800, 1091),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 4, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_K309U65_0Q1812_N01_02.jpg', '?v=1765458640&width=800', 800, 1091),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 5, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_K109U48_0U0712_A69_02.jpg', '?v=1764774366&width=800', 800, 1091),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 6, 'https://cdn.shopify.com/s/files/1/0576/2773/8265/files/AGNONA_PE26P_TG1105_L_U2114_N66_01.jpg', '?v=1764767650&width=800', 800, 1091),
  -- dr-barbara-sturm
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 1, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/7013/9262/1__16011.1750170482.jpg', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/7013/9262/1__16011.1750170482.jpg?c=1', 800, 1040),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 2, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/131/9240/FACE_CREAM_LIGHT__85177.1750169116.jpg', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/131/9240/FACE_CREAM_LIGHT__85177.1750169116.jpg?c=1', 800, 1040),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 3, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/5281/7100/SUPER_ANTI-AGING_BODY_SERUM_BOTTLE__87254.1750170233.jpg', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/5281/7100/SUPER_ANTI-AGING_BODY_SERUM_BOTTLE__87254.1750170233.jpg?c=1', 800, 1040),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 4, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/5325/7146/0__43468.1750170244.jpg', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/5325/7146/0__43468.1750170244.jpg?c=1', 800, 1040),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 5, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/129/1545/FACE-CREAM-MEN-1__14474.1750169106.JPG', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/129/1545/FACE-CREAM-MEN-1__14474.1750169106.JPG?c=1', 800, 1040),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 6, 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/1280x1280/products/4565/5997/Better_B_Niacinamide-10-ML-__50762.1750169945.jpg', 'https://cdn11.bigcommerce.com/s-ww3msiylzo/images/stencil/800w/products/4565/5997/Better_B_Niacinamide-10-ML-__50762.1750169945.jpg?c=1', 800, 1040),
  -- moon-st-barth-illustration
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 1, 'https://www.moonstbarth.com/wp-content/uploads/2024/07/illustration-aquarelle-gustavia-anglican-mini-moke-space-1.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2024/07/illustration-aquarelle-gustavia-anglican-mini-moke-space-1-768x768.jpg', 768, 768),
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 2, 'https://www.moonstbarth.com/wp-content/uploads/2025/11/illustration-aquarelle-saint-barthelemy-gustavia-anglican-church.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2025/11/illustration-aquarelle-saint-barthelemy-gustavia-anglican-church-768x768.jpg', 768, 768),
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 3, 'https://www.moonstbarth.com/wp-content/uploads/2025/11/illustration-aquarelle-bucket-saint-barthelemy-2022.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2025/11/illustration-aquarelle-bucket-saint-barthelemy-2022-768x768.jpg', 768, 768),
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 4, 'https://www.moonstbarth.com/wp-content/uploads/2021/11/carte-quartiers-illustration-aquarelle-saint-barthelemy-tee-shirt-2-edition-2024.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2021/11/carte-quartiers-illustration-aquarelle-saint-barthelemy-tee-shirt-2-edition-2024-768x768.jpg', 768, 768),
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 5, 'https://www.moonstbarth.com/wp-content/uploads/2022/05/quartiers-saint-barthelemy-hotel-chritopher-bulldog-scaled-e1653087527636.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2022/05/quartiers-saint-barthelemy-hotel-chritopher-bulldog-scaled-e1653087527636-768x768.jpg', 768, 768),
  ('d15f4074-0edb-4f71-b1ee-3088119387d8', 6, 'https://www.moonstbarth.com/wp-content/uploads/2024/07/illustration-aquarelle-saint-barthelemy-gustavia-port-space.jpg', 'https://www.moonstbarth.com/wp-content/uploads/2024/07/illustration-aquarelle-saint-barthelemy-gustavia-port-space-768x768.jpg', 768, 768),
  -- fisch
  ('72580e44-116b-47f8-8702-c10add4633f9', 1, 'https://cdn.shopify.com/s/files/1/1274/9477/files/TOILETRACINO3.jpg', '?v=1712667382&width=800', 800, 1120),
  ('72580e44-116b-47f8-8702-c10add4633f9', 2, 'https://cdn.shopify.com/s/files/1/1274/9477/products/tracino-shirt.jpg', '?v=1733869041&width=800', 800, 1120),
  ('72580e44-116b-47f8-8702-c10add4633f9', 3, 'https://cdn.shopify.com/s/files/1/1274/9477/files/RegattaCypress11.jpg', '?v=1770125332&width=800', 800, 1120),
  ('72580e44-116b-47f8-8702-c10add4633f9', 4, 'https://cdn.shopify.com/s/files/1/1274/9477/files/greenregatta23.jpg', '?v=1715603250&width=800', 800, 1120),
  ('72580e44-116b-47f8-8702-c10add4633f9', 5, 'https://cdn.shopify.com/s/files/1/1274/9477/files/ITALIAWHITE_REGATTAWEB1500X2100_jpg.jpg', '?v=1713901790&width=800', 800, 1120),
  ('72580e44-116b-47f8-8702-c10add4633f9', 6, 'https://cdn.shopify.com/s/files/1/1274/9477/files/FISCH_BLUEGUSTAVIA2.jpg', '?v=1724161698&width=800', 800, 1120),
  -- july-on-the-moon
  ('36694bd9-4381-439f-a877-f35afab82a07', 1, 'https://www.julyonthemoon.com/wp-content/uploads/2020/08/infiniment-petit-molten-tears-st-barth-06.jpg', '', 1920, 1280),
  ('36694bd9-4381-439f-a877-f35afab82a07', 2, 'https://www.julyonthemoon.com/wp-content/uploads/2021/02/romance-st-barth-11.jpg', '', 1920, 1280),
  -- vanita-rosa
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 1, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/4882f944-76e8-4305-9ff2-4e051e5025f0-2.jpg', '?v=1771513196&width=800', 800, 1200),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 2, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/mandy-dress-in-fine-linen-gauze-lilac-9498921_cd2cb801-e452-4b5b-a993-36a2ce91413b.jpg', '?v=1771513438&width=800', 800, 1200),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 3, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/long-skirt-rosalie-in-silk-heart-2299465_0b7cc422-fa4c-4265-9156-9fda537e3423.jpg', '?v=1774019227&width=800', 800, 1200),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 4, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/1D9C9B2E-F047-4C7B-8021-A009840E7FE42_0c8679b8-59cb-4a40-9668-3a3c9ca6554c.jpg', '?v=1771509008&width=800', 800, 1200),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 5, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/DSC_5365-2.jpg', '?v=1774020067&width=800', 800, 1200),
  ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 6, 'https://cdn.shopify.com/s/files/1/0601/8875/4091/files/the-rania-dress-in-fine-linen-gauze-pink-7590444_f7855a3f-27eb-482c-a0fe-cb6d21c473c4.jpg', '?v=1771854465&width=800', 800, 1200),
  -- lolita-jaca
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 1, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/ALICIALONGDRESSLAPARISIENNEINDIGOlaurapayet-01296_53b1f004-fd4e-4670-b4cd-d9d4300d1fa8.jpg', '?v=1793646524&width=800', 800, 1200),
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 2, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/FABIANAKIMONONAIADEREDlaurapayet-08249.jpg', '?v=1795453845&width=800', 800, 1200),
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 3, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/CHARLYTOPNAIADEREDlaurapayet-08110.jpg', '?v=1795453816&width=800', 800, 1200),
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 4, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/MANUELALONGDRESSAZTECBLUE_REDlaurapayet-06799.jpg', '?v=1795403742&width=800', 800, 1200),
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 5, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/ALICIALONGDRESSLTDGREYlaurapayet-07194.jpg', '?v=1795461136&width=800', 800, 1200),
  ('2e26e929-8bd4-477a-b7d1-a08d68181d0b', 6, 'https://cdn.shopify.com/s/files/1/0046/2775/9219/files/MADOLONGDRESS_FABYPANTSLAPARISIENNEINDIGOlaurapayet-03430.jpg', '?v=1793654266&width=800', 800, 1200),
  -- creed-house
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 1, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/1500x1500__0003_Virgin-island-water-Bottle.jpg', '?v=1748559433&width=800', 800, 800),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 2, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/PDP-Image-Carousel-Millesime-Imperial-100ml-Bottle.jpg', '?v=1779284540&width=800', 800, 800),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 3, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/Eladaria-75ml-bottle.jpg', '?v=1742317909&width=800', 800, 800),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 4, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/PDP-Image-Carousel-Aventus-100ml-1x1_1_1.jpg', '?v=1779369552&width=800', 800, 800),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 5, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/centaurus-100ml.jpg', '?v=1723729901&width=800', 800, 800),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 6, 'https://cdn.shopify.com/s/files/1/0271/3298/5441/files/1500x1500-QOS-3.jpg', '?v=1705593992&width=800', 800, 800),
  -- berkey-water-st-barth
  ('fbcc50ae-4e5b-46f4-955f-4e5a2dba7396', 1, 'https://cdn.shopify.com/s/files/1/0129/4568/6586/products/Crown_Berkey.jpg', '?v=1761249275&width=800', 800, 800),
  ('fbcc50ae-4e5b-46f4-955f-4e5a2dba7396', 2, 'https://cdn.shopify.com/s/files/1/0129/4568/6586/products/Big_Berkey.jpg', '?v=1761248148&width=800', 800, 800),
  ('fbcc50ae-4e5b-46f4-955f-4e5a2dba7396', 3, 'https://cdn.shopify.com/s/files/1/0129/4568/6586/products/Travel_Berkey.jpg', '?v=1761248317&width=800', 800, 800),
  -- master-ski-pilou
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 1, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/products/jet.jpg', '?v=1646671961&width=800', 800, 800),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 2, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/products/42-SEARAY-MSP3.jpg', '?v=1646347272&width=800', 800, 533),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 3, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/files/55-main.heic', '?v=1755095262&width=800', 800, 664),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 4, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/products/35_Gemini.jpg', '?v=1728045504&width=800', 800, 600),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 5, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/products/Screenshot2022-03-04at00.33.18.png', '?v=1646350618&width=800', 800, 493),
  ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 6, 'https://cdn.shopify.com/s/files/1/0632/4207/6387/products/flyboard.jpg', '?v=1646672888&width=800', 800, 800),
  -- zion-gym
  ('50e19637-9e60-42cd-809c-281f5481849a', 1, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/ChatGPT_Image_28_mai_2026_16_43_53.png', '?v=1780001051&width=800', 800, 1067),
  ('50e19637-9e60-42cd-809c-281f5481849a', 2, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/FemmeathletiqueaZionGymSaintBarth_1.png', '?v=1775932032&width=800', 800, 1200),
  ('50e19637-9e60-42cd-809c-281f5481849a', 3, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/Hommeent-shirtZionGymaSaint-Barth.png', '?v=1775941134&width=800', 800, 1200),
  ('50e19637-9e60-42cd-809c-281f5481849a', 4, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/ChatGPTImage20avr.2026_18_29_26.png', '?v=1776724245&width=800', 800, 1200),
  ('50e19637-9e60-42cd-809c-281f5481849a', 5, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/ChatGPT_Image_27_mai_2026_19_34_27.png', '?v=1779924893&width=800', 800, 1067),
  ('50e19637-9e60-42cd-809c-281f5481849a', 6, 'https://cdn.shopify.com/s/files/1/0255/0061/4753/files/ChatGPTImage26mai2026_17_19_09.png', '?v=1779830398&width=800', 800, 1067),
  -- st-barths-artprints
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 1, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/products/SAINT_BARTHS_SHELL_BEACH_ST_BARTHS_ARTPRINTS.jpg', '?v=1761514867&width=800', 800, 800),
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 2, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/files/A1B6E781-A05C-423F-AABE-2CC86D7B6BC3.jpg', '?v=1762524411&width=800', 800, 796),
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 3, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/files/SAINT_BARTHS_NIKKI_BEACHST_BARTHS_ARTPRINTS.png', '?v=1761515045&width=800', 640, 640),
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 4, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/files/SAINT_BARTH_AIRPORTST_BARTHS_ARTPRINTS.png', '?v=1761515029&width=800', 640, 640),
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 5, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/files/SAINT_BARTH_ON_THE_ROCKST_BARTHS_ARTPRINTS.png', '?v=1761515039&width=800', 640, 640),
  ('fe414f21-d057-47ec-964c-5bf279c8ca28', 6, 'https://cdn.shopify.com/s/files/1/0584/9484/5111/files/SAINT_BARTH_BAGATELLEST_BARTHS_ARTPRINTS.png', '?v=1761515055&width=800', 640, 640)
  ) v(org, place, on_piece, rest, width, height);

CREATE TABLE public.island_shelf_board (
  shelf_org_id uuid PRIMARY KEY REFERENCES public.organizations (id) ON DELETE CASCADE,
  org_id       uuid REFERENCES public.organizations (id) ON DELETE SET NULL,
  offers       text NOT NULL CHECK (offers IN ('menu', 'shop')),
  pieces       integer NOT NULL CHECK (pieces > 0),
  as_of        text,
  sections     text[],
  photos       text[] CHECK (cardinality(photos) BETWEEN 1 AND 4 AND array_position(photos, NULL) IS NULL),
  kinds        text[] CHECK (cardinality(kinds) BETWEEN 1 AND 6 AND array_position(kinds, NULL) IS NULL),
  read_on      date,
  kept_at      timestamptz NOT NULL
);
COMMENT ON TABLE public.island_shelf_board IS
  'The last count of each public shop and menu, one row per shelf, with what the app shows of it. Written only by island_shelf_board_keep(), twice an hour; read through v_island_shelf, whose columns are described there.';
COMMENT ON COLUMN public.island_shelf_board.kept_at IS 'When this row was counted.';
ALTER TABLE public.island_shelf_board ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.island_shelf_board FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.island_shelf_board TO anon, authenticated, service_role;
CREATE POLICY island_shelf_board_read ON public.island_shelf_board FOR SELECT TO anon, authenticated USING (true);

CREATE FUNCTION public.island_shelf_board_keep() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE v_began timestamptz := clock_timestamp(); v_reading jsonb;
BEGIN
  WITH counted AS MATERIALIZED (
    SELECT * FROM public.island_shelf_count
  ), piece AS MATERIALIZED (
    SELECT p.org_id, p.id, p.name, p.section, p.method, p.observed_at, p.created_at, p.media FROM public.concierge_shelf_piece p
  ), filed AS (
    SELECT p.org_id, p.section, count(*) AS pieces FROM piece p WHERE p.section IS NOT NULL GROUP BY p.org_id, p.section
  ), kind AS (
    -- The shop's own words, as mag_shop_types gives them. Left out: how a web shop or a stock room files a piece, gift cards, a plug-in's
    -- code, and a word that fewer than three pieces or one in a hundred share.
    SELECT k.org_id, array_agg(k.section ORDER BY k.nth) AS kinds
      FROM (SELECT f.org_id, f.section, row_number() OVER (PARTITION BY f.org_id ORDER BY f.pieces DESC, f.section) AS nth
              FROM filed f JOIN counted c ON c.shelf_org_id = f.org_id
             WHERE f.pieces >= 3 AND f.pieces * 100 >= c.pieces
               AND f.section !~* '(^(simple|variable|external|grouped)$|consignment|drop ?ship|hard stock|gift ?card)'
               AND f.section !~ '^[a-z0-9]+(_[a-z0-9]+)+$') k
     WHERE k.nth <= 6
     GROUP BY k.org_id
  ), carried AS MATERIALIZED (
    SELECT p.org_id, split_part(u.address, '?', 1) COLLATE "C" AS at
      FROM piece p
     CROSS JOIN LATERAL jsonb_array_elements_text(jsonb_path_query_array(p.media, '$[*].url') || jsonb_path_query_array(p.media, '$.images[*]')) u(address)
  ), looked_at AS (
    SELECT s.org_id, s.place::bigint AS rank, s.shown FROM island.shelf_photo s
     WHERE EXISTS (SELECT 1 FROM carried h WHERE h.org_id = s.org_id AND h.at = s.on_piece)
  ), newest AS (
    -- Nobody has looked at these. That the shop was read this month vouches that they load, and only names say what they are not.
    SELECT n.org_id, 100 + row_number() OVER (PARTITION BY n.org_id ORDER BY n.pieces DESC NULLS LAST, n.section) AS rank,
           n.address || CASE WHEN position('?' IN n.address) > 0 THEN '&' ELSE '?' END || 'width=800' AS shown
      FROM (SELECT p.org_id, p.section, f.pieces, h.address,
                   row_number() OVER (PARTITION BY p.org_id, p.section ORDER BY p.created_at DESC, p.id) AS nth
              FROM piece p
             CROSS JOIN LATERAL (SELECT coalesce(p.media #>> '{images,0}', p.media #>> '{0,url}') AS address) h
              LEFT JOIN filed f ON f.org_id = p.org_id AND f.section = p.section
             WHERE p.observed_at > now() - interval '30 days' AND h.address ~ '^https://cdn\.shopify\.com/'
               AND concat_ws(' ', p.name, p.section) !~* '(gift.?card|carte.?cadeau|sample|swatch|shipping)'
               AND h.address !~* '(logo|size.?(chart|guide)|swatch|placeholder|gift.?card)') n
     WHERE n.nth = 1
  ), shown AS (
    SELECT w.org_id, array_agg(w.shown ORDER BY w.nth) AS photos
      FROM (SELECT x.org_id, x.shown, row_number() OVER (PARTITION BY x.org_id ORDER BY min(x.rank)) AS nth
              FROM (SELECT * FROM looked_at UNION ALL SELECT * FROM newest) x GROUP BY x.org_id, x.shown) w
     WHERE w.nth <= 4
     GROUP BY w.org_id
  ), read AS (
    SELECT p.org_id, CASE WHEN NOT bool_or(p.method IS NOT DISTINCT FROM 'publication_ocr')
                          THEN (max(p.observed_at) AT TIME ZONE 'America/St_Barthelemy')::date END AS read_on
      FROM piece p GROUP BY p.org_id
  ), gone AS (
    DELETE FROM public.island_shelf_board b WHERE NOT EXISTS (SELECT 1 FROM counted c WHERE c.shelf_org_id = b.shelf_org_id)
  )
  INSERT INTO public.island_shelf_board (shelf_org_id, org_id, offers, pieces, as_of, sections, photos, kinds, read_on, kept_at)
  SELECT c.shelf_org_id, c.org_id, c.offers, c.pieces, c.as_of, c.sections, CASE WHEN c.offers = 'shop' THEN s.photos END,
         CASE WHEN c.offers = 'shop' THEN k.kinds END, r.read_on, now()
    FROM counted c
    LEFT JOIN shown s ON s.org_id = c.shelf_org_id
    LEFT JOIN kind k ON k.org_id = c.shelf_org_id
    LEFT JOIN read r ON r.org_id = c.shelf_org_id
  ON CONFLICT (shelf_org_id) DO UPDATE SET org_id = EXCLUDED.org_id, offers = EXCLUDED.offers, pieces = EXCLUDED.pieces, as_of = EXCLUDED.as_of,
    sections = EXCLUDED.sections, photos = EXCLUDED.photos, kinds = EXCLUDED.kinds, read_on = EXCLUDED.read_on, kept_at = EXCLUDED.kept_at;

  -- Read back: every piece that is on a shelf is counted on the list.
  SELECT jsonb_build_object('status', CASE WHEN b.shelves > 0 AND b.shelves = p.shelves AND b.pieces = p.pieces THEN 'passed' ELSE 'failed' END,
           'shelves', b.shelves, 'of_shelves', p.shelves, 'pieces', b.pieces, 'of_pieces', p.pieces, 'with_photos', b.with_photos)
    INTO v_reading
    FROM (SELECT count(*) AS shelves, coalesce(sum(x.pieces), 0) AS pieces, count(x.photos) AS with_photos FROM public.island_shelf_board x) b,
         (SELECT count(DISTINCT x.org_id) AS shelves, count(*) AS pieces FROM public.concierge_shelf_piece x) p;
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('island-shelf-board', v_reading, now(), round(extract(epoch FROM clock_timestamp() - v_began) * 1000), now(), NULL, interval '30 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.island_shelf_board_keep() IS
  'Rewrites island_shelf_board from island_shelf_count, the pieces on the shelves and island.shelf_photo, then checks that every piece on a shelf is counted on it (job_assay_readings). Cron island-shelf-board; call it at the end of a migration that puts a shop on the map.';
REVOKE ALL ON FUNCTION public.island_shelf_board_keep() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_shelf_board_keep() TO service_role;

SELECT public.island_shelf_board_keep();

CREATE OR REPLACE VIEW public.v_island_shelf WITH (security_invoker = true) AS
SELECT b.shelf_org_id, b.org_id, b.offers, b.pieces, b.as_of, b.sections, b.photos, b.kinds, b.read_on FROM public.island_shelf_board b;
COMMENT ON VIEW public.v_island_shelf IS
  'One row per public shop or menu and the listed island place it belongs to, as island_shelf_board_keep() last counted it (twice an hour). Open it with mag_shop_products(shelf_org_id).';
COMMENT ON COLUMN public.v_island_shelf.photos IS 'Up to four photographs of the shop''s own pieces, best first; the first fills an upright frame. Null when none is known to load, and for a menu.';
COMMENT ON COLUMN public.v_island_shelf.kinds IS 'Up to six kinds of goods in the shop''s own words, the largest first; each is a p_type of mag_shop_products. Null when the shop files its pieces under none, and for a menu.';
COMMENT ON COLUMN public.v_island_shelf.read_on IS 'The island''s day on which its newest piece was last read. Null while a printed guide''s rows remain: as_of then gives the year of the guide.';

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'island-shelf-board';
  PERFORM cron.schedule('island-shelf-board', '27,57 * * * *', $cmd$SET statement_timeout = '60s'; SELECT public.island_shelf_board_keep()$cmd$);
END
$job$;
SELECT public.job_registry_register('island-shelf-board', 'skylar',
  'Keeps the St Barth app''s list of shops and menus with their photographs, so v_island_shelf answers from 82 rows instead of counting every piece.',
  20000, 2, 0.2, interval '1 day', 0.005,
  'Its query took 1.6 to 4.0 s by EXPLAIN ANALYZE on production on 2026-12-30, by how busy the database was, and writes 82 rows: two runs an hour are at most 200 s a day, 0.2%. A run that fails leaves the last list.',
  'migration 20261230151800_island_shelf_kept', false, 3, 'supabase/migrations/20261230151800_island_shelf_kept.sql');

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('island-shops-show-a-photograph', 'Every shop on the St Barth app''s map whose pieces the app lists shows a photograph of them.', 'migration 20261230151800', 7,
   $q$SELECT count(*) FILTER (WHERE s.photos IS NULL) AS left_n, count(*) AS of_n FROM public.v_island_shelf s WHERE s.offers = 'shop' AND s.org_id IS NOT NULL$q$);

NOTIFY pgrst, 'reload schema';
COMMIT;
