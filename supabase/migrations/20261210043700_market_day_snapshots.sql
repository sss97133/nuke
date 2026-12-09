-- market_day_snapshots_v1_20261209
-- The homepage market map is built from once-a-day matviews (treemap_refresh_all 09:10Z -> mv_family_market 09:50Z ->
-- mv_family_sales 10:10Z) and keeps no memory of what it said yesterday, so a revision (a feed that stalls, a price
-- pass that pulls 36K Mecum prices overnight, a bulk load) is invisible and nothing on the page can say "since
-- yesterday". market_source_days already keeps one row per house per day; this adds the same daily memory per marque
-- and per family, and one reader that puts today beside the previous snapshot.
-- Additive only: two tables, two functions, one cron. Drop the cron and the objects to roll back.

CREATE TABLE IF NOT EXISTS public.market_brand_days (
  day               date        NOT NULL,
  brand             text        NOT NULL,
  sold              bigint,      -- confirmed sales with an amount, every house, all time (mv_brand_market.sold)
  usd               bigint,
  sold_12m          bigint,      -- every house, sale date in the last 365 days (mv_brand_market)
  usd_12m           bigint,
  measured_sold_12m bigint,      -- Bring a Trailer + Mecum + Bonhams only (mv_family_market.bat_*), the map's color
  measured_usd_12m  bigint,
  source_as_of      timestamptz, -- mv_brand_market.as_of the row was read from
  recorded_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, brand)
);

CREATE TABLE IF NOT EXISTS public.market_family_days (
  day               date        NOT NULL,
  brand             text        NOT NULL,
  family_key        text        NOT NULL,
  family            text,
  sold              bigint,
  usd               bigint,
  measured_sold_12m bigint,
  measured_usd_12m  bigint,
  source_as_of      timestamptz,
  recorded_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, brand, family_key)
);

ALTER TABLE public.market_brand_days  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.market_family_days ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS market_brand_days_read  ON public.market_brand_days;
DROP POLICY IF EXISTS market_family_days_read ON public.market_family_days;
CREATE POLICY market_brand_days_read  ON public.market_brand_days  FOR SELECT USING (true);
CREATE POLICY market_family_days_read ON public.market_family_days FOR SELECT USING (true);
GRANT SELECT ON public.market_brand_days, public.market_family_days TO anon, authenticated;

-- Idempotent per day: a second run the same day overwrites that day's rows with the current matview state.
CREATE OR REPLACE FUNCTION public.record_market_day_snapshot()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_day date := current_date;
  v_brands integer := 0;
  v_families integer := 0;
BEGIN
  INSERT INTO public.market_brand_days AS t
    (day, brand, sold, usd, sold_12m, usd_12m, measured_sold_12m, measured_usd_12m, source_as_of, recorded_at)
  SELECT v_day, m.name, m.sold, m.usd, m.sold_12m, m.usd_12m, f.s12, f.u12, m.as_of, now()
  FROM public.mv_brand_market m
  LEFT JOIN (
    SELECT brand, sum(bat_sold_12m)::bigint AS s12, sum(bat_usd_12m)::bigint AS u12
    FROM public.mv_family_market GROUP BY brand
  ) f ON f.brand = m.name
  ON CONFLICT (day, brand) DO UPDATE SET
    sold = EXCLUDED.sold, usd = EXCLUDED.usd, sold_12m = EXCLUDED.sold_12m, usd_12m = EXCLUDED.usd_12m,
    measured_sold_12m = EXCLUDED.measured_sold_12m, measured_usd_12m = EXCLUDED.measured_usd_12m,
    source_as_of = EXCLUDED.source_as_of, recorded_at = EXCLUDED.recorded_at;
  GET DIAGNOSTICS v_brands = ROW_COUNT;

  INSERT INTO public.market_family_days AS t
    (day, brand, family_key, family, sold, usd, measured_sold_12m, measured_usd_12m, source_as_of, recorded_at)
  SELECT v_day, brand, family_key, max(family), sum(sold)::bigint, sum(usd)::bigint,
         sum(bat_sold_12m)::bigint, sum(bat_usd_12m)::bigint, max(as_of), now()
  FROM public.mv_family_market
  WHERE family_key <> 'other'
  GROUP BY brand, family_key
  ON CONFLICT (day, brand, family_key) DO UPDATE SET
    family = EXCLUDED.family, sold = EXCLUDED.sold, usd = EXCLUDED.usd,
    measured_sold_12m = EXCLUDED.measured_sold_12m, measured_usd_12m = EXCLUDED.measured_usd_12m,
    source_as_of = EXCLUDED.source_as_of, recorded_at = EXCLUDED.recorded_at;
  GET DIAGNOSTICS v_families = ROW_COUNT;

  RETURN jsonb_build_object('day', v_day, 'brands', v_brands, 'families', v_families, 'recorded_at', now());
END;
$function$;

REVOKE ALL ON FUNCTION public.record_market_day_snapshot() FROM PUBLIC, anon, authenticated;

-- Today beside the previous snapshot, plus what actually landed and sold per house on each of the last two days.
--   houses:   market_source_days (10:47Z daily) today vs the previous recorded day, with each house's last sale date
--             (mv_family_sales) and records landed today/yesterday (market_source_hours, hourly, UTC days).
--   sold_by_day: confirmed priced sales per house dated today / yesterday / the day before (mv_family_sales).
--   brands / families: the largest changes in lifetime sold count between today's and the previous snapshot,
--             which is where revisions (late landings, price passes, dedupes) show.
CREATE OR REPLACE FUNCTION public.market_day_over_day(p_limit integer DEFAULT 10)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH lim AS (SELECT least(greatest(coalesce(p_limit, 10), 1), 50) AS n),
  hd AS (SELECT max(day) AS d1 FROM public.market_source_days),
  hp AS (SELECT max(day) AS d0 FROM public.market_source_days, hd WHERE day < hd.d1),
  last_sale AS (
    SELECT source AS house, max(sale_date) AS last_sale_date
    FROM public.mv_family_sales WHERE sale_date <= current_date GROUP BY source
  ),
  sold_by_day AS (
    SELECT source AS house,
           count(*) FILTER (WHERE sale_date = current_date)     AS today,
           count(*) FILTER (WHERE sale_date = current_date - 1) AS yesterday,
           count(*) FILTER (WHERE sale_date = current_date - 2) AS day_before
    FROM public.mv_family_sales
    WHERE sale_date BETWEEN current_date - 2 AND current_date
    GROUP BY source
  ),
  houses AS (
    SELECT coalesce(t.house, t.display_name) AS house,
           sum(t.map_sales)::bigint AS map_sales, sum(t.map_sales - coalesce(p.map_sales, 0))::bigint AS d_map_sales,
           sum(t.sales_12m)::bigint AS sales_12m, sum(t.sales_12m - coalesce(p.sales_12m, 0))::bigint AS d_sales_12m,
           sum(t.landed_lots)::bigint AS landed_lots, sum(t.landed_lots - coalesce(p.landed_lots, 0))::bigint AS d_landed_lots
    FROM public.market_source_days t
    CROSS JOIN hd CROSS JOIN hp
    LEFT JOIN public.market_source_days p ON p.day = hp.d0 AND p.source_slug = t.source_slug
    WHERE t.day = hd.d1 AND t.house IS NOT NULL
    GROUP BY 1
  ),
  bd AS (SELECT max(day) AS d1 FROM public.market_brand_days),
  bp AS (SELECT max(day) AS d0 FROM public.market_brand_days, bd WHERE day < bd.d1),
  brands AS (
    SELECT t.brand, t.sold, t.sold - p.sold AS d_sold, t.usd - p.usd AS d_usd,
           t.sold_12m, t.sold_12m - p.sold_12m AS d_sold_12m
    FROM public.market_brand_days t CROSS JOIN bd CROSS JOIN bp
    JOIN public.market_brand_days p ON p.day = bp.d0 AND p.brand = t.brand
    WHERE t.day = bd.d1 AND t.sold IS DISTINCT FROM p.sold
  ),
  fd AS (SELECT max(day) AS d1 FROM public.market_family_days),
  fp AS (SELECT max(day) AS d0 FROM public.market_family_days, fd WHERE day < fd.d1),
  families AS (
    SELECT t.brand, t.family_key, t.family, t.sold, t.sold - p.sold AS d_sold,
           t.measured_sold_12m, t.measured_sold_12m - p.measured_sold_12m AS d_measured_sold_12m
    FROM public.market_family_days t CROSS JOIN fd CROSS JOIN fp
    JOIN public.market_family_days p ON p.day = fp.d0 AND p.brand = t.brand AND p.family_key = t.family_key
    WHERE t.day = fd.d1 AND t.sold IS DISTINCT FROM p.sold
  ),
  intake AS (
    SELECT source_key,
           sum(records) FILTER (WHERE hour >= date_trunc('day', now()))::bigint AS today,
           sum(records) FILTER (WHERE hour >= date_trunc('day', now()) - interval '1 day'
                                  AND hour <  date_trunc('day', now()))::bigint AS yesterday
    FROM public.market_source_hours
    WHERE hour >= date_trunc('day', now()) - interval '1 day'
    GROUP BY source_key
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'house_day', (SELECT d1 FROM hd), 'house_prev_day', (SELECT d0 FROM hp),
    'brand_day', (SELECT d1 FROM bd), 'brand_prev_day', (SELECT d0 FROM bp),
    'map_refreshed_at', (SELECT max(refreshed_at) FROM public.treemap_refreshes),
    'houses', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'house', h.house, 'map_sales', h.map_sales, 'd_map_sales', h.d_map_sales,
        'sales_12m', h.sales_12m, 'd_sales_12m', h.d_sales_12m,
        'landed_lots', h.landed_lots, 'd_landed_lots', h.d_landed_lots,
        'last_sale_date', ls.last_sale_date,
        'sold_today', coalesce(s.today, 0), 'sold_yesterday', coalesce(s.yesterday, 0), 'sold_day_before', coalesce(s.day_before, 0)
      ) ORDER BY h.map_sales DESC NULLS LAST)
      FROM houses h
      LEFT JOIN last_sale ls ON ls.house = h.house
      LEFT JOIN sold_by_day s ON s.house = h.house), '[]'::jsonb),
    'intake', coalesce((
      SELECT jsonb_agg(jsonb_build_object('source_key', source_key, 'today', coalesce(today, 0), 'yesterday', coalesce(yesterday, 0))
        ORDER BY coalesce(yesterday, 0) + coalesce(today, 0) DESC)
      FROM intake), '[]'::jsonb),
    'brands', coalesce((
      SELECT jsonb_agg(to_jsonb(b) ORDER BY abs(b.d_sold) DESC, b.brand)
      FROM (SELECT * FROM brands ORDER BY abs(d_sold) DESC, brand LIMIT (SELECT n FROM lim)) b), '[]'::jsonb),
    'families', coalesce((
      SELECT jsonb_agg(to_jsonb(f) ORDER BY abs(f.d_sold) DESC, f.brand, f.family_key)
      FROM (SELECT * FROM families ORDER BY abs(d_sold) DESC, brand, family_key LIMIT (SELECT n FROM lim)) f), '[]'::jsonb)
  );
$function$;

GRANT EXECUTE ON FUNCTION public.market_day_over_day(integer) TO anon, authenticated;

-- After mv_family_sales (10:10Z) and before market_source_days (10:47Z) has nothing to wait on; 10:30Z daily.
DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'record-market-day-snapshot';
    PERFORM cron.schedule('record-market-day-snapshot', '30 10 * * *',
      $job$SELECT set_config('app.writer', 'record-market-day-snapshot', false); SET statement_timeout = '120s'; SELECT public.record_market_day_snapshot()$job$);
  END IF;
END
$cron$;
