-- Contract of 20261231005850_search_year_first, on an empty disposable database: the same cars in the same order as before.
--   psql -v ON_ERROR_STOP=1 -f supabase/sql/test_search_year_first.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year int, make text, model text, vin text, status text, sale_price int, sale_price_usd numeric,
  sale_price_currency text, current_value numeric, asking_price numeric, primary_image_url text, image_count int,
  created_at timestamptz, sale_status text, auction_status text, mileage int, canonical_body_style text, bat_view_count int,
  view_count int, is_public boolean, deleted_at timestamptz, listing_kind text, canonical_vehicle_type text, search_vector tsvector);
CREATE TABLE public.vehicle_identity_candidates (vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, alias_norms text[], confidence numeric, retired_at timestamptz);
CREATE FUNCTION public.vic_norm(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT nullif(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]', '', 'g'), '') $$;
CREATE FUNCTION public.is_auto_vehicle(k text, m text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT k IS DISTINCT FROM 'BOAT' $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(i uuid, p numeric) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT false $$;

-- 6,000 cars: spellings of one make, a model that is part of another, seven years, private, deleted, parts and boats.
INSERT INTO public.vehicles
SELECT md5(n::text)::uuid, 1966 + n % 7, c.make, c.model, CASE WHEN n % 3 = 0 THEN 'V' || n END, 'active', CASE WHEN n % 5 = 0 THEN n END,
       NULL, 'USD', NULL, NULL, CASE WHEN n % 4 > 0 THEN 'i' END, n % 23, now() - n * interval '1 hour',
       CASE WHEN n % 11 = 0 THEN 'available' END, NULL, NULL, NULL, NULL, n % 97, n % 17 > 0,
       CASE WHEN n % 19 = 0 THEN now() END, CASE WHEN n % 29 = 0 THEN 'non_vehicle_item' END, CASE WHEN n % 31 = 0 THEN 'BOAT' END,
       to_tsvector('english', (1966 + n % 7) || ' ' || coalesce(c.make, '') || ' ' || coalesce(c.model, '') || CASE WHEN n % 13 = 0 THEN ' charger wheels' ELSE '' END)
  FROM generate_series(1, 6000) n
  JOIN LATERAL (SELECT * FROM (VALUES (0, 'Chevrolet', 'Camaro'), (1, 'CHEVROLET', 'Camaro Z/28'), (2, 'Chevy', 'Camaro'), (3, 'Chevrolet Truck', 'C10'),
    (4, 'Chevy', 'C10'), (5, 'Dodge', 'Charger'), (6, 'Dodge', 'Charger R/T'), (7, 'Shelby', 'Charger'), (8, 'Alfa Romeo', 'GTV'), (9, 'Ford', NULL),
    (10, NULL, 'Charger'), (11, 'Porsche', '911_100%')) t(k, make, model) WHERE k = n % 12) c ON true;
INSERT INTO public.vehicle_identity_candidates SELECT id, ARRAY[public.vic_norm(model)], 0.9, NULL FROM public.vehicles WHERE model = 'Camaro Z/28';
CREATE MATERIALIZED VIEW public.mv_vehicle_name_dictionary AS
  SELECT lower(make) make_l, lower(coalesce(model, '')) model_l, lower(make || ' ' || coalesce(model, '')) name_l, count(*) vehicles
    FROM public.vehicles WHERE is_public AND make IS NOT NULL GROUP BY 1, 2, 3;
-- cars newer than the name list: a make it knows, a make it does not
INSERT INTO public.vehicles (id, year, make, model, is_public, created_at) VALUES
  (md5('a')::uuid, 1969, 'Chevrolet', 'Camaro', true, now()), (md5('b')::uuid, 1969, 'Zzyzx Motors', 'Roadster', true, now()),
  (md5('c')::uuid, 1969, 'Newmake', 'Charger Special', true, now());

\ir ../rollbacks/20261231005850_search_year_first_down.sql
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.search_vehicles_fts(text,integer,boolean,integer)'::regprocedure), 'public.search_vehicles_fts(', 'public.search_before(');
END $$;
\ir ../migrations/20261231005850_search_year_first.sql
\ir ../migrations/20261231005850_search_year_first.sql

DO $$
DECLARE s text; a jsonb; b jsonb; n int := 0;
BEGIN
  FOREACH s IN ARRAY ARRAY['1969 & chevrolet & camaro', '1969 & chevy & camaro', '1969 & camaro', '1969 & charger', '1969 & dodge & charger', '1969 & chevrolet',
      '1967 & chevrolet & truck & c10', '1970 & chevy', '1969 & alfa & romeo & gtv', '1969 & c', '1968 & porsche & 911_100%', '1969 & zzyzx & motors & roadster',
      '1969 & 911', '1999 & camaro', '69 & camaro', 'camaro & 1969', 'camaro', 'dodge & charger', '1969', '1969 & camaro & wheels', '1969 & special'] LOOP
    SELECT jsonb_agg(to_jsonb(t)) INTO a FROM public.search_before(s, 101) t;
    SELECT jsonb_agg(to_jsonb(t)) INTO b FROM public.search_vehicles_fts(s, 101) t;
    ASSERT a IS NOT DISTINCT FROM b, 'same rows, same order: ' || s;
    n := n + (a IS NOT NULL)::int;
  END LOOP;
  ASSERT n >= 15, 'most searches found cars: ' || n;
  SELECT jsonb_agg(to_jsonb(t)) INTO a FROM public.search_before('1969 & camaro', 20, true, 20) t;
  SELECT jsonb_agg(to_jsonb(t)) INTO b FROM public.search_vehicles_fts('1969 & camaro', 20, true, 20) t;
  ASSERT a = b, 'second page';
  -- the one known difference: a make the name list has not seen yet, searched by model only, until the daily refresh
  ASSERT (SELECT count(*) FROM public.search_before('1969 & charger', 500) t WHERE t.make = 'Newmake') = 1
     AND (SELECT count(*) FROM public.search_vehicles_fts('1969 & charger', 500) t WHERE t.make = 'Newmake') = 0, 'known gap, until the list is refreshed';
  REFRESH MATERIALIZED VIEW public.mv_vehicle_name_dictionary;
  ASSERT (SELECT count(*) FROM public.search_vehicles_fts('1969 & charger', 500) t WHERE t.make = 'Newmake') = 1, 'found after the refresh';
END $$;
