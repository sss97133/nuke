-- scripts/ci/run-db-contracts.sh test_island_shelf.sql
-- Fresh PG17 only. A place offers its own shelf; a business held twice is matched by its website and name, never by one of
-- them alone; a shelf says whether it is a menu or a shop and how old it is; a phone reads the view and not the table.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;
CREATE FUNCTION public.org(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(n::text)::uuid $$;
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, website text);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, kind text,
  method text, observed_at timestamptz NOT NULL, access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live',
  is_superseded boolean DEFAULT false);
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.listed (org_id uuid, kind text, name text, website text);
CREATE VIEW public.v_island_place AS SELECT * FROM public.listed;

INSERT INTO public.organizations VALUES (org(1), 'Boutique', 'https://one.test'), (org(2), 'La Guerite Beach', 'https://www.guerite.test/fr'),
  (org(3), 'La Guerite', NULL), (org(4), 'Hotel Grill', 'https://hotel.test/grill'), (org(5), 'Hotel', NULL), (org(6), 'Hotel Bar', NULL),
  (org(7), 'Twice Menu', 'https://twice.test'), (org(8), 'Twice', NULL), (org(9), 'Books', NULL), (org(10), 'Old Table', NULL),
  (org(11), 'Elsewhere', 'https://elsewhere.test'), (org(12), 'Closed', NULL), (org(13), 'Other Name', 'https://named.test'), (org(14), 'Named', NULL);
INSERT INTO public.listed VALUES (org(1), 'shop', 'Boutique', 'https://one.test'), (org(3), 'restaurant', 'LA GUERITE', 'http://guerite.test'),
  (org(5), 'hotel', 'Hotel', 'https://hotel.test'), (org(6), 'restaurant', 'Hotel Bar', 'https://hotel.test/bar'),
  (org(8), 'restaurant', 'Twice', 'https://twice.test'), (org(9), 'shop', 'Books', NULL), (org(10), 'restaurant', 'Old Table', NULL),
  (org(12), 'shop', 'Closed', NULL), (org(14), 'restaurant', 'Named', 'https://named.test'), (NULL, 'beach', 'Beach', NULL);
INSERT INTO public.concierge_products (org_id, name, kind, method, observed_at)
SELECT org(o), 'x', k, m, d::timestamptz FROM (VALUES (1, 'retail_item', 'feed', '2026-07-21'), (1, 'retail_item', 'feed', '2026-07-03'), (1, 'dish', 'feed', '2026-07-01'),
  (2, 'dish', 'menu_sweep', '2026-07-03'), (4, 'dish', 'menu_sweep', '2026-07-03'), (7, 'dish', 'menu_sweep', '2026-07-03'),
  (8, 'dish', 'menu_sweep', '2026-07-02'), (8, 'drink', 'publication_ocr', '2024-01-01'), (9, 'dish', 'publication_ocr', '2024-01-01'),
  (10, 'dish', 'publication_ocr', '2024-01-01'), (11, 'retail_item', 'feed', '2026-07-20'), (13, 'dish', 'menu_sweep', '2026-07-03')) t(o, k, m, d);
INSERT INTO public.concierge_products (org_id, name, kind, method, observed_at, access_tier, status, is_superseded) VALUES
  (org(12), 'x', 'retail_item', 'feed', '2026-07-20', 'partner', 'live', false), (org(12), 'x', 'retail_item', 'feed', '2026-07-20', 'public', 'retired', false),
  (org(12), 'x', 'retail_item', 'feed', '2026-07-20', 'public', 'live', true), (org(1), 'x', 'retail_item', 'feed', '2026-12-20', 'partner', 'live', false);
\ir ../migrations/20261230053000_island_shelf.sql

CREATE FUNCTION public.reads(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT format('%s %s %s %s', coalesce((SELECT o.i::text FROM generate_series(1, 14) o(i) WHERE org(o.i) = s.org_id), '-'), s.offers, s.pieces, s.as_of)
    FROM public.v_island_shelf s WHERE s.shelf_org_id = org(n) $$;
GRANT EXECUTE ON FUNCTION public.reads(integer), public.ok(text, boolean), public.org(integer) TO anon;
SET ROLE anon;
SELECT ok('a place''s own shelf, counted by the public rule, with its month', reads(1) = '1 shop 3 2026-07');
SELECT ok('a business held twice: same website, and a name that begins the same', reads(2) = '3 menu 1 2026-07');
SELECT ok('a website two places share names neither', reads(4) = '- menu 1 2026-07');
SELECT ok('a place with its own shelf keeps it', reads(7) = '- menu 1 2026-07' AND reads(8) = '8 menu 2 2026-07');
SELECT ok('a menu filed under a shop is offered nowhere', reads(9) = '- menu 1 2024');
SELECT ok('a printed guide gives its year, not a month', reads(10) = '10 menu 1 2024');
SELECT ok('no listed place, still a shelf', reads(11) = '- shop 1 2026-07');
SELECT ok('partner-only, retired and superseded pieces make no shelf', reads(12) IS NULL);
SELECT ok('the website alone is not enough', reads(13) = '- menu 1 2026-07');
SELECT ok('one row per shelf, and no place twice', (SELECT count(*) = count(DISTINCT shelf_org_id) AND count(org_id) = count(DISTINCT org_id) AND count(*) = 9 FROM public.v_island_shelf));
RESET ROLE;
SELECT ok('a phone reads the view, not the table behind it', has_table_privilege('anon', 'public.v_island_shelf', 'SELECT')
  AND NOT has_table_privilege('anon', 'public.concierge_products', 'SELECT') AND NOT has_table_privilege('anon', 'public.v_island_shelf', 'INSERT'));
