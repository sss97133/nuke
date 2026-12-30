-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_concierge_one_reading_per_menu.sql
-- Proves 20261230063000_concierge_one_reading_per_menu.sql: a printed-guide row leaves a menu once the restaurant's own newer
-- menu repeats it or is at least half its size, and only then; every reader gives the same shelf; a shop or menu with one
-- reading answers as before; a menu's sections come in the order of a meal, a page of several menus in its own; a description
-- loses marks and entities and gets its line breaks back without losing a word; phones reach none of it but through the readers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.concierge_products') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;

CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, city text, logo_url text, website text);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL,
  description text, kind text NOT NULL DEFAULT 'retail_item', price numeric, currency text NOT NULL DEFAULT 'EUR',
  method text, observed_at timestamptz NOT NULL, provenance jsonb NOT NULL DEFAULT '{}', media jsonb NOT NULL DEFAULT '[]',
  structured_data jsonb NOT NULL DEFAULT '{}', access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live',
  is_superseded boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
CREATE VIEW public.v_island_place AS SELECT id AS org_id, business_name AS name, 'restaurant'::text AS kind, website FROM public.organizations;
CREATE FUNCTION public.mag_canon_brand_base(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(raw)) $$;
CREATE FUNCTION public.o(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5('org' || n)::uuid $$;

-- The readers as they are live: the bodies from the migrations that last wrote them.
\set products `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_products(/,/^\$function\$;/p' supabase/migrations/20261225104100_concierge_shop_one_piece.sql`
:products
\set types `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_types(/,/^\$function\$;/p' supabase/migrations/20261225104100_concierge_shop_one_piece.sql`
:types
\set directory `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_directory(/,/^\$function\$;/p' supabase/migrations/20261225081200_concierge_shop_public_reader.sql`
:directory
GRANT EXECUTE ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text),
  public.mag_shop_types(uuid), public.mag_shop_directory() TO anon, authenticated, service_role;
\ir ../migrations/20261230053000_island_shelf.sql
RESET lock_timeout; RESET statement_timeout;

INSERT INTO public.organizations (id, business_name) VALUES (o(1), 'Two readings'), (o(2), 'Printed only'), (o(3), 'Printed later'),
  (o(4), 'Own reading not public'), (o(5), 'Shop with a printed menu'), (o(6), 'One shop'), (o(7), 'Two printed guides'),
  (o(8), 'Part of a menu'), (o(9), 'Written out of order'), (o(10), 'Several menus');
-- The printed guide of 2024, and each restaurant's own menu of 2026. A batch shares its created_at, as a real reading does.
INSERT INTO public.concierge_products (org_id, name, kind, price, method, observed_at, created_at, structured_data)
SELECT o(v.n), v.name, v.kind, v.price, v.method, v.seen::timestamptz, v.seen::timestamptz, jsonb_build_object('section', v.section)
  FROM (VALUES
    (1, 'Old lobster', 'dish', 40, 'publication_ocr', '2024-01-01', 'Mains'), (1, 'Old rum', 'drink', 12, 'publication_ocr', '2024-01-01', 'Rum'),
    (1, 'Whisky one', 'drink', 20, 'menu_sweep', '2026-07-01', 'Whisky'), (1, 'Whisky two', 'drink', 22, 'menu_sweep', '2026-07-01', 'Whisky'),
    (1, 'Whisky three', 'drink', 23, 'menu_sweep', '2026-07-01', 'Whisky'),
    (1, 'Lobster', 'dish', 62, 'menu_sweep', '2026-07-01', 'Starters'), (1, 'Beignet', 'dish', 18, 'menu_sweep', '2026-07-01', 'Desserts'),
    (1, 'Tartare', 'dish', 30, 'menu_sweep', '2026-07-01', 'Starters'), (1, 'Water', 'drink', 8, 'menu_sweep', '2026-07-01', NULL),
    (2, 'Printed fish', 'dish', 30, 'publication_ocr', '2024-01-01', 'Fish'), (2, 'Printed wine', 'drink', 30, 'publication_ocr', '2024-01-01', 'Wine'),
    (3, 'Site fish', 'dish', 30, 'menu_sweep', '2023-01-01', 'Fish'), (3, 'Printed meat', 'dish', 35, 'publication_ocr', '2024-01-01', 'Meat'),
    (4, 'Printed crab', 'dish', 30, 'publication_ocr', '2024-01-01', 'Crab'),
    (5, 'Printed tea', 'drink', 9, 'publication_ocr', '2024-01-01', 'Tea'), (5, 'Printed cake', 'dish', 9, 'publication_ocr', '2024-01-01', 'Cake'),
    (8, 'Soupe de poissons, rouille / Fish soup', 'dish', 9, 'publication_ocr', '2024-01-01', NULL), (8, 'Colombo', 'dish', 9, 'publication_ocr', '2024-01-01', NULL),
    (8, 'Ribs', 'dish', 9, 'publication_ocr', '2024-01-01', NULL), (8, 'Soupe de poissons, rouille (Fish soup)', 'dish', 11, 'menu_sweep', '2026-07-01', 'Soupes'),
    (9, 'Tarte', 'dish', 9, 'menu_sweep', '2026-07-01', 'Desserts'), (9, 'Frites', 'dish', 9, 'menu_sweep', '2026-07-01', 'Accompagnements Sides'),
    (9, 'Boeuf', 'dish', 9, 'menu_sweep', '2026-07-01', 'Viandes | Meats'), (9, 'Mojito', 'drink', 9, 'menu_sweep', '2026-07-01', 'House Pours'),
    (9, 'Nuggets', 'dish', 9, 'menu_sweep', '2026-07-01', 'Menu enfant'), (9, 'Thon', 'dish', 9, 'menu_sweep', '2026-07-01', 'Crudo'),
    (9, 'Penne', 'dish', 9, 'menu_sweep', '2026-07-01', 'Pâtes - Pastas'), (9, 'Accras', 'dish', 9, 'menu_sweep', '2026-07-01', 'Entrées - Starters'),
    (9, 'Plateau', 'dish', 9, 'menu_sweep', '2026-07-01', 'Sushi Platters'), (9, 'Granola', 'dish', 9, 'menu_sweep', '2026-07-01', 'Breakfast'),
    (10, 'c1', 'dish', 9, 'menu_sweep', '2026-07-01', 'Creole Menu - Desserts'), (10, 'c2', 'drink', 9, 'menu_sweep', '2026-07-01', 'Wine'),
    (10, 'c3', 'dish', 9, 'menu_sweep', '2026-07-01', 'Creole Menu - Starters'), (10, 'c4', 'dish', 9, 'menu_sweep', '2026-07-01', 'Brunch'),
    (7, 'First guide', 'dish', 9, 'publication_ocr', '2023-01-01', 'Soup'), (7, 'Second guide', 'dish', 10, 'publication_ocr', '2024-01-01', 'Soup')
  ) v(n, name, kind, price, method, seen, section);
INSERT INTO public.concierge_products (org_id, name, kind, method, observed_at, access_tier, status, is_superseded) VALUES
  (o(4), 'Partner crab', 'dish', 'menu_sweep', '2026-07-01', 'gated', 'live', false), (o(4), 'Retired crab', 'dish', 'menu_sweep', '2026-07-01', 'public', 'retired', false),
  (o(4), 'Replaced crab', 'dish', 'menu_sweep', '2026-07-01', 'public', 'live', true);
INSERT INTO public.concierge_products (org_id, name, method, observed_at, structured_data, description) VALUES
  (o(5), 'Cap', 'shopify_public_feed', '2026-07-01', '{"product_type": "Hat"}', NULL),
  (o(6), 'Shorts', 'shopify_public_feed', now(), '{"product_type": "Swim", "brand": "House"}', 'Quick-dry shorts, made in Italy.'),
  (o(6), 'Towel', NULL, '2026-07-01', '{"product_type": "Beach"}', NULL);

CREATE FUNCTION public.shelf(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(p->>'name', ', ' ORDER BY p->>'name') FROM json_array_elements(public.mag_shop_products(o(n), p_limit => 200)->'products') p $$;
CREATE FUNCTION public.whole(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(E'\n', public.mag_shop_products(o(n)), public.mag_shop_products(o(n), p_with_media => true, p_order => 'name'),
    (SELECT string_agg(t::text, ' ') FROM public.mag_shop_types(o(n)) t), (SELECT d::text FROM public.mag_shop_directory() d WHERE d.org_id = o(n))) $$;
GRANT EXECUTE ON FUNCTION public.ok(text, boolean), public.o(integer), public.shelf(integer), public.whole(integer) TO anon;
CREATE TABLE public.t_before AS SELECT n, public.whole(n) AS said FROM generate_series(1, 10) n;
CREATE TABLE public.t_shelf AS SELECT shelf_org_id, org_id, offers, pieces, as_of FROM public.v_island_shelf;
GRANT SELECT ON public.t_before, public.t_shelf TO anon;
SELECT ok('before: the menu holds both readings', shelf(1) LIKE '%Old lobster%' AND shelf(1) LIKE '%Tartare%');

-- As on production: a new table or view starts open to phones, and the guard refuses a view they could write through.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
\ir ../migrations/20261014214500_view_write_guard.sql
\ir ../migrations/20261230063000_concierge_one_reading_per_menu.sql
RESET lock_timeout; RESET statement_timeout;

SET ROLE anon;
SELECT ok('a menu read from the restaurant drops the printed one', shelf(1) = 'Beignet, Lobster, Tartare, Water, Whisky one, Whisky three, Whisky two');
SELECT ok('a printed menu with nothing newer stays', shelf(2) = 'Printed fish, Printed wine');
SELECT ok('so does one printed after the restaurant''s own', shelf(3) = 'Printed meat, Site fish');
SELECT ok('a reading guests cannot see replaces nothing', shelf(4) = 'Printed crab');
SELECT ok('a shop''s own pieces do not replace a menu', shelf(5) = 'Cap, Printed cake, Printed tea');
SELECT ok('one printed guide does not replace another', shelf(7) = 'First guide, Second guide');
SELECT ok('a reading of part of the menu drops only what it repeats', shelf(8) = 'Colombo, Ribs, Soupe de poissons, rouille (Fish soup)');
SELECT ok('the other shelves answer as before, to the letter', (SELECT count(*) = 8 AND bool_and(public.whole(b.n) = b.said) FROM public.t_before b WHERE b.n NOT IN (1, 8)));
SELECT ok('types and the shop list count the same menu',
  (SELECT string_agg(t.type || t.n, ' ' ORDER BY t.type) = 'Desserts1 Starters2 Whisky3' FROM public.mag_shop_types(o(1)) t)
  AND (SELECT d.live_products = 7 FROM public.mag_shop_directory() d WHERE d.org_id = o(1)));
SELECT ok('and so does the island''s list, which keeps its columns',
  (SELECT pieces = 7 AND offers = 'menu' AND as_of = '2026-07' AND org_id = o(1) FROM public.v_island_shelf WHERE shelf_org_id = o(1))
  AND NOT EXISTS (SELECT shelf_org_id, org_id, offers, pieces, as_of FROM public.t_shelf WHERE shelf_org_id NOT IN (o(1), o(3), o(5), o(7), o(8))
                  EXCEPT SELECT shelf_org_id, org_id, offers, pieces, as_of FROM public.v_island_shelf));
SELECT ok('while a printed row is on the menu, its date is the oldest', (SELECT array_agg(s.as_of ORDER BY n) = ARRAY['2024', '2023', '2024', '2023', '2024']
  FROM unnest(ARRAY[2, 3, 5, 7, 8]) n JOIN public.v_island_shelf s ON s.shelf_org_id = o(n)));
SELECT ok('sections in the order of a meal', (SELECT sections = ARRAY['Starters', 'Desserts', 'Whisky'] FROM public.v_island_shelf WHERE shelf_org_id = o(1))
  AND (SELECT sections = ARRAY['Breakfast', 'Entrées - Starters', 'Crudo', 'Sushi Platters', 'Pâtes - Pastas', 'Viandes | Meats', 'Accompagnements Sides', 'Desserts', 'Menu enfant', 'House Pours']
         FROM public.v_island_shelf WHERE shelf_org_id = o(9)));
SELECT ok('a page of several menus keeps its own order, drinks last',
  (SELECT sections = ARRAY['Creole Menu - Desserts', 'Creole Menu - Starters', 'Brunch', 'Wine'] FROM public.v_island_shelf WHERE shelf_org_id = o(10)));
SELECT ok('a shop has no sections', (SELECT offers = 'shop' AND sections IS NULL FROM public.v_island_shelf WHERE shelf_org_id = o(6)));
SELECT ok('phones reach the shelf only through its readers', NOT has_table_privilege('anon', 'public.concierge_shelf_piece', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.concierge_shelf_piece', 'SELECT') AND NOT has_function_privilege('anon', 'public.mag_shelf_text(text)', 'EXECUTE')
  AND has_function_privilege('anon', 'public.mag_shop_types(uuid)', 'EXECUTE') AND has_table_privilege('anon', 'public.v_island_shelf', 'SELECT'));
RESET ROLE;

-- Descriptions, each in the shape one of the shops' own pages left it.
CREATE FUNCTION public.reads(what text, raw text, clean text) RETURNS text LANGUAGE sql AS
$$ SELECT public.ok(what || ' (' || coalesce(public.mag_shelf_text(raw), 'null') || ')', public.mag_shelf_text(raw) IS NOT DISTINCT FROM clean) $$;
SELECT reads('joined lines get their breaks back', 'Swim shorts for babiesAdjustable inner elastic waistbandSpecial external label \"My first House\"Side leg length: 6.9\"',
  E'Swim shorts for babies\nAdjustable inner elastic waistband\nSpecial external label "My first House"\nSide leg length: 6.9"');
SELECT reads('names keep their capitals', 'Bookings for CrossFit go through WhatsApp or YouTube. McLaren and JamesPerse too.', 'Bookings for CrossFit go through WhatsApp or YouTube. McLaren and JamesPerse too.');
SELECT reads('one join alone is left', 'A dress by macDonald', 'A dress by macDonald');
SELECT reads('entities become their signs', 'Silk &amp; linen, 5.9&Prime; wide, l&rsquo;&eacute;t&eacute; &#8482; a&nbsp;b', 'Silk & linen, 5.9″ wide, l’été ™ a b');
SELECT reads('page-builder marks go, the words between them stay', '[et_pb_section fb_built= »1&Prime; custom_margin= »0px||||false|false »][et_pb_text]CASADEI[/et_pb_text][et_pb_row _builder_ver', 'CASADEI');
SELECT reads('nothing but marks is nothing', '[vc_row][vc_column][/vc_column][/vc_row]', NULL);
SELECT reads('script and style go, the text after them stays',
  E'.shogun-editor .bodyLoading {\n  display: none !important;\n}\n  COMPLIMENT YOUR ROUTINE\n   {\n "__shgProductCallback": { "id": "s-1", "format": "${{amount}}", "cb": { "x": [1] } } }();\n FAQS  Is it sticky? No.',
  E'COMPLIMENT YOUR ROUTINE\nFAQS Is it sticky? No.');
SELECT reads('text that is still code is not served', 'window.SHOGUN = window.SHOGUN || new Array(); ABOUT THE COLLABORATION', NULL);
SELECT reads('prose with the same words is', 'Click here, opens in a new window. The perfect blend of form and function (and warm). In "Navy": last pieces.',
  'Click here, opens in a new window. The perfect blend of form and function (and warm). In "Navy": last pieces.');
SELECT reads('a script cut short goes to the end', E'KEY INGREDIENTS { "__shgImage": { "uuid": "s-1" }, "sty', 'KEY INGREDIENTS');
SELECT reads('a style rule in the middle goes too', 'Hand wash cold. .sr-only-product-1 { position: absolute; width: 1px; } a:not([target="_blank"]) > span.x-1 { display: none; } Lay flat.', 'Hand wash cold. Lay flat.');
SELECT reads('brackets and braces a shop typed stay', 'Sizes [S, M, L] {limited}', 'Sizes [S, M, L] {limited}');
SELECT reads('paragraphs stay', E'First.\n\n\n\nSecond.  \n Third.', E'First.\n\nSecond.\nThird.');
SELECT ok('no text is no text', public.mag_shelf_text(NULL) IS NULL AND public.mag_shelf_text('') IS NULL);
UPDATE public.concierge_products SET description = 'Silk &amp; linen' WHERE name = 'Shorts';
SET ROLE anon;
SELECT ok('the shelf serves the clean text', (SELECT p->>'description' = 'Silk & linen' FROM json_array_elements(public.mag_shop_products(o(6))->'products') p WHERE p->>'name' = 'Shorts'));
RESET ROLE;
