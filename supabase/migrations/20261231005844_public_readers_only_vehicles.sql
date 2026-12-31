-- vehicles_by_filters, cohort_sellers, search_vehicles_fuzzy: leave out rows that are not vehicles.
--
-- Why: vehicles.listing_kind = 'non_vehicle_item' marks pedal tractors, signs and bicycles. The site's search and the
-- family pages leave them out; these three public readers did not test it. Signed out on 2026-12-30, the iPhone's grid
-- returned 71 of 72 marked rows asked for by name, and the seller list answered for 66 of 67 such names.
--
-- What: the same test everywhere, listing_kind IS DISTINCT FROM 'non_vehicle_item'. Each already reads the car's row, so
-- it costs nothing. price_histogram has the same gap and needs an index first; it is not here. Names, arguments, columns, settings and grants stay.
-- cohort_sellers was live with a body no migration holds (md5 306e737b, same rows as 20261201150100); this starts from it.
-- Contract: supabase/sql/test_public_readers_only_vehicles.sql
-- Undo: supabase/rollbacks/20261231005844_public_readers_only_vehicles_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if one of them is neither the version this was written from nor this one.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT f.sig, f.was, f.becomes, md5(p.prosrc) AS now_md5
      FROM (VALUES
             ('public.vehicles_by_filters(jsonb,integer)', '4537a1550e6780ebdfaa21af33d63c25', '0fd03df236852c366d0f991235f1dec5'),
             ('public.cohort_sellers(text,text,integer,integer)', '306e737bec03c59972d1b87964a71fc7', 'c93eb8a3ac31261e34df6b0574a3466c'),
             ('public.search_vehicles_fuzzy(text,integer)', '8f13c0f9a2529413a11de9ecdc4a1852', 'd099c26e0e2f051eef7289ffd3a44e93')
           ) f(sig, was, becomes)
      LEFT JOIN pg_proc p ON p.oid = to_regprocedure(f.sig)
  LOOP
    IF r.now_md5 IS NULL OR r.now_md5 NOT IN (r.was, r.becomes) THEN
      RAISE EXCEPTION '% changed since 2026-12-31 (md5 %): rebuild this migration on its live body', r.sig, r.now_md5;
    END IF;
  END LOOP;
END $$;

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
      FROM public.vehicles WHERE is_public AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND primary_image_url IS NOT NULL AND primary_image_url <> ''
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
      WHERE lower(v.make) = n.make_l AND lower(v.model) = n.model_l AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      LIMIT p_limit
    ) x
    WHERE n.model_l <> ''
    UNION ALL
    SELECT x.id, x.year, x.make, x.model, x.vin, x.primary_image_url, x.sale_price, n.sim
    FROM names n
    CROSS JOIN LATERAL (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.primary_image_url, v.sale_price
      FROM public.vehicles v
      WHERE lower(v.make) = n.make_l AND (lower(v.model) IS NULL OR lower(v.model) = '') AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      LIMIT p_limit
    ) x
    WHERE n.model_l = ''
  ) h
  ORDER BY h.sim DESC
  LIMIT p_limit;
END;
$function$;
COMMIT;
