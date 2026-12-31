-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_concierge_pieces_across_shops.sql
-- Proves 20261231221500_concierge_pieces_across_shops.sql: words find pieces in every shop, one from each before a second from any;
-- each word begins a word of the piece; dishes, private and replaced rows and pieces with no photograph stay out; a price read more
-- than 7 days ago is not given; a saved id answers with the row that took its place, or not at all; a rate is never a price;
-- and a collection's request opens as one row per piece, which guests can't read and a damaged list can't break.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.concierge_products') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;
CREATE FUNCTION public.o(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5('org' || n)::uuid $$;
CREATE FUNCTION public.p(t text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5('piece' || t)::uuid $$;

CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY, org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, description text,
  kind text NOT NULL DEFAULT 'retail_item', price numeric, currency text NOT NULL DEFAULT 'EUR', price_unit text NOT NULL DEFAULT 'each',
  source text, method text, observed_at timestamptz NOT NULL DEFAULT now(), provenance jsonb NOT NULL DEFAULT '{}',
  media jsonb NOT NULL DEFAULT '{"images":["https://x.test/a.jpg"]}', structured_data jsonb NOT NULL DEFAULT '{}',
  access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live', is_superseded boolean NOT NULL DEFAULT false,
  superseded_by uuid, created_at timestamptz NOT NULL DEFAULT now());
CREATE VIEW public.concierge_shelf_piece AS SELECT *, structured_data->>'product_type' AS section FROM public.concierge_products
  WHERE status = 'live' AND NOT is_superseded AND access_tier = 'public';
CREATE TABLE public.concierge_inquiries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz NOT NULL DEFAULT now(),
  subject_kind text NOT NULL, subject text NOT NULL, context jsonb DEFAULT '{}', status text DEFAULT 'requested');
CREATE FUNCTION public.mag_canon_brand_base(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(raw)) $$;
CREATE FUNCTION public.mag_shelf_text(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT raw $$;
\set products `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_products(/,/^\$function\$;/p' supabase/migrations/20261231045500_mag_shop_rate_held_back.sql`
:products
\ir ../migrations/20261231221500_concierge_pieces_across_shops.sql

INSERT INTO public.organizations VALUES (o(1), 'Shop one'), (o(2), 'Shop two'), (o(3), 'Boats');
INSERT INTO public.concierge_products (id, org_id, name, price, currency, price_unit, kind, observed_at, structured_data, access_tier, media) VALUES
  (p('a1'), o(1), 'Linen dress A', 100, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('a2'), o(1), 'Linen dress B', 200, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('b1'), o(2), 'Long linen', 300, 'USD', 'each', 'retail_item', now(), '{"product_type":"Dress"}', 'public', '["https://x.test/b.jpg"]'),
  (p('old'), o(2), 'Dress read in July', 90, 'EUR', 'each', 'retail_item', now() - interval '9 days', '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('earring'), o(2), 'Pearl earring', 50, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('ring'), o(2), 'Gold ring', 80, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('dish'), o(2), 'Dress salad', 20, 'EUR', 'each', 'dish', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('hidden'), o(2), 'Dress for members', 20, 'EUR', 'each', 'retail_item', now(), '{}', 'member', '{"images":["https://x.test/a.jpg"]}'),
  (p('bare'), o(2), 'Dress without a photograph', 20, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{}'),
  (p('route'), o(2), 'Dress protection', 1, 'EUR', 'each', 'retail_item', now(), '{"product_type":"Insurance"}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('boat'), o(3), 'Sunset boat', 900, 'EUR', 'day', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}'),
  (p('v2'), o(1), 'Replaced hat', 60, 'EUR', 'each', 'retail_item', now(), '{}', 'public', '{"images":["https://x.test/a.jpg"]}');
INSERT INTO public.concierge_products (id, org_id, name, price, is_superseded, superseded_by) VALUES (p('v1'), o(1), 'Replaced hat', 40, true, p('v2'));
INSERT INTO public.concierge_products (id, org_id, name, price, status) VALUES (p('gone'), o(1), 'Gone hat', 40, 'retired');

SET ROLE anon;
SELECT ok('words find every shop, one from each first, the undated price last',
  (SELECT array_agg(id ORDER BY n) FROM (SELECT id, row_number() OVER () n FROM concierge_pieces(p_words => 'dress')) x) = ARRAY[p('a1'), p('b1'), p('a2'), p('old')]);
SELECT ok('the count is of all found, not of the page', (SELECT found FROM concierge_pieces(p_words => 'dress', p_limit => 1)) = 4);
SELECT ok('every word is needed, in any order, name or type', (SELECT count(*) FROM concierge_pieces(p_words => 'dress linen')) = 3);
SELECT ok('a word begins a word', (SELECT array_agg(id) FROM concierge_pieces(p_words => 'ring')) = ARRAY[p('ring')]);
SELECT ok('marks are words, not a pattern', NOT EXISTS (SELECT FROM concierge_pieces(p_words => 'dr.ss')) AND NOT EXISTS (SELECT FROM concierge_pieces(p_words => '(((')));
SELECT ok('two letters ask nothing', NOT EXISTS (SELECT FROM concierge_pieces(p_words => 'dr')) AND NOT EXISTS (SELECT FROM concierge_pieces()));
SELECT ok('an old price is not given', (SELECT price IS NULL AND name IS NOT NULL FROM concierge_pieces(ARRAY[p('old')])));
SELECT ok('a replaced piece answers with its new row', (SELECT asked = p('v1') AND id = p('v2') AND price = 60 FROM concierge_pieces(ARRAY[p('v1')])));
SELECT ok('a piece off the shelf gives no row', NOT EXISTS (SELECT FROM concierge_pieces(ARRAY[p('gone'), p('hidden'), p('never')])));
SELECT ok('a rate says what it is for', (SELECT price = 900 AND per = 'day' FROM concierge_pieces(ARRAY[p('boat')])));
SELECT ok('both shapes of photograph are read', (SELECT count(image) FROM concierge_pieces(ARRAY[p('a1'), p('b1')])) = 2);
RESET ROLE;

INSERT INTO public.concierge_inquiries (subject_kind, subject, context) VALUES
  ('collection', '2 pieces', jsonb_build_object('pieces', jsonb_build_array(jsonb_build_object('id', p('a1'), 'name', 'Linen dress A', 'price', '100', 'currency', 'EUR'),
    jsonb_build_object('issue', 'n11', 'page', '18', 'name', 'Watch'))::text)),
  ('collection', 'damaged', '{"pieces":"[{"}'), ('collection', 'not a list', '{"pieces":"{}"}'), ('collection', 'none', '{}'),
  ('product', 'another kind', '{"pieces":"[{}]"}');
SELECT ok('a request opens as its pieces', (SELECT count(*) = 2 AND count(product_id) = 1 AND sum(price_shown) = 100 FROM v_concierge_request_piece));
SELECT ok('guests can''t read it', NOT has_table_privilege('anon', 'v_concierge_request_piece', 'SELECT') AND NOT has_table_privilege('authenticated', 'v_concierge_request_piece', 'SELECT'));
