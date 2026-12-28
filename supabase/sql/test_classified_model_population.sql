-- Disposable contract with synthetic vehicles behind invoker views.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END
$roles$;

CREATE FUNCTION public.expect(ok boolean, why text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION '%', why; END IF;
END
$$;
CREATE TABLE public.fixture_cars (
  k integer PRIMARY KEY,
  id uuid GENERATED ALWAYS AS (md5(k::text)::uuid) STORED UNIQUE,
  year int DEFAULT 1999, make text DEFAULT 'Example', model text DEFAULT 'Touring',
  is_public boolean DEFAULT true, deleted_at timestamptz, listing_kind text,
  merged_into_vehicle_id uuid REFERENCES public.fixture_cars(id), is_for_sale boolean DEFAULT false,
  platform_source text DEFAULT 'fixture', discovery_source text, mileage int,
  created_at timestamptz DEFAULT '2025-01-01', sale_date date, sale_status text DEFAULT 'sold',
  auction_outcome text, canonical_platform text, listing_url text, discovery_url text,
  notes text, import_metadata jsonb, primary_image_url text, heat_score numeric,
  sale_price numeric, sale_price_usd numeric, sale_price_currency text,
  asking_price numeric, current_value numeric, visible boolean DEFAULT true
);
ALTER TABLE public.fixture_cars ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_cars ON public.fixture_cars FOR SELECT USING (visible);
CREATE VIEW public.vehicles WITH (security_invoker=true) AS SELECT * FROM public.fixture_cars;
CREATE VIEW public.vehicle_events AS SELECT null::uuid vehicle_id, null::text price_verification WHERE false;
CREATE VIEW public.vehicle_feed_estimates AS SELECT md5('1')::uuid vehicle_id, 2000::numeric nuke_estimate;
CREATE VIEW public.popup_make_stats AS
  SELECT 'Example'::text make, 8500 total, 45 for_sale, '2026-12-22 20:17+00'::timestamptz computed_at,
         '[]'::jsonb top_models, '[]'::jsonb sources, '[]'::jsonb price_scatter
  UNION ALL SELECT 'Incomplete',80,NULL,now(),'[]','[]','[]';
GRANT SELECT ON public.fixture_cars, public.vehicles, public.vehicle_events, public.vehicle_feed_estimates,
  public.popup_make_stats TO anon, authenticated;

-- The price helper rejects one item even in the absence of a verification event.
CREATE FUNCTION public.vehicle_sale_price_untrusted(uuid,numeric) RETURNS boolean LANGUAGE sql STABLE
  AS $$ SELECT $1=md5('2000')::uuid $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted_read_batch(uuid[]) RETURNS TABLE(vehicle_id uuid)
  LANGUAGE sql STABLE AS $$ SELECT md5('2000')::uuid WHERE md5('2000')::uuid=ANY($1) $$;
CREATE FUNCTION public.vehicle_sale_basis(text,text,text,text,text,numeric,text,jsonb,timestamptz) RETURNS text
  LANGUAGE sql STABLE AS $$ SELECT CASE WHEN $1='sold' AND $2 IS DISTINCT FROM 'no_sale' THEN 'status' END $$;

-- Snapshot of the two prior SQL bodies. The migration checks each source digest.
CREATE OR REPLACE FUNCTION public.popup_model_intel(p_make text, p_model text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true),
    'for_sale', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
        ORDER BY sale_date DESC NULLS LAST
        LIMIT 6
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model,
               COALESCE(asking_price, current_value) as sale_price,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'price_scatter', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 100
      ) sub
    ), '[]'::jsonb),
    'year_range', (
      SELECT jsonb_build_object(
        'min', min(year),
        'max', max(year)
      )
      FROM vehicles
      WHERE make = p_make AND model = p_model AND is_public = true AND year > 1900
    ),
    'sources', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    )
  );
$function$;
CREATE OR REPLACE FUNCTION public.popup_make_intel(p_make text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', COALESCE((SELECT s.total FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item')),
    'for_sale', COALESCE((SELECT s.for_sale FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND is_for_sale = true)),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url as thumbnail, mileage,
               (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate, heat_score
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
          AND sale_date > now() - interval '90 days'
        ORDER BY sale_date DESC NULLS LAST
        LIMIT 8
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
      FROM (
        SELECT id, year, model,
               COALESCE(asking_price, current_value) as price,
               primary_image_url as thumbnail,
               discovery_source as source
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'top_models', COALESCE((SELECT s.top_models FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT model as label, count(*) as cnt,
               round(avg(coalesce(sale_price_usd, sale_price)) FILTER (WHERE sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))))::int as avg_price,
               count(*) FILTER (WHERE is_for_sale = true) as for_sale
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND model IS NOT NULL
        GROUP BY model
        ORDER BY count(*) DESC
        LIMIT 12
      ) sub
    )),
    'sources', COALESCE((SELECT s.sources FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    )),
    'price_scatter', COALESCE((SELECT s.price_scatter FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 200
      ) sub
    ), '[]'::jsonb))
  );
$function$;
REVOKE EXECUTE ON FUNCTION public.popup_model_intel(text,text),public.popup_make_intel(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.popup_model_intel(text,text),public.popup_make_intel(text) TO anon,authenticated;
CREATE TEMP TABLE saved_readers AS SELECT p.oid AS fn, to_jsonb(p) AS settings
  FROM pg_proc p WHERE oid IN ('public.popup_model_intel(text,text)'::regprocedure,'public.popup_make_intel(text)'::regprocedure);

-- 1,100 sales in 550 distinct year/price pairs, beyond both former UI cutoffs.
INSERT INTO public.fixture_cars(k,year,sale_price,sale_date)
  SELECT j+10,1990+j%10,10000+j%550,'2024-01-01'::date+j%28 FROM generate_series(1,1100) j;
INSERT INTO public.fixture_cars(k,is_for_sale,asking_price,current_value,sale_status)
  SELECT j,true,CASE WHEN j>1 THEN 4500+j END,8000,'available' FROM generate_series(1,5) j;
INSERT INTO public.fixture_cars(k,year,sale_price,sale_date,sale_price_usd,sale_price_currency,auction_outcome) VALUES
  (2000,1998,90001,'2026-01-02',NULL,'USD',NULL),
  (2001,1999,90002,'2026-01-02',NULL,'EUR',NULL),
  (2002,2000,90003,'2026-01-02',NULL,'USD','no_sale'),
  (2003,2001,90004,'2026-01-03',46001.25,'EUR',NULL),
  (2004,2002,90005,'2026-01-02',0,'EUR',NULL),
  (2005,NULL,40000,'2026-01-04',NULL,'USD',NULL),
  (2006,1900,40001,'2026-01-05',NULL,'USD',NULL);
INSERT INTO public.fixture_cars(k,make,model,year,sale_price,is_public,deleted_at,listing_kind,merged_into_vehicle_id,visible,is_for_sale) VALUES
  (3000,'Example','Touring',2080,93000,false,NULL,NULL,NULL,true,true),
  (3001,'Example','Touring',2081,93001,true,now(),NULL,md5('1')::uuid,true,true),
  (3002,'Example','Touring',2082,93002,true,NULL,'non_vehicle_item',NULL,true,true),
  (3003,'Example','Touring',2083,93003,true,NULL,NULL,NULL,false,true),
  (3004,'Example','Touring',2084,93004,true,now(),NULL,NULL,true,true),
  (3005,'example','Touring',2085,93005,true,NULL,NULL,NULL,true,true),
  (3006,'Example','touring',2086,93006,true,NULL,NULL,NULL,true,true),
  (3007,'Other','Touring',2087,93007,true,NULL,NULL,NULL,true,true);

SET ROLE anon;
SELECT public.expect(jsonb_array_length(public.popup_model_intel('Example','Touring')->'price_scatter')=100,
  'prior sample should stop at 100');
RESET ROLE;
\ir ../migrations/20261228150557_classified_model_population.sql
\ir ../migrations/20261228150557_classified_model_population.sql
SELECT public.expect(bool_and(to_jsonb(p)-'prosrc' = s.settings-'prosrc') AND count(*)=2,
  'both functions retain their exact execution settings and grants')
  FROM saved_readers s JOIN pg_proc p ON p.oid=s.fn;
SET ROLE anon;
DO $test$
DECLARE
  a jsonb := public.popup_model_intel('Example','Touring');
  points jsonb := a->'price_scatter';
  sales jsonb := a->'recent_sales';
  offers jsonb := a->'live_now';
  maker jsonb := public.popup_make_intel('Example');
BEGIN
  PERFORM public.expect(a=public.popup_model_intel('Example','Touring'),'stable groups, examples and order');
  PERFORM public.expect(a @> '{"total":1112,"for_sale":5,"year_range":{"min":1990,"max":2002},"sources":[{"label":"fixture","cnt":1112}]}',
    'one public live population, respecting case, row policy and exclusions');
  PERFORM public.expect(jsonb_array_length(points)=551 AND
    (SELECT sum((pt->>'n')::int)=1101 FROM jsonb_array_elements(points) pt),
    'complete count including repeated prices');
  PERFORM public.expect(points=(SELECT jsonb_agg(jsonb_build_object('y',y,'p',price,'n',n) ORDER BY y,price)
    FROM (SELECT 1990+j%10 AS y,10000+j AS price,2 AS n FROM generate_series(0,549) j UNION ALL
          SELECT 2001,46001.25,1) expected),
    'all and only supported year/price pairs, including decimal USD');
  PERFORM public.expect(jsonb_array_length(sales)=6 AND sales#>>'{2,sale_price}'='46001.25' AND
    NOT EXISTS (SELECT FROM jsonb_array_elements(sales) r WHERE (r->>'sale_price')::numeric>50000),
    'only eligible recent sales, including sales with unknown model year');
  PERFORM public.expect(jsonb_array_length(offers)=4 AND
    NOT EXISTS (SELECT FROM jsonb_array_elements(offers) r WHERE r ? 'created_at' OR r->>'sale_price'='8000') AND
    EXISTS (SELECT FROM jsonb_array_elements(offers) r WHERE r->>'id'=md5('1')::uuid::text
      AND r->'sale_price'='null'::jsonb AND r->>'nuke_estimate'='2000'),
    'the estimate remains separate from the ask and private sort fields');
  PERFORM public.expect(maker @> '{"total":8500,"for_sale":45}' AND
    (maker->>'counted_at')::timestamptz='2026-12-22 20:17+00'::timestamptz,
    'identify dated counts on makes');
  PERFORM public.expect(public.popup_make_intel('Other')->'counted_at'='null'::jsonb AND
    public.popup_make_intel('Incomplete')->'counted_at'='null'::jsonb,'no invented snapshot time');
  PERFORM public.expect(public.popup_model_intel('Other','Touring')->>'total'='1' AND
    public.popup_model_intel('Other','Missing') @> '{"total":0,"for_sale":0,"price_scatter":[],"year_range":{"min":null,"max":null}}',
    'make boundary and empty group');
END
$test$;
RESET ROLE;
SET ROLE authenticated;
SELECT public.expect(public.popup_model_intel('Example','Touring')->>'total'='1112','signed in visibility');
RESET ROLE;
\ir ../rollbacks/20261228150557_classified_model_population_down.sql
\ir ../rollbacks/20261228150557_classified_model_population_down.sql
SELECT public.expect(bool_and(to_jsonb(p)=s.settings) AND count(*)=2,'both prior bodies restored exactly')
  FROM saved_readers s JOIN pg_proc p ON p.oid=s.fn;
