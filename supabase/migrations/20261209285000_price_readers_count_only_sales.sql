-- FIR-15: price readers count only real sales. canonical_sold_price is a sold price only when canonical_outcome
-- is 'sold' (or an asking price when 'for_sale'). A reserve-not-met / ended / unknown row carries no price here,
-- whatever the column still holds (rows not yet cleared by no_sale_price_clear_v1, or written by older code).
-- No table changes; function bodies only. Down: restore each function from its previous definition (git history).

CREATE OR REPLACE FUNCTION public.price_histogram(p_filters jsonb DEFAULT '{}'::jsonb, p_buckets integer DEFAULT 40)
 RETURNS TABLE(bucket integer, lo bigint, hi bigint, n bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$   WITH priced AS (     SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END))::numeric AS p     FROM vehicles     WHERE is_public AND deleted_at IS NULL       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500       AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000       AND (p_filters->>'make'  IS NULL OR make = p_filters->>'make')       AND (p_filters->>'model' IS NULL OR model = p_filters->>'model')       AND (p_filters->>'year'  IS NULL OR year::text = p_filters->>'year')   ), b AS (     SELECT width_bucket(ln(p), ln(500), ln(10000000), p_buckets) AS wb FROM priced   )   SELECT wb,          round(exp(ln(500) + (ln(10000000)-ln(500)) * (wb-1) / p_buckets))::bigint,          round(exp(ln(500) + (ln(10000000)-ln(500)) *  wb    / p_buckets))::bigint,          count(*)   FROM b GROUP BY wb ORDER BY wb; $function$;

CREATE OR REPLACE FUNCTION public.market_pulse_filtered(p_group_by text, p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 40)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, avg_year integer, image_url text, sell_through integer, total_value bigint, p25 bigint, p50 bigint, p75 bigint, price_n integer, watch_sum bigint, watch_n integer, auction_med bigint, market_med bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH v AS (
    SELECT make, model, year, city, state, sale_date, color_family, mileage,
           bat_watchers AS watchers,
           (sale_status='sold' OR auction_status='sold') AS is_sold,
           COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) AS price,
           primary_image_url AS img,
           CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END AS plat_rank,
           lower(source) = ANY (ARRAY[
             'bat','bring_a_trailer','bringatrailer','mecum','barrett-jackson','cars_and_bids',
             'bonhams','rm-sothebys','gooding','leake','silver-auctions','kruse','auctions-america',
             'mccormicks','russo-and-steele','pcarmarket','gaa-classic-cars','palm-springs-exotic',
             'themarket-bonhams','h-and-h','coys','worldwide-auctioneers','shannons','broad_arrow',
             'artcurial','collecting_cars','branson-auctions','midamerica','gpk-auctions','historics',
             'hollywood-car-auction','sbx-cars','grand-prix-classics','carlisle']) AS is_auction,
           lower(source) = ANY (ARRAY[
             'facebook_marketplace','facebook-marketplace','facebook-saved','classiccars-com',
             'classiccars.com','craigslist','ksl','jamesedition','erclassics','hemmings','ebay',
             'classic-com','dealer_website','barnfinds','classic-driver','dupont registry',
             'autotrader','cars_com']) AS is_marketplace
    FROM vehicles WHERE is_public
  )
  SELECT
    (CASE p_group_by WHEN 'make' THEN (make) WHEN 'model' THEN (model) WHEN 'year' THEN (year::text) WHEN 'metro' THEN (city||', '||state) WHEN 'dow' THEN (to_char(sale_date,'Dy')) WHEN 'color' THEN (color_family) WHEN 'price' THEN (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) WHEN 'mileage' THEN (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) WHEN 'popularity' THEN (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) END) AS name,
    count(*)::bigint,
    count(*)::bigint,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY price)::bigint,
    round(avg(year))::int,
    (array_agg(img ORDER BY plat_rank, price DESC NULLS LAST) FILTER (WHERE img IS NOT NULL AND img <> ''))[1],
    round(100.0*count(*) FILTER (WHERE is_sold)/count(*))::int,
    -- pulse metrics ----------------------------------------------------
    sum(price) FILTER (WHERE price IS NOT NULL)::bigint AS total_value,
    percentile_cont(0.25) WITHIN GROUP (ORDER BY price)::bigint AS p25,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY price)::bigint AS p50,
    percentile_cont(0.75) WITHIN GROUP (ORDER BY price)::bigint AS p75,
    count(*) FILTER (WHERE price IS NOT NULL)::int AS price_n,
    sum(watchers) FILTER (WHERE watchers IS NOT NULL)::bigint AS watch_sum,
    count(*) FILTER (WHERE watchers IS NOT NULL)::int AS watch_n,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE is_auction)::bigint AS auction_med,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE is_marketplace)::bigint AS market_med
  FROM v
  WHERE (CASE p_group_by WHEN 'make' THEN (make) WHEN 'model' THEN (model) WHEN 'year' THEN (year::text) WHEN 'metro' THEN (city||', '||state) WHEN 'dow' THEN (to_char(sale_date,'Dy')) WHEN 'color' THEN (color_family) WHEN 'price' THEN (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) WHEN 'mileage' THEN (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) WHEN 'popularity' THEN (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) END) IS NOT NULL
    AND (CASE p_group_by WHEN 'make' THEN (make) WHEN 'model' THEN (model) WHEN 'year' THEN (year::text) WHEN 'metro' THEN (city||', '||state) WHEN 'dow' THEN (to_char(sale_date,'Dy')) WHEN 'color' THEN (color_family) WHEN 'price' THEN (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) WHEN 'mileage' THEN (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) WHEN 'popularity' THEN (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) END) <> ''
    AND (NOT (p_filters ? 'make') OR (make) = p_filters->>'make')
    AND (NOT (p_filters ? 'model') OR (model) = p_filters->>'model')
    AND (NOT (p_filters ? 'year') OR (year::text) = p_filters->>'year')
    AND (NOT (p_filters ? 'metro') OR (city||', '||state) = p_filters->>'metro')
    AND (NOT (p_filters ? 'dow') OR (to_char(sale_date,'Dy')) = p_filters->>'dow')
    AND (NOT (p_filters ? 'color') OR (color_family) = p_filters->>'color')
    AND (NOT (p_filters ? 'price') OR (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) = p_filters->>'price')
    AND (NOT (p_filters ? 'mileage') OR (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) = p_filters->>'mileage')
    AND (NOT (p_filters ? 'popularity') OR (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) = p_filters->>'popularity')
  GROUP BY (CASE p_group_by WHEN 'make' THEN (make) WHEN 'model' THEN (model) WHEN 'year' THEN (year::text) WHEN 'metro' THEN (city||', '||state) WHEN 'dow' THEN (to_char(sale_date,'Dy')) WHEN 'color' THEN (color_family) WHEN 'price' THEN (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) WHEN 'mileage' THEN (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) WHEN 'popularity' THEN (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) END)
  ORDER BY count(*) DESC
  LIMIT p_limit;
$function$;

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
      FROM public.vehicles WHERE is_public AND primary_image_url IS NOT NULL AND primary_image_url <> ''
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

CREATE OR REPLACE FUNCTION public.county_density_filtered(p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(fips text, state_fips text, n bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT mc.fips, max(mc.state_fips), count(*)::bigint
  FROM mv_vehicle_county mc
  JOIN vehicles v ON v.id = mc.vehicle_id AND v.is_public AND v.deleted_at IS NULL
  WHERE (p_filters->>'make'  IS NULL OR v.make  = p_filters->>'make')
    AND (p_filters->>'model' IS NULL OR v.model = p_filters->>'model')
    AND (p_filters->>'year_min' IS NULL OR v.year >= (p_filters->>'year_min')::int)
    AND (p_filters->>'year_max' IS NULL OR v.year <= (p_filters->>'year_max')::int)
    AND (p_filters->>'price_min' IS NULL OR COALESCE(v.sale_price, v.sold_price, (CASE WHEN v.canonical_outcome IN ('sold', 'for_sale') THEN v.canonical_sold_price END)) >= (p_filters->>'price_min')::numeric)
    AND (p_filters->>'price_max' IS NULL OR COALESCE(v.sale_price, v.sold_price, (CASE WHEN v.canonical_outcome IN ('sold', 'for_sale') THEN v.canonical_sold_price END)) <= (p_filters->>'price_max')::numeric)
  GROUP BY mc.fips;
$function$;

CREATE OR REPLACE FUNCTION public.treemap_live(p_make text DEFAULT NULL::text, p_model text DEFAULT NULL::text)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$  WITH base AS (    SELECT v.make, v.model, v.year,           COALESCE(v.sale_price, v.sold_price, (CASE WHEN v.canonical_outcome IN ('sold', 'for_sale') THEN v.canonical_sold_price END)) AS price    FROM vehicles v    WHERE v.auction_status = 'active'      AND (p_make  IS NULL OR lower(v.make)  = lower(p_make))      AND (p_model IS NULL OR lower(v.model) = lower(p_model))  ), grp AS (    SELECT CASE             WHEN p_make IS NULL  THEN make             WHEN p_model IS NULL THEN model             ELSE year::text           END AS name,           price    FROM base    WHERE CASE            WHEN p_make IS NULL  THEN make            WHEN p_model IS NULL THEN model            ELSE year::text          END IS NOT NULL  )  SELECT name,         count(*)::bigint AS count,         count(*)::bigint AS value,         percentile_cont(0.5) WITHIN GROUP (ORDER BY price)::bigint AS median_price,         count(price)::bigint AS sold_count  FROM grp  GROUP BY name  ORDER BY count(*) DESC;$function$;
