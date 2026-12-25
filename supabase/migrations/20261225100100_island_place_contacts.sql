-- What a guest needs to reach a place: phone, address, one plain line about it and the day we read the number,
-- as trailing columns of v_island_place. The first 11 columns are unchanged: older builds read them by name.
--
-- island.place_phone_check  which number in organizations.phone is the business's own line, from a page we opened.
--                           Without a row no number shows, landlines included: Saint-Martin uses the same exchanges, and
--                           a number no page prints any more may be somebody else's by now. own_no 0 keeps a number
--                           hidden that is somebody else's or that we can't tell.
--                           The row copies the phone it judged: any edit of organizations.phone hides the number until
--                           a new row judges it.
--                           left_address is the address the place has left, by that page. It is hidden for as long as
--                           organizations holds it.
-- island.place_about        one plain line per place, reworded from the description on the page it names.
-- public.v_island_place     a number two listed places share, a mainland number and an e-mail typed into the
--                           address field are left out; an address that only repeats the area is too.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.place_phone_check (
  org_id     uuid PRIMARY KEY REFERENCES public.organizations(id),
  phone      text NOT NULL,
  own_no     smallint NOT NULL CHECK (own_no BETWEEN 0 AND 2),
  source_url text NOT NULL CHECK (btrim(source_url) <> ''),
  read_on    date NOT NULL,
  left_address text
);
COMMENT ON TABLE island.place_phone_check IS
  'Which number in organizations.phone (first or second, 0 = neither) is the place''s own business line, and the page that shows it. v_island_place shows no number without a row. phone = the value judged: an edit there hides the number until a new row judges it. left_address = the address that page says the place has left, hidden while organizations still holds it.';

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

-- the first number is the one the island directory prints under the place's name, on the page the place came from
INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on)
SELECT o.id, o.phone, 1, o.source_url, DATE '2026-12-25'
  FROM public.organizations o
 WHERE o.phone IS NOT NULL AND o.source_url IS NOT NULL
   AND o.id = ANY (ARRAY[
    '012c550f-9d69-4eba-a9a9-066c62f6c487', '0358df78-bfd9-4f9e-9475-c795a484c89e', '036a57e9-648a-4735-81a4-34a08c0321ae',
    '0555c84c-dc76-41fe-b0a7-dc214021c53a', '0732da79-0f15-4046-9582-396b75071670', '094631ae-9db2-4ed0-920e-20b4cdabfb11',
    '125136ea-c509-4149-9f5e-ec13d9907f67', '1435a8b6-6cb7-4519-bb75-975016d5c89d', '1469ed27-7823-470f-ab77-7881d838b62e',
    '15d26875-fe26-4d92-991b-03a055eed2f6', '16778395-17da-4a32-90aa-c08d4f8433ed', '1fa6ce8e-24d7-47c5-ad7b-134f5a083377',
    '26165fee-1db6-4bba-9abc-5a9aef4cd35c', '2741f557-280d-4129-897e-3958b3134beb', '2766b49a-0269-40f6-8087-630114e497ec',
    '29a9438d-5d81-485e-b185-8e20c69c4652', '2b9ff28a-fc19-4e1a-b482-69d88b8f45f2', '3360b1e8-b510-4f99-ab06-6bcc46a6ecb8',
    '35e24b18-0929-4789-825b-2ae43145fe91', '360d5faf-e871-4402-96a9-47f998401299', '3b5540b2-e72f-4fcd-ab9f-3e9d75d69218',
    '3d5efafb-ad30-4b2a-8131-1528ac6e1577', '3d955431-d388-4979-a2f0-bddcf6641541', '40774545-3942-4871-aed5-c1de610ba001',
    '43937d64-ae6e-466b-9912-d5442ebe37ed', '443b8c91-4e05-494c-bd8a-d035aecdbfeb', '44ba1d4b-eed6-47f5-a46e-6991a6d22639',
    '4596d3f6-54fd-45e7-bda3-0df04ec0909c', '480ee528-015d-4185-ab87-ba8f9a46cc05', '48cd2021-c862-48ff-9dcd-abfdc91695d7',
    '492005a7-2eee-4890-a3c7-c90e78ab7369', '4f3b572e-931a-4db7-878f-6a54b3964609', '4ffdec37-0be5-4cc1-88cc-891afa3740f0',
    '52b9363b-4369-4aa1-bb2c-951efa518508', '56569b85-73f0-4468-9584-5dd62dd8abc9', '573ffdd7-a222-4444-87d0-e510af34ccf2',
    '595d6539-a037-4de5-9700-3eb8fcc1e54c', '5ac3d5f5-50c1-4942-9515-c46fd2e7816c', '5cf01e8c-8170-448c-aa7c-82410169e265',
    '605018a0-8ba2-49d7-aa0b-019e054ad5a2', '605c52e7-265f-4cab-b119-18ef2eb92dda', '6197ef84-0ba2-4075-9007-2baeec903283',
    '64ee431b-90f1-429e-9533-56088d028b73', '664d194c-6eeb-4a17-a9bc-a156c983de37', '66a9763f-4ddf-4e9a-af00-b721ef19ab9c',
    '69c4dca0-695b-460f-8fe7-1023af6202b2', '6b5787ea-d1a0-49c8-8ee8-ce93e5800d3d', '6bf89f2d-8450-40b0-9c2b-7a359f02aa51',
    '6e3a09fb-7a79-4cb8-a253-72af439ae2d4', '6e4744c4-9449-459b-a91b-e969b1a3bc40', '713bd025-51eb-42ae-97d4-5ef3aaf869fc',
    '734c3b30-5ead-4a79-9650-3d9fd0eb1c6c', '74d3354e-c273-4bc5-9c0e-e0331c972dd5', '7c169b8f-cc11-4a39-8eab-7a1255a2a873',
    '7c1f0c90-b6bd-47ea-a0b7-591b945c94be', '815cec20-fb7f-4d9a-8461-6d242de5ab85', '84157748-582a-46e9-abf8-c857238688e4',
    '852514ea-f575-4073-a4b4-42505cef8a4d', '87035c4f-49d0-45a3-9924-2dc8f1e1da0a', '88a499d0-644d-4705-8f11-53f091ffdcb5',
    '8a3553b7-ade9-4169-ac2d-23085f2a9568', '8c3122fe-16f3-45a1-9683-508cd7f089f1', '8d184376-b3c1-4ef5-b74c-e8828bd1fb4e',
    '8e071958-5c66-4e32-aabe-02b545956389', '95de6945-ef20-4321-8d7a-800f02ba777e', '97b59b8e-fd47-451c-9eec-66f557a7a8bf',
    '98d8d079-831f-4181-bd9f-fe53445e48ff', '9db1195d-ab8f-4bea-b9c5-38083be1ae09', 'a1885a5a-1861-4cf3-a2dd-629a2b3e9623',
    'a7886b34-983f-4f4b-93c8-748ac6f5e8f6', 'ab8ad494-2978-49c1-9728-b6e0afdcff16', 'ac2877f1-52c7-421a-b27f-8abf81296fcc',
    'ac8a572a-b40c-43ed-83fa-40c6c9fe96cb', 'ad796691-fbc8-478a-b25a-b7177acd5803', 'b258f1ba-7410-490a-b3b1-8714b1b359bf',
    'b33a6979-7df1-4496-9c91-134ba69ddbe2', 'b4fca640-39f2-41bf-8ce1-d1e4d8ede5a9', 'b8850ed2-6bef-4e43-a83d-b5ff20b409e2',
    'b9aba03c-6e71-43bf-b82d-a33130f0d0b9', 'bcc0bd75-060f-40e6-967c-3d65ae68f50e', 'bd028d62-c6bd-409f-80ae-1566e1a87517',
    'bd5b9629-ae01-4a68-ac5d-f03f7c3c7092', 'bdcac733-bd47-4cfb-9ba4-70635f1a4233', 'bfd4e989-4598-4d75-a593-14dd21d617cd',
    'c104af2e-cdab-43a1-9806-91eebdab9100', 'c49c0d02-0b79-4673-a841-521e145a76a6', 'c64cb065-77eb-4198-8aeb-07e131758546',
    'c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 'cab0f4c6-d619-4346-881e-25236aa78b34', 'd04bee48-6966-440d-bfbf-a54f48d4e575',
    'd46c1222-e3d8-4691-bfb1-55c394e68d11', 'd7ce7545-6214-429c-8b82-4f72078dfe9c', 'd9589ac8-b8f4-4ec2-987d-7207f6b908a5',
    'da3c1569-6932-433b-86d8-d64bcdc546cd', 'e033ee9d-a6fb-47e8-9496-74fcdad144c8', 'e1f00fec-3a29-4abf-a54f-7ccd8768b70e',
    'e5bb7c67-0443-4615-98ad-065b20334fa0', 'ed0d8b6a-c0d7-449d-98c2-6d6e60fbb66d', 'ef945816-dda2-4c36-a69c-132a35db2219',
    'f03c72ce-07c7-412d-a07f-a77abb337d14', 'f04c6431-2e45-4e15-b78b-e19fd115d8b1', 'f11ec789-4f49-42ff-ad13-b3f561478838',
    'f28db1b8-52d4-4a8b-a837-127ae4243d8a', 'f32d272d-7887-4eb8-b0f8-f4ee33e02450', 'f4effe84-9287-4b58-80d3-29a4b5db3166',
    'f8bcccc7-d452-40f4-b4aa-dc5b5c210704', 'faf2309b-863d-4e22-a5c2-0b8f825b24d9', 'fe783426-1726-4aba-b0ed-1d5bc398f107',
    'fe8623d4-3036-43e5-b26f-54100b201e9d'
   ]::uuid[]);

INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on)
SELECT o.id, o.phone, v.own_no, coalesce(v.source_url, o.website), DATE '2026-12-25'
  FROM (VALUES  -- no source_url: the place's own site
  ('6da5bad4-5459-48f7-a7c3-eead7703f381', 2, NULL),  -- SERIAL DIVERS
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 2, NULL),  -- KALINAS & TAINOS
  ('006c61fa-2203-4f7e-96dc-803d17c8e44c', 0, NULL),  -- AMIS ST. BARTH RESTAURANT
  ('cbf12155-b8e3-45c3-8d56-2ea1ca6cece7', 0, NULL),  -- AUBERGE DE LA PETITE ANSE
  ('162ba8e0-f587-400b-9e74-7c4998b80fe7', 0, NULL),  -- BARRY CLUB
  ('bffbd280-7a54-4fed-a83c-68fd628e555d', 0, NULL),  -- FLEUR DE LUNE
  ('42a0c337-18d7-4a91-859c-3bea09dd6ff7', 0, NULL),  -- LE TI ST-BARTH
  ('cb95f317-9164-4eb4-92aa-a9fac616e771', 0, NULL),  -- MODJO
  ('3cb50267-8b37-43a2-a769-1a95732b1d5d', 0, NULL),  -- SEA MEMORY
  ('0e6ae84d-1c43-42ba-b6e0-e9e817368126', 1, 'https://us.louisvuitton.com/eng-us/point-of-sale/france/louis-vuitton-st-barthelemy-gustavia'),  -- LOUIS VUITTON
  ('399d631c-a3be-4d42-92eb-02a5d27041e7', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/bar-des-pres-sb/'),  -- BAR DES PRES
  ('6b083895-14b0-48ed-b960-f142e7da8130', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/le-papillon-ivre/'),  -- LE PAPILLON IVRE
  ('d8e9bb3e-fb19-44ba-82db-06dc388f605e', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/mamo-sb/'),  -- MAMO ST BARTH
  ('3140f245-1a6a-4f3c-83fe-d0c225fe1351', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/nyama/'),  -- NYAMA ST BARTH
  ('d4025441-da92-4958-b16e-277b789e701c', 1, 'https://www.access.sb/en/st-barts/restaurants/lunch/ticorail/'),  -- TI'CORAIL
  ('d5c57172-e35f-44b0-9c11-63838a51ea12', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/les-bananiers/'),  -- LES BANANIERS
  ('beb20810-0e58-492c-a107-497af4315ce1', 0, 'https://www2.luxuryhomes-stbarth.com/contact/'),  -- an estate agency at the same address prints it as its own
  ('0eed1de5-4de5-4105-afeb-6e62f54bef44', 0, 'https://www.directory-saintbarth.com/fr/categorie/bijouterie-joaillerie-horlogerie'),  -- listed under its owner's name
  ('9177d233-cd26-4e89-a416-f4ee88306aac', 1, 'https://www.access.sb/en/st-barts/hotels/5-star-hotel/guanahani/'),  -- ROSEWOOD LE GUANAHANI, under Airelles now
  ('314ba529-e949-4946-8107-721a94426c17', 1, 'https://it.mc2saintbarth.com/pages/stores-mc2'),  -- MC2 PIPIRI BOUTIQUE
  ('09a5df45-3048-41e0-9278-c330719d5ea3', 1, 'https://www.directory-saintbarth.com/fr/recherche?q=opticien'),  -- L'OPTICIEN
  ('e75faf91-803c-49bc-9ba1-3f16d230af8b', 0, 'https://museesstbarth.com/fr/page/brigantin-index'),  -- MUSEE: its own page prints another number, ours is the town hall's
  ('9a201894-ab8e-45c2-8c17-f861adad425a', 0, 'https://www.access.sb/fr/st-barth/restaurants/petit-dejeuner/grain-de-sel/')  -- LE GRAIN DE SEL: three listings, three numbers
  ) v(org_id, own_no, source_url)
  JOIN public.organizations o ON o.id = v.org_id::uuid
 WHERE o.phone IS NOT NULL AND coalesce(v.source_url, o.website) IS NOT NULL;

-- places that have left the address organizations still holds, by the page named
INSERT INTO island.place_phone_check (org_id, phone, own_no, source_url, read_on, left_address)
SELECT o.id, o.phone, v.own_no, v.source_url, DATE '2026-12-25', btrim(o.address)
  FROM (VALUES
  ('1c44cb21-1f75-48b3-94d5-660e2ca3ea40', 1, 'https://www.access.sb/en/st-barts/restaurants/dinner/yosushimania/'),  -- YO SUSHI MANIA: delivers, no longer has a room
  ('526c28c4-6942-4013-a7dd-81e9a639e1fb', 0, 'https://www.access.sb/en/st-barts/shopping/jewelry/bijoux-de-la-mer-loriginal/'),  -- BIJOUX DE LA MER: closed
  ('d1fe2798-13aa-46b8-adc1-8369d3470959', 0, 'https://www.access.sb/en/st-barts/shopping/fashion-accessories/montaigne-market/'),  -- MONTAIGNE MARKET: closed
  ('90aa4c47-b498-4d5d-bb26-bd9df51481b7', 0, 'https://www.access.sb/en/st-barts/restaurants/dinner/casa-coloniale/'),  -- LE BETE A Z'AILES: Casa Coloniale has its room
  ('c07a447c-f411-4c17-910c-b8ebb20af361', 0, 'https://www.access.sb/en/st-barts/bars-clubs/clubs/barry/'),  -- CASA - ST BARTH: Barry Club has its room
  ('2558d800-125d-4bf8-b089-f48866a1a95c', 0, 'https://airelles.com/fr/destination/saint-barthelemy/restaurants')  -- BEACH HOUSE: its hotel lists its restaurants without it
  ) v(org_id, own_no, source_url)
  JOIN public.organizations o ON o.id = v.org_id::uuid
 WHERE o.phone IS NOT NULL;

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
         o.phone AS phones,
         nullif(btrim(coalesce(h.address, o.address)),
                (SELECT c.left_address FROM island.place_phone_check c WHERE c.org_id = l.org_id)) AS address,
         -- one unreadable day must not fail the whole list
         CASE WHEN pg_input_is_valid(left(o.metadata->>'scraped_at', 10), 'date')
              THEN left(o.metadata->>'scraped_at', 10)::date ELSE o.created_at::date END AS read_on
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
         CASE WHEN n.own_no > 0 AND count(*) OVER (PARTITION BY n.tel) = 1 THEN n.tel END AS phone_shown,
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
       CASE WHEN r.phone_shown IS NOT NULL THEN r.checked_on
            WHEN r.address_shown <> '' THEN r.read_on END AS contact_read_on
  FROM reached r
  LEFT JOIN island.place_about a ON a.org_id = r.org_id;

COMMENT ON VIEW public.v_island_place IS
  'Concierge app place directory: restaurants, shops, hotels, groceries and activities with address-grade points and public links. '
  'Kinds from island.place_kind_rule, exceptions from island.place_member. phone (E.164) is the business''s own line as judged in island.place_phone_check, or null, '
  'contact_read_on the day it was read (without a phone, the day the address was read). No email or owner fields.';

REVOKE ALL ON public.v_island_place FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_place TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_place RESET (security_invoker);

COMMIT;
