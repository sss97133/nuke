-- Contract for 20270101011500_shop_shelf_newest_first.sql: under p_order 'new' a shelf opens on what the shop published last, the colours
-- of a name stand together, undated pieces follow from the dearest, a menu stays by name, pages join without a gap, and the other orders answer as before.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(what text, truth boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF truth IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; END $$;

CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL);
CREATE TABLE public.concierge_products (id uuid PRIMARY KEY, org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, kind text,
  description text,
  price numeric, currency text DEFAULT 'EUR', price_unit text NOT NULL DEFAULT 'each', superseded_by uuid REFERENCES public.concierge_products,
  observed_at timestamptz NOT NULL DEFAULT now(), provenance jsonb DEFAULT '{}', media jsonb DEFAULT '[{"url":"https://shop.test/a.jpg"}]',
  structured_data jsonb DEFAULT '{}');
CREATE VIEW public.concierge_shelf_piece AS
  SELECT id, org_id, name, kind, description, price, currency, observed_at, provenance, media, structured_data, structured_data ->> 'product_type' AS section
    FROM public.concierge_products WHERE superseded_by IS NULL;
CREATE FUNCTION public.mag_canon_brand_base(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(raw)) $$;
CREATE FUNCTION public.mag_shelf_text(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT raw $$;

INSERT INTO public.organizations VALUES ('00000000-0000-4000-8000-00000000000a', 'A shop'), ('00000000-0000-4000-8000-00000000000b', 'Another');
INSERT INTO public.concierge_products (id, org_id, name, price, observed_at, structured_data)
SELECT ('00000000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid, '00000000-0000-4000-8000-00000000000a', name, price, now() - age, facts::jsonb
  FROM (VALUES (1, 'Alba dress', 100, interval '1 day', '{"published_at":"2025-01-01T10:00:00+01:00","product_type":"Dress"}'),
               (2, 'Zoe gown', 3998, interval '1 day', '{"published_at":"2026-12-29T10:00:00+01:00","product_type":"Dress"}'),
               (3, 'Zoe gown', 3000, interval '1 day', '{"published_at":"2026-01-01T10:00:00+01:00","product_type":"Dress"}'),
               (4, 'Mia top', 90, interval '1 day', '{"published_at":"2026-12-30T10:00:00+01:00","product_type":"Top"}'),
               (5, 'Cane lamp', 5000, interval '1 day', '{}'),
               (6, 'Shell lamp', 9000, interval '30 days', '{"published_at":null}')) v(n, name, price, age, facts);
INSERT INTO public.concierge_products (id, org_id, name, price, structured_data)
VALUES ('00000000-0000-4000-8000-000000000201', '00000000-0000-4000-8000-00000000000b', 'Not theirs', 1, '{"published_at":"2027-01-01"}');

INSERT INTO public.concierge_products (id, org_id, name, kind, price)
VALUES ('00000000-0000-4000-8000-000000000301', '00000000-0000-4000-8000-00000000000a', 'Caviar', 'dish', 300),
       ('00000000-0000-4000-8000-000000000302', '00000000-0000-4000-8000-00000000000a', 'Beignets', 'dish', 20),
       ('00000000-0000-4000-8000-000000000303', '00000000-0000-4000-8000-00000000000a', 'Armagnac', 'drink', 900);

\ir ../migrations/20261231045500_mag_shop_rate_held_back.sql
CREATE FUNCTION pg_temp.names(p_order text, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_type text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(p ->> 'name' || coalesce(' ' || (p ->> 'price'), ''), ', ' ORDER BY n)
    FROM json_array_elements(public.mag_shop_products('00000000-0000-4000-8000-00000000000a', p_type, NULL, true, p_limit, p_offset, p_order) -> 'products')
         WITH ORDINALITY x(p, n) $$;
CREATE TEMP TABLE before AS SELECT o, pg_temp.names(o) AS got FROM unnest(ARRAY['name', 'price', 'anything']) o;
CREATE TEMP TABLE one AS SELECT public.mag_shop_products('00000000-0000-4000-8000-00000000000a', p_id => '00000000-0000-4000-8000-000000000102')::text AS got;

\ir ../migrations/20270101011500_shop_shelf_newest_first.sql
\ir ../migrations/20270101011500_shop_shelf_newest_first.sql

SELECT pg_temp.ok('the newest first, colours together, then undated from the dearest, an old price ranks and stays hidden, the menu by name: ' || pg_temp.names('new'),
  pg_temp.names('new') = 'Mia top 90, Zoe gown 3998, Zoe gown 3000, Alba dress 100, Shell lamp, Cane lamp 5000, Armagnac 900, Beignets 20, Caviar 300');
SELECT pg_temp.ok('pages join', pg_temp.names('new', 2, 0) || ', ' || pg_temp.names('new', 2, 2) || ', ' || pg_temp.names('new', 5, 4) = pg_temp.names('new'));
SELECT pg_temp.ok('one kind of piece', pg_temp.names('new', p_type => 'Dress') = 'Zoe gown 3998, Zoe gown 3000, Alba dress 100');
SELECT pg_temp.ok('the other orders answer as before', bool_and(got = pg_temp.names(o)) AND count(*) = 3) FROM before;
SELECT pg_temp.ok('one piece by its id is the same', (SELECT got FROM one)
  = public.mag_shop_products('00000000-0000-4000-8000-00000000000a', p_id => '00000000-0000-4000-8000-000000000102')::text);

\ir ../rollbacks/20270101011500_shop_shelf_newest_first_down.sql
SELECT pg_temp.ok('the undo gives the old body back', md5(prosrc) = '5d3f38f0cf7cc971b6c215216df19456') FROM pg_proc WHERE proname = 'mag_shop_products';
