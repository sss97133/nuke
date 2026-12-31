-- Disposable PG17 only. Synthetic rows. The seller list gives the old body's answer for every make, model and year tried,
-- reads the cars from the public cohort index without the table, keeps settings and grants, and the undo restores the old body.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
END $$;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, sale_price integer,
  listing_kind text, is_public boolean DEFAULT true, deleted_at timestamptz, pad text DEFAULT repeat('x', 300));
CREATE TABLE public.organizations(id uuid PRIMARY KEY, name text, business_name text, logo_url text, is_public boolean);
CREATE TABLE public.organization_vehicles(vehicle_id uuid REFERENCES public.vehicles(id), organization_id uuid REFERENCES public.organizations(id),
  relationship_type text, sale_price numeric, hidden_from_public boolean);
INSERT INTO public.vehicles(year, make, model, sale_price, listing_kind, is_public, deleted_at)
SELECT 1960 + g % 15, (ARRAY['Chevrolet','chevrolet','Porsche'])[1 + g % 3],
       CASE WHEN g % 40 = 0 THEN (ARRAY['Corvette','corvette Z06','Corvette Stingray 427','Corvettes','911','911 S','911_S','9111','Bel Air'])[1 + (g / 40) % 9] ELSE 'Model ' || g % 4900 END,
       (g % 90) * 1000, CASE WHEN g % 480 = 0 THEN 'non_vehicle_item' END, g % 440 <> 0, CASE WHEN g % 520 = 0 THEN now() END FROM generate_series(1, 40000) g;
INSERT INTO public.organizations SELECT ('00000000-0000-4000-8000-00000000000' || g)::uuid, 'House ' || g, NULL, NULL, g <> 5 FROM generate_series(1, 6) g;
INSERT INTO public.organization_vehicles SELECT id, ('00000000-0000-4000-8000-00000000000' || 1 + (sale_price / 1000 + year) % 6)::uuid,
  (ARRAY['consigner','sold_by','auction_platform','employee'])[1 + year % 4], CASE WHEN year % 3 = 0 THEN 5000 END, year % 7 = 0 FROM public.vehicles;
CREATE INDEX idx_vehicles_public_cohort_probe ON public.vehicles (lower(make), year) INCLUDE (id, make, model, listing_kind) WHERE is_public AND deleted_at IS NULL;
CREATE INDEX idx_vehicles_lower_make_year ON public.vehicles (lower(make), year);
CREATE INDEX idx_org_vehicles_vehicle ON public.organization_vehicles (vehicle_id);
VACUUM ANALYZE;

-- the body 20261231005844 leaves live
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
    WHERE v.deleted_at IS NULL AND v.is_public IS NOT FALSE AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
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
GRANT EXECUTE ON FUNCTION public.cohort_sellers(text, text, integer, integer) TO anon;
CREATE FUNCTION public.t_all() RETURNS TABLE(q text, a jsonb) LANGUAGE sql AS $$
  SELECT jsonb_build_array(mk, md, y)::text, (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.organization_id, s.relationship_type) FROM public.cohort_sellers(mk, md, y, 50) s)
  FROM unnest(ARRAY['Chevrolet','PORSCHE','None',NULL]) mk, unnest(ARRAY['Corvette','corvette z06','911','911 S','Bel Air','Bel','None',NULL]) md, unnest(ARRAY[NULL,1965,1967,1900]::int[]) y $$;
CREATE TABLE public.t_was AS SELECT * FROM public.t_all();
CREATE TABLE public.t_props AS SELECT oid, proacl, prosecdef, provolatile, proconfig, pg_get_function_result(oid) res, pg_get_function_arguments(oid) args
  FROM pg_proc WHERE oid = 'public.cohort_sellers(text,text,integer,integer)'::regprocedure;
SELECT public.t_assert(count(a) >= 12, 'before: many of the questions have an answer') FROM public.t_was;

\ir ../migrations/20261231005848_cohort_sellers_public_index.sql
\ir ../migrations/20261231005848_cohort_sellers_public_index.sql
SELECT public.t_assert(count(*) FILTER (WHERE n.a IS DISTINCT FROM w.a) = 0 AND count(*) = 128, 'same answers as before for every question')
  FROM public.t_all() n FULL JOIN public.t_was w USING (q);
DO $$
DECLARE r record; plan text := '';
BEGIN
  -- the query inside the live function, not a copy of it
  FOR r IN EXECUTE 'EXPLAIN ' || (SELECT split_part(prosrc, '$q$', 2) FROM pg_proc WHERE oid = 'public.cohort_sellers(text,text,integer,integer)'::regprocedure)
    USING 'Chevrolet', 'Corvette', 1965, 20 LOOP plan := plan || r."QUERY PLAN" || E'\n'; END LOOP;
  PERFORM public.t_assert(plan LIKE '%Index Only Scan using idx_vehicles_public_cohort_probe%' AND plan NOT LIKE '%Seq Scan on vehicles%', 'the cars come from the index alone: ' || plan);
END $$;
SELECT public.t_assert((p.proacl, p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    IS NOT DISTINCT FROM (t.proacl, t.prosecdef, t.provolatile, t.proconfig, t.res, t.args), 'signature, grants and settings unchanged')
  FROM public.t_props t JOIN pg_proc p USING (oid);
INSERT INTO public.vehicles(id, year, make, model, sale_price, is_public) VALUES ('00000000-0000-4000-8000-0000000000f1', 1970, 'Chevrolet', 'Vega', 3000, true),
  ('00000000-0000-4000-8000-0000000000f2', 1970, 'Chevrolet', 'Vega GT', 9000, true), ('00000000-0000-4000-8000-0000000000f3', 1970, 'Chevrolet', 'Vega', 5000, NULL);
INSERT INTO public.organization_vehicles VALUES ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-000000000001', 'sold_by', NULL, NULL),
  ('00000000-0000-4000-8000-0000000000f2', '00000000-0000-4000-8000-000000000001', 'sold_by', 7000, NULL), ('00000000-0000-4000-8000-0000000000f3', '00000000-0000-4000-8000-000000000001', 'sold_by', NULL, NULL);
SELECT public.t_assert((SELECT array_agg((vehicles, sold, median_price)::text) FROM public.cohort_sellers('Chevrolet', 'Vega', 1970)) = ARRAY['(2,2,5000)'],
  'the seller row''s price first, else the car''s; a car with no public flag is not counted');
DELETE FROM public.organization_vehicles WHERE vehicle_id::text LIKE '00000000-0000-4000-8000-0000000000f_'; DELETE FROM public.vehicles WHERE id::text LIKE '00000000-0000-4000-8000-0000000000f_';

-- the slow-call line runs, with and without a year (the limit is lowered in a transaction that is thrown away)
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.cohort_sellers(text,text,integer,integer)'::regprocedure), '''5 seconds''', '''-1 seconds'''); END $$;
SELECT public.t_assert(count(*) FILTER (WHERE n.a IS DISTINCT FROM w.a) = 0 AND count(*) = 128, 'a slow call still gives the same answers')
  FROM public.t_all() n FULL JOIN public.t_was w USING (q);
ROLLBACK;
\ir ../rollbacks/20261231005848_cohort_sellers_public_index_down.sql
SELECT public.t_assert(count(*) FILTER (WHERE n.a IS DISTINCT FROM w.a) = 0, 'the undo restores the old body') FROM public.t_all() n FULL JOIN public.t_was w USING (q);
