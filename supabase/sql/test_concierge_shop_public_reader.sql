-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_concierge_shop_public_reader.sql
-- Proves 20261225081200_concierge_shop_public_reader.sql: a visitor with no key gets a shop's public shelf, its types and
-- the shop list; a price, range, old price or stock flag shows only when the item was read in the last 7 days; items that
-- are not public, retired or superseded never show; only the shelf's own fields leave, provenance is cut to the item's page; the table stays closed.
-- Starts from the live functions, table shape, grants and row security as read on 2026-12-24.
-- Then 20261225104100_concierge_shop_one_piece.sql: one piece by its id is the same row the shelf gives; a piece of another
-- shop, or one that is partner-only, retired or superseded, gives nothing; names match from their start in any case, with
-- no wildcards; calls without the new arguments answer as before; one signature is left; a body changed since is refused.
-- An item's category is its product type, else its menu section: counted, filtered and returned the same way; empty text is none.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.concierge_products') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TABLE public.organizations (
  id uuid PRIMARY KEY, business_name text NOT NULL, city text, logo_url text, is_public boolean DEFAULT false);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL,
  description text, price numeric, currency text NOT NULL DEFAULT 'EUR', observed_at timestamptz NOT NULL,
  provenance jsonb NOT NULL DEFAULT '{}', media jsonb NOT NULL DEFAULT '[]', structured_data jsonb NOT NULL DEFAULT '{}',
  access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live', is_superseded boolean NOT NULL DEFAULT false);
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
CREATE POLICY orgs_public ON public.organizations FOR SELECT TO anon, authenticated USING (is_public);
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.organizations TO anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.concierge_products TO anon, authenticated, service_role;
CREATE FUNCTION public.mag_canon_brand_base(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(raw)) $$;

CREATE OR REPLACE FUNCTION public.mag_shop_directory()
 RETURNS TABLE(org_id uuid, business_name text, city text, logo_url text, live_products bigint)
 LANGUAGE sql
 STABLE
AS $function$
  select p.org_id, o.business_name, o.city, o.logo_url, count(*) as live_products
  from public.concierge_products p
  join public.organizations o on o.id = p.org_id
  where p.status = 'live' and coalesce(p.is_superseded, false) = false
  group by p.org_id, o.business_name, o.city, o.logo_url
  order by count(*) desc, o.business_name asc;
$function$;
CREATE OR REPLACE FUNCTION public.mag_shop_products(p_org uuid, p_type text DEFAULT NULL::text, p_brand text DEFAULT NULL::text, p_with_media boolean DEFAULT false, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price'::text)
 RETURNS json
 LANGUAGE sql
 STABLE
AS $function$
  with scope as (
    select cp.id, cp.name, cp.description, cp.price, cp.currency,
           cp.media, cp.structured_data, cp.provenance,
           (cp.media is not null and cp.media <> '{}'::jsonb and cp.media <> '[]'::jsonb) as has_media
    from concierge_products cp
    where cp.org_id = p_org
      and cp.status = 'live'
      and coalesce(cp.is_superseded, false) = false
      and (p_type is null or cp.structured_data->>'product_type' = p_type)
      and (p_brand is null
           or mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
  ),
  filtered as (
    select * from scope where (not p_with_media or has_media)
  )
  select json_build_object(
    'count_all', (select count(*) from scope),
    'count_photographed', (select count(*) from scope where has_media),
    'total', (select count(*) from filtered),
    'products', coalesce((
      select json_agg(json_build_object(
        'id', id, 'name', name, 'description', description,
        'price', price, 'currency', currency,
        'media', media, 'structured_data', structured_data, 'provenance', provenance
      ))
      from (
        select * from filtered
        order by
          case when p_order = 'name' then name end asc,
          case when p_order <> 'name' then price end asc nulls last,
          name asc
        limit p_limit offset p_offset
      ) t
    ), '[]'::json)
  );
$function$;
CREATE OR REPLACE FUNCTION public.mag_shop_types(p_org uuid)
 RETURNS TABLE(type text, n bigint)
 LANGUAGE sql
 STABLE
AS $function$
  select structured_data->>'product_type' as type, count(*) n
  from concierge_products
  where org_id = p_org and status = 'live' and not is_superseded
    and structured_data->>'product_type' is not null
  group by 1 order by 2 desc;
$function$;
GRANT EXECUTE ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text),
  public.mag_shop_types(uuid), public.mag_shop_directory() TO anon, authenticated, service_role;

CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
GRANT EXECUTE ON FUNCTION public.t_assert(boolean, text) TO anon, authenticated;

-- One shop that is not marked public, with six live items, and one shop whose only item is for partners.
INSERT INTO public.organizations VALUES
  ('b0000000-0000-0000-0000-000000000001', 'Boutique One', 'Gustavia', NULL, false),
  ('b0000000-0000-0000-0000-000000000002', 'Boutique Two', 'Gustavia', NULL, true);
INSERT INTO public.concierge_products (org_id, name, price, currency, observed_at, provenance, media, structured_data, access_tier, status, is_superseded)
SELECT 'b0000000-0000-0000-0000-000000000001', v.name, 100, 'USD', now() - v.age,
       '{"url": "https://shop.example/p", "connection": "internal-id"}', v.media::jsonb,
       '{"product_type": "Dress", "brand": "House", "price_min": 90, "price_max": 110, "compare_at_price": 200, "available": true, "availability": "in_stock",
         "colors": ["red"], "variant_count": 2, "variants": [{"name": "S", "price": 95}], "price_note": "was 300 in July", "market_variable": true}',
       v.tier, v.status, v.old
  FROM (VALUES
    ('A fresh', interval '1 hour', '[{"src": "a.jpg"}]', 'public', 'live', false),
    ('B almost seven days', interval '6 days 23 hours', '[{"src": "b.jpg"}]', 'public', 'live', false),
    ('C past seven days', interval '7 days 1 hour', '[{"src": "c.jpg"}]', 'public', 'live', false),
    ('D no picture', interval '80 days', '[]', 'public', 'live', false),
    ('E partner only', interval '1 hour', '[{"src": "e.jpg"}]', 'partner', 'live', false),
    ('F retired', interval '1 hour', '[{"src": "f.jpg"}]', 'public', 'retired', false),
    ('G superseded', interval '1 hour', '[{"src": "g.jpg"}]', 'public', 'live', true)) v(name, age, media, tier, status, old);
INSERT INTO public.concierge_products (org_id, name, price, observed_at, access_tier)
VALUES ('b0000000-0000-0000-0000-000000000002', 'H partner only', 5, now(), 'partner');

-- Before: a visitor gets an empty shelf, and the server's key gets every price whatever its age.
SET ROLE anon;
SELECT public.t_assert((public.mag_shop_products('b0000000-0000-0000-0000-000000000001')->>'total')::int = 0,
  'before: a visitor sees an empty shelf');
SET ROLE service_role;
SELECT public.t_assert((SELECT count(*) FROM json_array_elements(public.mag_shop_products('b0000000-0000-0000-0000-000000000001')->'products') p
   WHERE p->>'price' = '100') = 5, 'before: an 80-day-old price is returned, and so is a partner-only item');
RESET ROLE;

\ir ../migrations/20261225081200_concierge_shop_public_reader.sql
\ir ../migrations/20261225081200_concierge_shop_public_reader.sql
RESET lock_timeout; RESET statement_timeout;

SET ROLE anon;
CREATE TEMP TABLE shelf AS
SELECT p->>'name' AS name, p->>'price' AS price, p->'structured_data' AS sd, p->'provenance' AS prov, p->>'observed_at' AS seen, p->>'currency' AS currency
  FROM json_array_elements(public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_order => 'name')->'products') p;
SELECT public.t_assert((SELECT string_agg(left(name, 1), '' ORDER BY name) FROM shelf) = 'ABCD',
  'a visitor sees the live, current, public items and no others');
SELECT public.t_assert((SELECT string_agg(left(name, 1), '' ORDER BY name) FROM shelf WHERE price = '100') = 'AB',
  'a price shows up to seven days and not after');
SELECT public.t_assert((SELECT bool_and(sd::jsonb ?& ARRAY['price_min', 'price_max', 'compare_at_price', 'available', 'availability'])
  FROM shelf WHERE left(name, 1) IN ('A', 'B')), 'range, old price and stock stay beside a current price');
SELECT public.t_assert((SELECT bool_and(NOT sd::jsonb ?| ARRAY['price_min', 'price_max', 'compare_at_price', 'available', 'availability']
   AND sd::jsonb ? 'product_type' AND price IS NULL AND seen IS NOT NULL) FROM shelf WHERE left(name, 1) IN ('C', 'D')),
  'an old item keeps its type and its date and loses every figure');
SELECT public.t_assert((SELECT string_agg(DISTINCT left(name, 1) || ' ' || (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(sd::jsonb) k), ' | ')
  = 'A availability,available,brand,colors,compare_at_price,price_max,price_min,product_type,variant_count | C brand,colors,product_type,variant_count'
  FROM shelf WHERE left(name, 1) IN ('A', 'C')), 'only the shelf''s own fields leave: no price notes, no priced variants, no working notes');
SELECT public.t_assert((SELECT bool_and(prov::jsonb = '{"url": "https://shop.example/p"}') FROM shelf),
  'provenance is cut to the item''s own page');
SELECT public.t_assert((SELECT r->>'boutique' = 'Boutique One' AND r->>'count_all' = '4' AND r->>'count_photographed' = '3' AND r->>'total' = '3'
  FROM (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_with_media => true) AS r) s),
  'the shop''s name and counts come with the shelf, though the shop is not marked public');
SELECT public.t_assert((SELECT r->>'boutique' IS NULL AND r->>'total' = '0'
  FROM (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000002') AS r) s), 'a shop with nothing public is not named');
SELECT public.t_assert(json_array_length(public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_limit => 2, p_offset => 3)->'products') = 1
  AND json_array_length(public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_limit => -5)->'products') = 0, 'pages hold');
SELECT public.t_assert((SELECT array_agg((t.type, t.n)::text) = ARRAY['(Dress,4)'] FROM public.mag_shop_types('b0000000-0000-0000-0000-000000000001') t),
  'types count the same shelf');
SELECT public.t_assert((SELECT array_agg((d.business_name, d.live_products)::text) = ARRAY['("Boutique One",4)'] FROM public.mag_shop_directory() d),
  'the shop list holds only shops with a public shelf');
SELECT public.t_assert((SELECT count(*) FROM public.concierge_products) = 0, 'the table itself still returns nothing to a visitor');
RESET ROLE;

-- One piece, and names that start with a text. The third shop's items are public and live, so asking the first shop for
-- one of them can only fail on the shop.
INSERT INTO public.organizations VALUES ('b0000000-0000-0000-0000-000000000003', 'Boutique Three', 'Gustavia', NULL, false);
INSERT INTO public.concierge_products (org_id, name, price, observed_at, media, structured_data)
SELECT 'b0000000-0000-0000-0000-000000000003', v.name, 50, now(), '[{"src": "x.jpg"}]', '{"product_type": "Hat"}'
  FROM (SELECT unnest(ARRAY['Linen Hat', 'LINEN HAT', 'linen hat - blue', 'Fine linen hat', '100% Linen', '1000 Linen', 'a_b cap', 'axb cap'])
        UNION ALL SELECT 'Button ' || n FROM generate_series(1, 205) n) v(name);
-- A restaurant. Its dishes have a section and no product type; one good has both, two have an empty or null type.
INSERT INTO public.organizations VALUES ('b0000000-0000-0000-0000-000000000004', 'Restaurant Four', 'Gustavia', NULL, false);
INSERT INTO public.concierge_products (org_id, name, price, observed_at, structured_data, access_tier)
SELECT 'b0000000-0000-0000-0000-000000000004', v.name, 30, now(), v.facts::jsonb, v.tier
  FROM (VALUES
    ('Mahi', '{"section": "Poissons | Fish"}', 'public'),
    ('Tuna', '{"section": "Poissons | Fish", "note": "for the kitchen"}', 'public'),
    ('Rose', '{"section": "Wine"}', 'public'),
    ('Glass', '{"section": "Wine", "product_type": ""}', 'public'),
    ('Carafe', '{"section": "Wine", "product_type": null}', 'public'),
    ('Cap', '{"section": "Wine", "product_type": "Hat"}', 'public'),
    ('Bread', '{"section": "", "product_type": ""}', 'public'),
    ('Staff meal', '{"section": "Staff"}', 'partner')) v(name, facts, tier);
CREATE TABLE public.t_ids AS SELECT name, id FROM public.concierge_products;
-- Every way the shelf is called today: the shop alone, some arguments by name, all of them by name, all by position.
CREATE FUNCTION public.t_old_calls() RETURNS text LANGUAGE plpgsql AS $$
DECLARE one CONSTANT uuid := 'b0000000-0000-0000-0000-000000000001';
BEGIN
  RETURN concat_ws(E'\n', public.mag_shop_products(one), public.mag_shop_products(p_org => one, p_limit => 1),
    public.mag_shop_products(p_org => one, p_type => 'Dress', p_brand => 'HOUSE ', p_with_media => true, p_limit => 2, p_offset => 1, p_order => 'name'),
    public.mag_shop_products(one, 'Dress', 'house', true, 2, 1, 'price'), (SELECT string_agg(t::text, ' ') FROM public.mag_shop_types(one) t));
END $$;
CREATE TABLE public.t_before AS SELECT public.t_old_calls() AS said;
GRANT SELECT ON public.t_ids, public.t_before TO anon, authenticated;
SELECT public.t_assert((SELECT array_agg((t.type, t.n)::text) = ARRAY['("",2)', '(Hat,1)'] FROM public.mag_shop_types('b0000000-0000-0000-0000-000000000004') t),
  'before: a menu''s sections are not listed, and an empty type is');

\ir ../migrations/20261225104100_concierge_shop_one_piece.sql
\ir ../migrations/20261225104100_concierge_shop_one_piece.sql
RESET lock_timeout; RESET statement_timeout;

SELECT public.t_assert(to_regprocedure('public.mag_shop_products(uuid, text, text, boolean, integer, integer, text)') IS NULL
  AND (SELECT count(*) FROM pg_proc WHERE proname = 'mag_shop_products') = 1, 'the old signature is gone, so no call is ambiguous');
SELECT public.t_assert((SELECT count(*) FROM pg_proc p, aclexplode(p.proacl) a
   WHERE p.proname = 'mag_shop_products' AND a.privilege_type = 'EXECUTE' AND a.grantee::regrole::text IN ('anon', 'authenticated', 'service_role')) = 3
  AND (SELECT obj_description(oid, 'pg_proc') LIKE 'A shop''s public shelf for any caller.%' FROM pg_proc WHERE proname = 'mag_shop_products'),
  'the grants and the comment are back');
SET ROLE authenticated;
SELECT public.t_assert(public.t_old_calls() = (SELECT said FROM public.t_before), 'a signed-in caller''s old calls answer as before');
SET ROLE anon;
SELECT public.t_assert(public.t_old_calls() = (SELECT said FROM public.t_before), 'a visitor''s old calls answer as before');
SELECT public.t_assert((SELECT count(*) = 4 AND bool_and(one->>'boutique' = 'Boutique One' AND one->>'total' = '1'
   AND json_array_length(one->'products') = 1 AND one->'products'->>0 = item::text AND (item->>'price' IS NULL) = (left(item->>'name', 1) IN ('C', 'D')))
  FROM json_array_elements(public.mag_shop_products('b0000000-0000-0000-0000-000000000001')->'products') item,
       LATERAL (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_id => (item->>'id')::uuid) AS one) o),
  'one piece by its id is the same row the shelf gives, an old price withheld');
SELECT public.t_assert((SELECT count(*) = 5 AND bool_and(one->>'boutique' IS NULL AND one->>'count_all' = '0' AND one->>'total' = '0' AND one->>'products' = '[]')
  FROM public.t_ids i, LATERAL (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_id => i.id) AS one) o
  WHERE i.name IN ('E partner only', 'F retired', 'G superseded', 'H partner only', 'Linen Hat')),
  'a partner-only, retired or superseded piece, or another shop''s, gives nothing and names no shop');
SELECT public.t_assert((SELECT hat->>'boutique' = 'Boutique Three' AND hat->'products'->0->>'name' = 'Linen Hat' AND partner->>'boutique' IS NULL AND partner->>'products' = '[]'
  FROM (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000003', p_id => (SELECT id FROM public.t_ids WHERE name = 'Linen Hat')) AS hat,
               public.mag_shop_products('b0000000-0000-0000-0000-000000000002', p_id => (SELECT id FROM public.t_ids WHERE name = 'H partner only')) AS partner) s),
  'that other piece opens in its own shop, and a partner-only piece does not open even there');
CREATE FUNCTION pg_temp.names(starts text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(p->>'name', ', ' ORDER BY p->>'name' COLLATE "C")
    FROM json_array_elements(public.mag_shop_products('b0000000-0000-0000-0000-000000000003', p_name_starts => starts, p_order => 'name')->'products') p $$;
SELECT public.t_assert(pg_temp.names('linen HAT') = 'LINEN HAT, Linen Hat, linen hat - blue', 'a name matches from its start, in any case');
SELECT public.t_assert(pg_temp.names('100%') = '100% Linen' AND pg_temp.names('A_B') = 'a_b cap' AND pg_temp.names('%hat') IS NULL,
  'percent signs and underscores in a name are only themselves');
SELECT public.t_assert((SELECT c->>'total' = '1' AND c->'products'->0->>'price' IS NULL AND e->>'boutique' IS NULL AND e->>'total' = '0'
  FROM (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_name_starts => 'c past') AS c,
               public.mag_shop_products('b0000000-0000-0000-0000-000000000001', p_name_starts => 'e partner') AS e) s),
  'names found this way keep the shelf''s rule: an old price withheld, a partner-only item unseen');
SELECT public.t_assert((SELECT r->>'total' = '205' AND json_array_length(r->'products') = 200
  FROM (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000003', p_name_starts => 'button', p_limit => 5000) AS r) s), 'a page still stops at 200');
SELECT public.t_assert((SELECT array_agg((t.type, t.n)::text) = ARRAY['(Wine,3)', '("Poissons | Fish",2)', '(Hat,1)']
  FROM public.mag_shop_types('b0000000-0000-0000-0000-000000000004') t),
  'a section is counted as a category; an empty text and a partner-only dish are not');
SELECT public.t_assert((SELECT string_agg(t.type || ': ' || (r->>'count_all') || ' ' ||
     (SELECT string_agg(p->>'name', ', ') FROM json_array_elements(r->'products') p), ' / ' ORDER BY t.n DESC)
   = 'Wine: 3 Carafe, Glass, Rose / Poissons | Fish: 2 Mahi, Tuna / Hat: 1 Cap' AND bool_and(t.n = (r->>'count_all')::int)
  FROM public.mag_shop_types('b0000000-0000-0000-0000-000000000004') t,
       LATERAL (SELECT public.mag_shop_products('b0000000-0000-0000-0000-000000000004', p_type => t.type, p_order => 'name') AS r) s),
  'each category opens exactly the items it counts, and a good with both fields stays under its product type');
SELECT public.t_assert((SELECT jsonb_object_agg(p->>'name', p->'structured_data') FILTER (WHERE p->>'name' IN ('Tuna', 'Cap'))
   = '{"Tuna": {"section": "Poissons | Fish"}, "Cap": {"section": "Wine", "product_type": "Hat"}}' AND count(*) = 7
  FROM json_array_elements(public.mag_shop_products('b0000000-0000-0000-0000-000000000004')->'products') p),
  'a dish carries its section, and nothing else new leaves');
SELECT public.t_assert(public.mag_shop_products('b0000000-0000-0000-0000-000000000004', p_type => '')->>'count_all' = '0'
  AND public.mag_shop_products('b0000000-0000-0000-0000-000000000004', p_type => 'Staff')->>'boutique' IS NULL,
  'an empty text is no category, and a partner-only section opens nothing');
SELECT public.t_assert((SELECT count(*) FROM public.concierge_products) = 0, 'the table itself still returns nothing to a visitor');
RESET ROLE;

-- The guard. A body someone changed since, or the old signature back beside the new one, stops the migration untouched.
SELECT pg_get_functiondef('public.mag_shop_types(uuid)'::regprocedure) AS types_def \gset
CREATE OR REPLACE FUNCTION public.mag_shop_types(p_org uuid) RETURNS TABLE (type text, n bigint) LANGUAGE sql AS $$ SELECT 'changed', 1::bigint $$;
\echo 'Expected next: the guard refuses a changed list of types (its ERROR).'
\set ON_ERROR_STOP off
\ir ../migrations/20261225104100_concierge_shop_one_piece.sql
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT prosrc = ' SELECT ''changed'', 1::bigint ' FROM pg_proc WHERE proname = 'mag_shop_types'), 'a changed list of types is left alone');
:types_def;
CREATE FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text) RETURNS json LANGUAGE sql AS $$ SELECT '{}'::json $$;
\echo 'Expected next: the guard refuses two signatures (its ERROR).'
\set ON_ERROR_STOP off
\ir ../migrations/20261225104100_concierge_shop_one_piece.sql
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT count(*) FROM pg_proc WHERE proname = 'mag_shop_products') = 2, 'two signatures are left for a person to look at');
DROP FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text);
\echo 'Expected next: the guard refuses a changed body (its ERROR).'
\set ON_ERROR_STOP off
\ir ../migrations/20261225104100_concierge_shop_one_piece.sql
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT prosrc = ' SELECT ''{}''::json ' FROM pg_proc WHERE proname = 'mag_shop_products'), 'a changed body is left alone');
SELECT 'concierge shop public reader: ok' AS result;
