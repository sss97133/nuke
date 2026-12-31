-- Disposable PG17 only. Synthetic rows. One pedal tractor and one real tractor of the same make, model and year:
-- the three public readers return the real one and leave the marked one out; settings and grants stay; the migration runs twice; the undo restores the old answers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
END $$;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, "trim" text, vin text,
  primary_image_url text, city text, state text, sale_date date, color_family text, mileage integer, bat_watchers integer,
  sale_price integer, sold_price integer, canonical_sold_price numeric, canonical_outcome text, canonical_platform text,
  listing_kind text, is_public boolean DEFAULT true, deleted_at timestamptz);
CREATE TABLE public.organizations(id uuid PRIMARY KEY, name text, business_name text, logo_url text, is_public boolean);
CREATE TABLE public.organization_vehicles(vehicle_id uuid REFERENCES public.vehicles(id), organization_id uuid REFERENCES public.organizations(id), relationship_type text, sale_price numeric, hidden_from_public boolean);
CREATE TABLE public.mv_vehicle_name_dictionary(make_l text, model_l text, name_l text);

INSERT INTO public.vehicles(id, year, make, model, primary_image_url, sale_price, listing_kind) VALUES
  ('00000000-0000-4000-8000-000000000001', 1958, 'John Deere', '620', 'real', 21000, 'vehicle'),
  ('00000000-0000-4000-8000-000000000002', 1958, 'John Deere', '620', 'pedal', 21000, 'non_vehicle_item'),
  ('00000000-0000-4000-8000-000000000003', 1958, 'John Deere', '620', 'unmarked', 9000, NULL);
INSERT INTO public.vehicles(year, make, model, sale_price, listing_kind, is_public, deleted_at)
SELECT 1950 + g % 5, (ARRAY['John Deere','john deere','Farmall'])[1 + g % 3], (ARRAY['620','A'])[1 + g % 2], 400 + (g % 40) * 700,
       CASE WHEN g % 7 = 0 THEN 'non_vehicle_item' WHEN g % 5 = 0 THEN NULL ELSE 'vehicle' END, g % 11 <> 0,
       CASE WHEN g % 13 = 0 THEN now() END FROM generate_series(1, 2000) g;
INSERT INTO public.organizations VALUES ('00000000-0000-4000-8000-0000000000aa', 'Synthetic House', NULL, NULL, true);
INSERT INTO public.organization_vehicles SELECT id, '00000000-0000-4000-8000-0000000000aa', 'auction_platform', NULL, NULL
  FROM public.vehicles WHERE primary_image_url IS NOT NULL;
INSERT INTO public.mv_vehicle_name_dictionary VALUES ('john deere', '620', 'john deere 620');

-- the three bodies live on 2026-12-31
CREATE OR REPLACE FUNCTION public.vehicles_by_filters(p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 60)
 RETURNS TABLE(id uuid, year integer, make text, model text, "trim" text, primary_image_url text, city text, state text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY EXECUTE $query$
    WITH v AS (
      SELECT id, trim AS trm, make, model, year, city, state, sale_date, color_family, mileage,
             bat_watchers AS watchers,
             COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) AS price,
             primary_image_url AS img,
             CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END AS plat_rank
      FROM public.vehicles WHERE is_public AND deleted_at IS NULL AND primary_image_url IS NOT NULL AND primary_image_url <> ''
    )
    SELECT id, year, make, model, trm, img, city, state
    FROM v
    WHERE TRUE
      AND (NOT ($1 ? 'make') OR (make) = $1->>'make')
      AND (NOT ($1 ? 'model') OR (model) = $1->>'model')
      AND (NOT ($1 ? 'year') OR (year::text) = $1->>'year')
      AND (NOT ($1 ? 'metro') OR (city||', '||state) = $1->>'metro')
      AND (NOT ($1 ? 'dow') OR (to_char(sale_date,'Dy')) = $1->>'dow')
      AND (NOT ($1 ? 'color') OR (color_family) = $1->>'color')
      AND (NOT ($1 ? 'price') OR (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) = $1->>'price')
      AND (NOT ($1 ? 'mileage') OR (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) = $1->>'mileage')
      AND (NOT ($1 ? 'popularity') OR (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) = $1->>'popularity')
    ORDER BY plat_rank, (price IS NULL), price DESC NULLS LAST
    LIMIT $2
  $query$ USING p_filters, p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_limit integer DEFAULT 20)
 RETURNS TABLE(organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY EXECUTE $q$
    SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, ov.relationship_type,
           count(DISTINCT v.id),
           count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
           percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
             FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0)::numeric
    FROM public.vehicles v
    JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND ov.hidden_from_public IS NOT TRUE
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
    WHERE v.deleted_at IS NULL AND v.is_public IS NOT FALSE
      AND lower(v.make) = lower($1)
      AND (lower(v.model) = lower($2) OR lower(v.model) LIKE lower($2) || ' %')
      AND ($3::int IS NULL OR v.year = $3)
      AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
    GROUP BY 1, 2, 3, 4
    ORDER BY 5 DESC
    LIMIT greatest(1, least($4, 50))
  $q$ USING p_make, p_model, p_year, p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.search_vehicles_fuzzy(p_query text, p_limit integer DEFAULT 10)
 RETURNS TABLE(vehicle_id uuid, year smallint, make text, model text, vin text, primary_image_url text, sale_price bigint, relevance real, match_source text, snippet text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_q text := lower(trim(p_query));
BEGIN
  IF trim(p_query) = '' THEN RETURN; END IF;

  -- Every public vehicle of one make and model scores the same, so rank the distinct names, keep the best p_limit,
  -- then read their current public vehicles through idx_vehicles_lower_make_model. The old body ranked every vehicle.
  RETURN QUERY
  WITH names AS (
    SELECT d.make_l, d.model_l, similarity(d.name_l, v_q) AS sim
    FROM public.mv_vehicle_name_dictionary d
    WHERE similarity(d.name_l, v_q) > 0.25
    ORDER BY sim DESC
    LIMIT p_limit
  )
  SELECT h.id, h.year::smallint, h.make, h.model, h.vin, h.primary_image_url, h.sale_price::bigint,
         (h.sim * 0.8)::real, 'fuzzy'::text, ''::text
  FROM (
    SELECT x.id, x.year, x.make, x.model, x.vin, x.primary_image_url, x.sale_price, n.sim
    FROM names n
    CROSS JOIN LATERAL (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.primary_image_url, v.sale_price
      FROM public.vehicles v
      WHERE lower(v.make) = n.make_l AND lower(v.model) = n.model_l AND v.is_public = true AND v.deleted_at IS NULL
      LIMIT p_limit
    ) x
    WHERE n.model_l <> ''
    UNION ALL
    SELECT x.id, x.year, x.make, x.model, x.vin, x.primary_image_url, x.sale_price, n.sim
    FROM names n
    CROSS JOIN LATERAL (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.primary_image_url, v.sale_price
      FROM public.vehicles v
      WHERE lower(v.make) = n.make_l AND (lower(v.model) IS NULL OR lower(v.model) = '') AND v.is_public = true AND v.deleted_at IS NULL
      LIMIT p_limit
    ) x
    WHERE n.model_l = ''
  ) h
  ORDER BY h.sim DESC
  LIMIT p_limit;
END;
$function$;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['vehicles_by_filters(jsonb,integer)','cohort_sellers(text,text,integer,integer)','search_vehicles_fuzzy(text,integer)'] LOOP
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.'||f||' TO anon, authenticated';
  END LOOP; END $$;


CREATE FUNCTION public.t_answers(OUT grid text, OUT fuzzy text, OUT sellers bigint) LANGUAGE sql AS $$
  SELECT (SELECT string_agg(primary_image_url, ',' ORDER BY primary_image_url) FROM public.vehicles_by_filters('{"make":"John Deere","model":"620","year":"1958"}')),
         (SELECT string_agg(primary_image_url, ',' ORDER BY primary_image_url) FROM public.search_vehicles_fuzzy('john deere 620', 5000)),
         (SELECT sum(vehicles) FROM public.cohort_sellers('John Deere', '620', 1958)) $$;
CREATE TABLE public.t_was AS SELECT * FROM public.t_answers();
CREATE TABLE public.t_props AS SELECT oid, proacl, prosecdef, provolatile, proconfig, pg_get_function_result(oid) res, pg_get_function_arguments(oid) args
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('vehicles_by_filters','cohort_sellers','search_vehicles_fuzzy');
SELECT public.t_assert(grid = 'pedal,real,unmarked' AND fuzzy = 'pedal,real,unmarked' AND sellers = 3, 'before: the pedal tractor is in the grid, the fuzzy search and the sellers') FROM public.t_was;

\ir ../migrations/20261231005844_public_readers_only_vehicles.sql
\ir ../migrations/20261231005844_public_readers_only_vehicles.sql

SELECT public.t_assert(grid = 'real,unmarked', 'grid: the real tractor stays, the pedal tractor is out: ' || grid) FROM public.t_answers();
SELECT public.t_assert(fuzzy = 'real,unmarked', 'fuzzy search: the same') FROM public.t_answers();
SELECT public.t_assert(sellers = 2, 'sellers count the two that are vehicles') FROM public.t_answers();
SELECT public.t_assert(count(*) = 3 AND bool_and((p.proacl, p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    IS NOT DISTINCT FROM (t.proacl, t.prosecdef, t.provolatile, t.proconfig, t.res, t.args)), 'signatures, grants and settings unchanged')
  FROM public.t_props t JOIN pg_proc p USING (oid);
GRANT EXECUTE ON FUNCTION public.t_assert(boolean, text) TO anon;
SET ROLE anon;
SELECT public.t_assert((SELECT count(*) > 0 FROM public.vehicles_by_filters('{"make":"John Deere"}')), 'a signed-out caller can read it');
RESET ROLE;

\ir ../rollbacks/20261231005844_public_readers_only_vehicles_down.sql
SELECT public.t_assert((a.grid, a.fuzzy, a.sellers) = (w.grid, w.fuzzy, w.sellers), 'the undo restores the old answers') FROM public.t_answers() a, public.t_was w;
