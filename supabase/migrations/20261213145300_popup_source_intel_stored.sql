-- The source popup answers from a stored per-source row.
--
-- popup_source_intel(p_source) read every public vehicle of the source per click, four times (counts, recent sales,
-- live rows, makes), with a per-row vehicle_events check, under its own 14 s limit. 2026-12-13 as anon: bat, mecum and
-- carsandbids were cancelled every time (the plain count for bringatrailer alone: 224,904 rows, 150,643 blocks read,
-- 66 s), so a visitor opening the three biggest sources got "Source details unavailable."
--
--   popup_source_norm(text)            the alias CASE that was inline (bat -> bringatrailer, ...), plus ebay ->
--                                      ebay-motors: popup_source_intel('ebay') answered 31 rows for a source of 162,544
--   popup_source_intel_compute(text)   the same answer in one pass over the source's rows (trust test only on priced
--                                      rows it needs); 126 s for bringatrailer, 81 s for ebay-motors, cold
--   market_stats_cache                 reader 'source', key = normalised source (the table get_year_market_stats and
--                                      get_make_market_stats already read)
--   popup_source_intel_refresh(min_vehicles, min_age)  ONE source per call among those with min_vehicles+ public
--                                      rows: never stored first (largest first), else the oldest answer, none younger
--                                      than min_age (6 h); a cancelled source keeps its previous answer and waits
--   cron popup-source-intel-refresh    29,59 past the hour, one source per run (about 32 sources: each about every
--                                      16 h), yields to closing auctions like market-stats-cache-refresh
--   popup_source_intel(text)           stored row when there is one, else the computation (small sources, as before)
-- Output keys and types are unchanged. No index.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.popup_source_norm(p_source text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN lower(p_source) IN ('bat', 'bat_core', 'bat_import', 'bat_listing', 'bat_profile_extraction', 'bringatrailer') THEN 'bringatrailer'
    WHEN lower(p_source) IN ('c&b', 'carsandbids', 'cars-and-bids') THEN 'cars-and-bids'
    WHEN lower(p_source) IN ('fb', 'facebook', 'fb_marketplace', 'facebook_marketplace') THEN 'facebook_marketplace'
    WHEN lower(p_source) IN ('bj', 'barrett-jackson', 'barrettjackson') THEN 'barrett-jackson'
    WHEN lower(p_source) IN ('rm', 'rm-sothebys', 'rmsothebys') THEN 'rm-sothebys'
    WHEN lower(p_source) IN ('cl', 'craigslist') THEN 'craigslist'
    WHEN lower(p_source) IN ('classic', 'classic.com') THEN 'classic'
    WHEN lower(p_source) IN ('cc', 'collectingcars', 'collecting-cars') THEN 'collecting-cars'
    -- eBay cars are platform_source 'ebay-motors' (162,544 public rows); 'ebay' alone holds 31
    WHEN lower(p_source) IN ('ebay', 'ebay_motors', 'ebaymotors', 'ebay-motors') THEN 'ebay-motors'
    ELSE lower(p_source)
  END
$function$;

CREATE OR REPLACE FUNCTION public.popup_source_intel_compute(p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  norm text := public.popup_source_norm(p_source);
  v_result jsonb;
BEGIN
  WITH src AS MATERIALIZED (
    -- one pass over the source's public rows; everything below reads this set
    SELECT v.id, v.make, v.is_for_sale, v.sale_date, v.sale_price, v.created_at
      FROM public.vehicles v
     WHERE v.platform_source = norm AND v.is_public = true
  ), trusted_recent AS MATERIALIZED (
    -- sales of the last 30 days whose price is trusted (same test as before, now on tens of rows, not the source)
    SELECT s.id, s.sale_date
      FROM src s
     WHERE s.sale_date > now() - interval '30 days' AND s.sale_price > 0
       AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = s.id AND g.price_verification IS NOT NULL)
            OR NOT public.vehicle_sale_price_untrusted(s.id, s.sale_price))
  ), recent AS (
    SELECT o.id, o.sale_date
      FROM (SELECT s.id, s.sale_date, s.sale_price FROM src s WHERE s.sale_price > 0
             ORDER BY s.sale_date DESC NULLS LAST, s.id OFFSET 0) o
     WHERE (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = o.id AND g.price_verification IS NOT NULL)
            OR NOT public.vehicle_sale_price_untrusted(o.id, o.sale_price))
     LIMIT 6
  ), live AS (
    SELECT s.id, s.created_at FROM src s WHERE s.is_for_sale = true ORDER BY s.created_at DESC, s.id LIMIT 4
  ), makes AS (
    SELECT COALESCE(max(l.display_name), (array_agg(btrim(r.make) ORDER BY r.cnt DESC, r.make))[1]) AS label,
           sum(r.cnt)::bigint AS cnt, sum(r.for_sale)::bigint AS for_sale
      FROM (SELECT s.make, count(*) AS cnt, count(*) FILTER (WHERE s.is_for_sale) AS for_sale
              FROM src s WHERE s.make IS NOT NULL GROUP BY s.make) r
      LEFT JOIN public.canonical_make_labels l ON l.make_l = lower(btrim(r.make))
     GROUP BY COALESCE(l.display_name, lower(btrim(r.make)))
     ORDER BY sum(r.cnt) DESC, 1 LIMIT 8
  )
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM src),
    'for_sale', (SELECT count(*) FROM src WHERE is_for_sale = true),
    'sold_this_week', (SELECT count(*) FROM trusted_recent WHERE sale_date > now() - interval '7 days'),
    'sold_this_month', (SELECT count(*) FROM trusted_recent),
    'recent_sales', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', v.id, 'year', v.year, 'make', v.make, 'model', v.model,
                        'sale_price', coalesce(v.sale_price_usd, v.sale_price), 'sale_date', v.sale_date,
                        'thumbnail', v.primary_image_url) ORDER BY r.sale_date DESC NULLS LAST, r.id), '[]'::jsonb)
                       FROM recent r JOIN public.vehicles v ON v.id = r.id),
    'live_now', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', v.id, 'year', v.year, 'make', v.make, 'model', v.model,
                        'price', COALESCE(v.asking_price, v.current_value), 'thumbnail', v.primary_image_url)
                        ORDER BY l.created_at DESC, l.id), '[]'::jsonb)
                   FROM live l JOIN public.vehicles v ON v.id = l.id),
    'top_makes', (SELECT COALESCE(jsonb_agg(jsonb_build_object('label', m.label, 'cnt', m.cnt, 'for_sale', m.for_sale)
                        ORDER BY m.cnt DESC, m.label), '[]'::jsonb) FROM makes m)
  )
  INTO v_result;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.popup_source_intel(p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET statement_timeout TO '14s'
AS $function$
DECLARE
  v_stored jsonb;
BEGIN
  -- Stored answer (market_stats_cache reader 'source', written by popup_source_intel_refresh) whenever one exists;
  -- a source too small to be stored is computed here, as before.
  SELECT c.result INTO v_stored FROM public.market_stats_cache c
   WHERE c.reader = 'source' AND c.key = public.popup_source_norm(p_source) AND c.result IS NOT NULL;
  IF v_stored IS NOT NULL THEN
    RETURN v_stored;
  END IF;
  RETURN public.popup_source_intel_compute(p_source);
END;
$function$;

CREATE OR REPLACE FUNCTION public.popup_source_intel_refresh(p_min_vehicles integer DEFAULT 1000, p_min_age interval DEFAULT '6 hours')
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_key text;
BEGIN
  IF p_min_vehicles IS NULL OR p_min_vehicles < 1 OR p_min_age IS NULL OR p_min_age < interval '0' THEN
    RAISE EXCEPTION 'popup_source_intel_refresh: min_vehicles >= 1 and min_age >= 0';
  END IF;
  -- One source per call: the one never stored (largest first), else the oldest answer, and none younger than
  -- p_min_age. A source cancelled in the last p_min_age waits behind the others.
  WITH want AS (
    -- index-only on idx_vehicles_platform_source_public
    SELECT v.platform_source AS key, count(*) AS n
      FROM public.vehicles v
     WHERE v.is_public = true AND v.platform_source IS NOT NULL AND v.platform_source <> ''
     GROUP BY v.platform_source
    -- only a value that is its own normal form is a key the reader can ask for
    HAVING count(*) >= p_min_vehicles AND public.popup_source_norm(v.platform_source) = v.platform_source
  )
  SELECT w.key INTO v_key
    FROM want w
    LEFT JOIN public.market_stats_cache c ON c.reader = 'source' AND c.key = w.key
   WHERE (c.computed_at IS NULL OR c.computed_at < now() - p_min_age)
     AND (c.failed_at IS NULL OR c.failed_at < now() - p_min_age)
   ORDER BY c.computed_at NULLS FIRST, w.n DESC, w.key
   LIMIT 1;
  IF v_key IS NULL THEN
    RETURN jsonb_build_object('stored', NULL, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
  END IF;
  BEGIN
    INSERT INTO public.market_stats_cache (reader, key, result, computed_at, failed_at)
    VALUES ('source', v_key, public.popup_source_intel_compute(v_key), now(), NULL)
    ON CONFLICT (reader, key) DO UPDATE SET result = EXCLUDED.result, computed_at = EXCLUDED.computed_at, failed_at = NULL;
  EXCEPTION WHEN query_canceled THEN
    -- The job's statement_timeout fired inside this source: its previous answer stays and it waits p_min_age.
    INSERT INTO public.market_stats_cache (reader, key, failed_at) VALUES ('source', v_key, now())
    ON CONFLICT (reader, key) DO UPDATE SET failed_at = now();
    RETURN jsonb_build_object('stored', NULL, 'cancelled', v_key,
                              'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
  END;
  RETURN jsonb_build_object('stored', v_key, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END;
$function$;

REVOKE ALL ON FUNCTION public.popup_source_intel_refresh(integer, interval) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.popup_source_intel_refresh(integer, interval) TO service_role;
GRANT EXECUTE ON FUNCTION public.popup_source_norm(text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.popup_source_intel_compute(text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.popup_source_intel(text) TO anon, authenticated, service_role;

-- The refresh yields while an auction is closing: its name joins the jobs of the auction_close_yield rule row.
UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["popup-source-intel-refresh"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'popup-source-intel-refresh';

SELECT cron.schedule('popup-source-intel-refresh', '29,59 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '280s'; SET lock_timeout = '5s'; SELECT public.popup_source_intel_refresh(1000, interval '6 hours') WHERE NOT public.auction_close_yield('popup-source-intel-refresh');$cmd$);

COMMIT;
