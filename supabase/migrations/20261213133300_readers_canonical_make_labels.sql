-- Make labels in four readers fold to the canonical make after the raw count.
--
-- hero_newest (make_ingest), hero_heat (make_heat via hero_make_heat and its live fallback), get_year_market_stats
-- (+ _compute, the cache writer's copy) and popup_source_intel (top_makes) grouped on raw vehicles.make. Measured
-- 2026-12-13: hero_make_heat held 1,750 labels in 51 groups of more than one spelling (69 extra labels: Chevrolet
-- 12,628 / Chev 2; Ford / FORD; Land Rover / Landrover / LAND ROVER); the 24-hour ingest grouping had 554 raw labels,
-- 52 makes under more than one (Ford / FORD 1,627; Mb / Mercedes-Benz 519; bmw / Bmw / BMW 322). The top-N each
-- reader returns showed no duplicate label on the day (ebay showed RAM for Ram); the split spellings were missing
-- from the counts.
--
-- canonical_make_labels (view): lower-cased canonical name, display name and alias -> display_name, only where the
-- text names one make. Each reader keeps its raw aggregate (hero_make_heat_refresh stays index-only on
-- idx_vehicles_hero_heat: 2.9 s; joining vehicles.canonical_make_id instead read the heap, 58 s) and folds the
-- labels afterwards. A make outside canonical_makes folds its case and spacing variants under its most common
-- spelling. Output keys, types and limits are unchanged. No index.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '120s';

CREATE OR REPLACE VIEW public.canonical_make_labels AS
SELECT k.make_l, min(k.display_name) AS display_name
  FROM (SELECT lower(btrim(n)) AS make_l, cm.display_name, cm.id
          FROM public.canonical_makes cm
         CROSS JOIN LATERAL unnest(ARRAY[cm.display_name, cm.canonical_name] || coalesce(cm.aliases, '{}'::text[])) n
         WHERE cm.is_active IS NOT FALSE AND cm.display_name IS NOT NULL AND btrim(coalesce(n, '')) <> '') k
 GROUP BY k.make_l
HAVING count(DISTINCT k.id) = 1;

COMMENT ON VIEW public.canonical_make_labels IS
  'Make text -> canonical display name: canonical_makes names and aliases, lower-cased, kept only where the text names exactly one make. Readers that count by raw vehicles.make join it on lower(btrim(make)) to fold spellings after the count (hero_newest, hero_heat, hero_make_heat_refresh, get_year_market_stats, popup_source_intel).';

GRANT SELECT ON public.canonical_make_labels TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.hero_newest()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
AS $function$
SELECT jsonb_build_object(
  'source_flow', (
    SELECT jsonb_agg(row_to_json(s)) FROM (
      SELECT COALESCE(v.source, v.canonical_platform, v.discovery_source, 'unknown') AS source,
        count(*) AS cnt,
        count(*) FILTER (WHERE v.created_at > now() - interval '1 hour') AS cnt_1h
      FROM vehicles v
      WHERE v.created_at > now() - interval '24 hours' AND v.deleted_at IS NULL
      GROUP BY COALESCE(v.source, v.canonical_platform, v.discovery_source, 'unknown')
      ORDER BY cnt DESC LIMIT 15
    ) s
  ),
  'make_ingest', (
    SELECT jsonb_agg(row_to_json(m)) FROM (
      -- canonical_make_labels: one label per make (chev, FORD, Mb fold into their make) after the raw count
      SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.cnt DESC, r.make))[1]) AS make, sum(r.cnt)::bigint AS cnt
      FROM (SELECT make, count(*) AS cnt
              FROM vehicles WHERE created_at > now() - interval '24 hours' AND deleted_at IS NULL AND make IS NOT NULL
             GROUP BY make) r
      LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
      GROUP BY COALESCE(l.display_name, lower(btrim(r.make))) ORDER BY cnt DESC, 1 LIMIT 20
    ) m
  ),
  'price_brackets', (
    SELECT jsonb_agg(row_to_json(p)) FROM (
      SELECT
        CASE
          WHEN COALESCE(sale_price, asking_price) < 5000 THEN 'UNDER $5K'
          WHEN COALESCE(sale_price, asking_price) < 10000 THEN '$5-10K'
          WHEN COALESCE(sale_price, asking_price) < 25000 THEN '$10-25K'
          WHEN COALESCE(sale_price, asking_price) < 50000 THEN '$25-50K'
          WHEN COALESCE(sale_price, asking_price) < 100000 THEN '$50-100K'
          WHEN COALESCE(sale_price, asking_price) < 250000 THEN '$100-250K'
          ELSE '$250K+'
        END AS bracket,
        count(*) AS cnt
      FROM vehicles WHERE created_at > now() - interval '24 hours' AND deleted_at IS NULL
        AND COALESCE(sale_price, asking_price) IS NOT NULL
      GROUP BY 1 ORDER BY min(COALESCE(sale_price, asking_price))
    ) p
  ),
  'total_24h', (SELECT count(*) FROM vehicles WHERE created_at > now() - interval '24 hours' AND deleted_at IS NULL),
  'total_1h', (SELECT count(*) FROM vehicles WHERE created_at > now() - interval '1 hour' AND deleted_at IS NULL)
);
$function$;

CREATE OR REPLACE FUNCTION public.hero_heat()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- hero_make_heat_v1: make_heat from the stored fold (live aggregate only while it is empty); comment_velocity ranks
  -- from auction_comment_day_counts before it reads vehicles
  WITH hot_vehicles AS (
    SELECT
      v.id,
      v.year,
      COALESCE(v.make, 'Unknown') AS make,
      v.model,
      v.heat_score,
      v.primary_image_url AS thumbnail,
      COALESCE(
        NULLIF(v.sale_price, 0)::numeric,
        NULLIF(v.asking_price, 0::numeric),
        NULLIF(v.current_value, 0::numeric)
      ) AS price
    FROM public.vehicles v
    WHERE v.heat_score IS NOT NULL AND v.heat_score > 0
      AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    ORDER BY v.heat_score DESC, v.id
    LIMIT 30
  ),
  velocity_rank AS (
    SELECT c.vehicle_id, sum(c.n)::bigint AS comment_count_7d
    FROM public.auction_comment_day_counts c
    WHERE c.posted_day > ((now() AT TIME ZONE 'UTC') - interval '7 days')::date
      AND c.n > 0
    GROUP BY c.vehicle_id
    ORDER BY sum(c.n) DESC, c.vehicle_id
    LIMIT 200
  ),
  comment_velocity AS (
    SELECT
      r.vehicle_id AS id,
      r.comment_count_7d,
      v.year,
      COALESCE(v.make, 'Unknown') AS make,
      v.model,
      v.primary_image_url AS thumbnail
    FROM velocity_rank r
    JOIN public.vehicles v ON v.id = r.vehicle_id
    WHERE v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    ORDER BY r.comment_count_7d DESC, r.vehicle_id
    LIMIT 20
  ),
  make_fold AS (
    SELECT f.make, f.total_heat, f.vehicle_count::bigint AS cnt
    FROM public.hero_make_heat f
    ORDER BY f.total_heat DESC, f.make
    LIMIT 20
  ),
  make_live AS (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.cnt DESC, r.make))[1]) AS make, SUM(r.total_heat) AS total_heat, SUM(r.cnt)::bigint AS cnt
    FROM (
      SELECT
        COALESCE(v.make, 'Unknown') AS make,
        SUM(v.heat_score) AS total_heat,
        count(*) AS cnt
      FROM public.vehicles v
      WHERE NOT EXISTS (SELECT 1 FROM public.hero_make_heat)
        AND v.heat_score IS NOT NULL AND v.heat_score > 0
        AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      GROUP BY 1
    ) r
    LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
    GROUP BY COALESCE(l.display_name, lower(btrim(r.make)))
    ORDER BY total_heat DESC, 1
    LIMIT 20
  ),
  make_heat AS (
    SELECT make, total_heat, cnt FROM make_fold
    UNION ALL
    SELECT make, total_heat, cnt FROM make_live
  )
  SELECT jsonb_build_object(
    'top_hot', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'heat_score', heat_score, 'thumbnail', thumbnail, 'price', price
    ) ORDER BY heat_score DESC, id), '[]'::jsonb) FROM hot_vehicles),
    'comment_velocity', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'comment_count_7d', comment_count_7d, 'thumbnail', thumbnail
    ) ORDER BY comment_count_7d DESC, id), '[]'::jsonb) FROM comment_velocity),
    'make_heat', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'make', make, 'total_heat', total_heat, 'count', cnt
    ) ORDER BY total_heat DESC, make), '[]'::jsonb) FROM make_heat),
    'make_heat_as_of', (SELECT max(computed_at) FROM public.hero_make_heat)
  );
$function$;

CREATE OR REPLACE FUNCTION public.hero_make_heat_refresh()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n integer;
BEGIN
  WITH raw AS (
    -- index-only on idx_vehicles_hero_heat (heat_score INCLUDE make); the label fold comes after, on ~1,750 labels
    SELECT COALESCE(v.make, 'Unknown') AS make, sum(v.heat_score) AS total_heat, count(*)::integer AS cnt
      FROM public.vehicles v
     WHERE v.heat_score IS NOT NULL AND v.heat_score > 0
       AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     GROUP BY 1
  ), agg AS (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.cnt DESC, r.make))[1]) AS make, sum(r.total_heat) AS total_heat, sum(r.cnt)::integer AS cnt
      FROM raw r LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
     GROUP BY COALESCE(l.display_name, lower(btrim(r.make)))
  ), gone AS (
    DELETE FROM public.hero_make_heat h WHERE NOT EXISTS (SELECT 1 FROM agg WHERE agg.make = h.make) RETURNING 1
  ), up AS (
    INSERT INTO public.hero_make_heat AS h (make, total_heat, vehicle_count, computed_at)
    SELECT make, total_heat, cnt, now() FROM agg
    ON CONFLICT (make) DO UPDATE
      SET total_heat = EXCLUDED.total_heat, vehicle_count = EXCLUDED.vehicle_count, computed_at = EXCLUDED.computed_at
    RETURNING 1
  )
  SELECT count(*)::integer INTO n FROM up;  -- gone runs to completion whether or not it is read
  RETURN n;
END
$function$;

CREATE OR REPLACE FUNCTION public.get_year_market_stats(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
  v_cached jsonb;
BEGIN
  -- Folded answer (market_stats_cache, refreshed by cron market-stats-cache-refresh) when fresh;
  -- else the live computation below, unchanged.
  SELECT c.result INTO v_cached FROM public.market_stats_cache c
   WHERE c.reader = 'year' AND c.key = p_year::text AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  WITH year_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, make, auction_outcome, sale_status
    FROM vehicles
    WHERE year = p_year AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM year_vehicles
  ),
  top_makes AS (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.count DESC, r.make))[1]) AS make, sum(r.count)::bigint AS count
    FROM (SELECT make, count(*) AS count
            FROM year_vehicles
           WHERE make IS NOT NULL AND make != ''
           GROUP BY make) r
    LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
    GROUP BY COALESCE(l.display_name, lower(btrim(r.make)))
    ORDER BY count DESC, 1
    LIMIT 5
  )
  SELECT jsonb_build_object(
    'year', p_year,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_makes', coalesce((SELECT jsonb_agg(jsonb_build_object('make', tm.make, 'count', tm.count)) FROM top_makes tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  RETURN coalesce(result, jsonb_build_object('year', p_year));
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_year_market_stats_compute(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
BEGIN
  WITH year_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, make, auction_outcome, sale_status
    FROM vehicles
    WHERE is_public = true AND year = p_year AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM year_vehicles
  ),
  top_makes AS (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.count DESC, r.make))[1]) AS make, sum(r.count)::bigint AS count
    FROM (SELECT make, count(*) AS count
            FROM year_vehicles
           WHERE make IS NOT NULL AND make != ''
           GROUP BY make) r
    LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
    GROUP BY COALESCE(l.display_name, lower(btrim(r.make)))
    ORDER BY count DESC, 1
    LIMIT 5
  )
  SELECT jsonb_build_object(
    'year', p_year,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_makes', coalesce((SELECT jsonb_agg(jsonb_build_object('make', tm.make, 'count', tm.count)) FROM top_makes tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  RETURN coalesce(result, jsonb_build_object('year', p_year));
END;
$function$;

CREATE OR REPLACE FUNCTION public.popup_source_intel(p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET statement_timeout TO '14s'
AS $function$
DECLARE
  norm text;
  v_total bigint;
  v_for_sale bigint;
  v_sold_week bigint;
  v_sold_month bigint;
  v_recent jsonb;
  v_live jsonb;
  v_makes jsonb;
BEGIN
  -- Normalize source aliases
  norm := CASE
    WHEN lower(p_source) IN ('bat', 'bat_core', 'bat_import', 'bat_listing', 'bat_profile_extraction', 'bringatrailer') THEN 'bringatrailer'
    WHEN lower(p_source) IN ('c&b', 'carsandbids', 'cars-and-bids') THEN 'cars-and-bids'
    WHEN lower(p_source) IN ('fb', 'facebook', 'fb_marketplace', 'facebook_marketplace') THEN 'facebook_marketplace'
    WHEN lower(p_source) IN ('bj', 'barrett-jackson', 'barrettjackson') THEN 'barrett-jackson'
    WHEN lower(p_source) IN ('rm', 'rm-sothebys', 'rmsothebys') THEN 'rm-sothebys'
    WHEN lower(p_source) IN ('cl', 'craigslist') THEN 'craigslist'
    WHEN lower(p_source) IN ('classic', 'classic.com') THEN 'classic'
    WHEN lower(p_source) IN ('cc', 'collectingcars', 'collecting-cars') THEN 'collecting-cars'
    ELSE lower(p_source)
  END;

  -- Single scan for counts
  SELECT count(*),
         count(*) FILTER (WHERE is_for_sale = true),
         count(*) FILTER (WHERE sale_date > now() - interval '7 days' AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))),
         count(*) FILTER (WHERE sale_date > now() - interval '30 days' AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)))
  INTO v_total, v_for_sale, v_sold_week, v_sold_month
  FROM vehicles
  WHERE platform_source = norm AND is_public = true;

  -- Recent sales
  SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb) INTO v_recent
  FROM (
    SELECT id, year, make, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date, primary_image_url as thumbnail
    FROM vehicles WHERE platform_source = norm AND is_public = true AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
    ORDER BY sale_date DESC NULLS LAST LIMIT 6
  ) sub;

  -- Live now
  SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb) INTO v_live
  FROM (
    SELECT id, year, make, model, COALESCE(asking_price, current_value) as price, primary_image_url as thumbnail
    FROM vehicles WHERE platform_source = norm AND is_public = true AND is_for_sale = true
    ORDER BY created_at DESC LIMIT 4
  ) sub;

  -- Top makes
  SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb) INTO v_makes
  FROM (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.cnt DESC, r.make))[1]) AS label, sum(r.cnt)::bigint AS cnt, sum(r.for_sale)::bigint AS for_sale
    FROM (SELECT make, count(*) AS cnt, count(*) FILTER (WHERE is_for_sale) AS for_sale
            FROM vehicles WHERE platform_source = norm AND is_public = true AND make IS NOT NULL
           GROUP BY make) r
    LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
    GROUP BY COALESCE(l.display_name, lower(btrim(r.make))) ORDER BY sum(r.cnt) DESC, 1 LIMIT 8
  ) sub;

  RETURN jsonb_build_object(
    'total', v_total,
    'for_sale', v_for_sale,
    'sold_this_week', v_sold_week,
    'sold_this_month', v_sold_month,
    'recent_sales', v_recent,
    'live_now', v_live,
    'top_makes', v_makes
  );
END;
$function$;

-- The stored fold takes the new labels now; raw spellings leave with the same statement.
SELECT public.hero_make_heat_refresh();

COMMIT;
