-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_grid_indexes -f this-file.sql
-- Contract for 20261230230200_grid_and_baseline_indexes.sql: the bodies of vehicles_by_filters and bat_market_baseline, as
-- live on 2026-12-30, each use their index, and the grid returns the same cars in the same order with and without it.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.vehicles (bat_watchers int4, canonical_outcome text, canonical_platform text, canonical_sold_price numeric, city text, color_family text, deleted_at timestamptz, id uuid, is_public bool, make text, mileage int4, model text, primary_image_url text, sale_date date, sale_price int4, sold_price int4, state text, trim text, year int4);
CREATE TABLE public.auction_events (auction_end_date timestamptz, duplicate_of uuid, high_bid numeric, outcome text, source text, winning_bid numeric);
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
$function$

;
CREATE OR REPLACE FUNCTION public.bat_market_baseline(p_months integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'months', greatest(1, least(coalesce(p_months, 12), 36)),
    'sold', count(*) FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0),
    'not_sold', count(*) FILTER (WHERE e.outcome IN ('no_sale', 'reserve_not_met')),
    'sell_through', CASE WHEN count(*) FILTER (WHERE e.outcome IN ('sold', 'no_sale', 'reserve_not_met')) > 0
        THEN round((count(*) FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0))::numeric
             / nullif(count(*) FILTER (WHERE (e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0)
                                          OR e.outcome IN ('no_sale', 'reserve_not_met')), 0), 4) END,
    'median_sold', percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(e.winning_bid, e.high_bid))
        FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0),
    'avg_sold', round(avg(coalesce(e.winning_bid, e.high_bid))
        FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0)))
  FROM public.auction_events e
  WHERE e.source = 'bat' AND e.duplicate_of IS NULL AND e.auction_end_date < now()
    AND e.auction_end_date >= now() - make_interval(months => greatest(1, least(coalesce(p_months, 12), 36)));
$function$

;
INSERT INTO public.vehicles (id, year, make, model, primary_image_url, canonical_platform, sale_price, is_public)
SELECT gen_random_uuid(), 1960 + i % 60, CASE WHEN i % 4 = 0 THEN 'Porsche' ELSE 'Ford' END, 'M' || i % 7, 'https://img.example/' || i,
  CASE WHEN i % 3 = 0 THEN 'bat' WHEN i % 3 = 1 THEN 'craigslist' END, CASE WHEN i % 5 > 0 THEN i END, i % 11 > 0
FROM generate_series(1, 40000) i;
INSERT INTO public.auction_events (source, auction_end_date, outcome, winning_bid, high_bid)
SELECT CASE WHEN i % 4 = 0 THEN 'bat' ELSE 'mecum' END, now() - make_interval(hours => i), CASE WHEN i % 5 = 0 THEN 'reserve_not_met' ELSE 'sold' END, i, i
FROM generate_series(1, 40000) i;
CREATE TEMP TABLE before_index AS SELECT row_number() OVER () n, * FROM public.vehicles_by_filters('{"make":"Porsche"}');
CREATE TEMP TABLE before_baseline AS SELECT public.bat_market_baseline(12) j;

\ir ../migrations/20261230230200_grid_and_baseline_indexes.sql
\ir ../migrations/20261230230200_grid_and_baseline_indexes.sql
VACUUM ANALYZE public.vehicles;
VACUUM ANALYZE public.auction_events;

DO $$ BEGIN
  IF (SELECT count(*) FROM before_index) <> 60 OR EXISTS (
    SELECT 1 FROM before_index b FULL JOIN (SELECT row_number() OVER () n, * FROM public.vehicles_by_filters('{"make":"Porsche"}')) a USING (n)
    WHERE a.id IS DISTINCT FROM b.id) THEN RAISE EXCEPTION 'the grid changed its cars or their order'; END IF;
  IF (SELECT j FROM before_baseline) IS DISTINCT FROM public.bat_market_baseline(12) THEN RAISE EXCEPTION 'the baseline changed'; END IF;
END $$;
SELECT pg_stat_force_next_flush();
DO $$ BEGIN
  PERFORM pg_stat_clear_snapshot();
  IF (SELECT idx_scan FROM pg_stat_user_indexes WHERE indexrelname = 'idx_vehicles_public_make_house_price') = 0 THEN
    RAISE EXCEPTION 'vehicles_by_filters does not use its index'; END IF;
  IF (SELECT idx_scan FROM pg_stat_user_indexes WHERE indexrelname = 'idx_auction_events_bat_baseline_cov') = 0 THEN
    RAISE EXCEPTION 'bat_market_baseline does not use its index'; END IF;
END $$;
\ir ../rollbacks/20261230230200_grid_and_baseline_indexes_down.sql
