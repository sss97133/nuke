-- market_pace_series: one line per drill scope (all makes, a make, a model family) for the market page's line graph.
--
-- Owner, 2026-12-10, on Window 1W against VS 5Y: "the 1w vs 5y is a tough read … we just need to allow it to follow the
-- stand line graph method showing the immediate numbers not the whole week". A stock-app line: the range buttons zoom one
-- series; the face shows the latest value and its change from the start of the visible range, never window-vs-window counts.
--
-- Rows:  mv_family_sales (vehicle_id, brand, family_key, source, usd, sale_date = coalesce(v.sale_date, v.bat_sale_date);
--        public, live, merged-away excluded upstream in mv_treemap_outcomes: is_public AND deleted_at IS NULL), at the
--        measured houses (market_measured_houses() as snapshotted in treemap_refreshes.populations at the fold's build;
--        2026-12-10: Bring a Trailer, Mecum, Bonhams).
-- Grain: one calendar day per scope; days without a sale are zero (dense calendar, not the fold's rows).
-- Pace:  trailing 30-day sales per day and dollars per day, ending on the day.
-- Settling: the newest days whose lots ended and have not landed. settling_from = the earliest of
--        (a) the day the fold was last built (treemap_refreshes; sales on and after it are not folded yet) and
--        (b) within the 7 days before it, the first day on which a measured house's public auction episodes that ended
--            that day read open (ended, not landed) more than 10 points over the house's own 15-45-day baseline
--            (mv_market_settling_days, hourly job refresh-market-settling-days).
--        Bounded to 7 days, and against each house's baseline, so lots that never get a result (Mecum lots stuck
--        "listed" since October) do not shade forever.
--        Settling days carry their counts but no pace: the line ends at the last settled day, never shows a drop.
-- Change: per range (1w 1m 3m 1y 5y; all starts on the first day with 10+ sales in its window) from the pace at the range's start to the pace on the last settled day.
--        enough = at least 10 sales in each trailing 30-day window; under it the face says "too few to tell".
-- Shape: { scope, houses, as_of, fold_day, settling_from, last_settled, window_days,
--          days:  [[day, n, usd, pace_n, pace_usd]] the last 366 days, daily (1W .. 1Y),
--          weeks: [[day, n7, usd7, pace_n, pace_usd]] the whole history every 7 days ending on last_settled (5Y, ALL),
--          ranges: {key: {start, end, pace_n_start, pace_n_end, pace_usd_start, pace_usd_end, change_n, change_usd,
--                         n30_start, n30_end, sold, usd, enough}} }

SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- Per measured house and UTC end day of the last 14, its public auction episodes that ended that day and how many still
-- read open (listed, upcoming, active, pending, live: ended but not landed), against the house's own open share on the
-- days 15 to 45 back (lots that never get a result: Mecum 17.2%, Bring a Trailer 0.2%, Bonhams 0%, measured 2026-12-10).
-- A day is settling when its open share runs more than 10 points over that baseline, with 10+ episodes.
-- Folded hourly: the 45-day scan of vehicle_events by ended_at took 47 s cold and 7 s warm (2026-12-10), too slow for a
-- page read. Built empty here; the job's first run fills it (the migration does not wait on a cold scan).
CREATE MATERIALIZED VIEW public.mv_market_settling_days AS
WITH e AS (
  SELECT public.market_venue_label(e.source_platform) AS house,
         (e.ended_at AT TIME ZONE 'UTC')::date AS d,
         count(*)::int AS ended,
         count(*) FILTER (WHERE e.event_status IN ('listed', 'upcoming', 'active', 'pending', 'live'))::int AS open
  FROM public.vehicle_events e
  JOIN public.vehicles v ON v.id = e.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
  WHERE e.ended_at >= now() - interval '45 days'
    AND e.ended_at < now()
    AND public.market_venue_label(e.source_platform) = ANY ((SELECT public.market_measured_houses())::text[])
  GROUP BY 1, 2
), base AS (
  SELECT house, sum(open)::numeric / nullif(sum(ended), 0) AS share
  FROM e
  WHERE d < (now() AT TIME ZONE 'UTC')::date - 14
  GROUP BY house
)
SELECT e.house, e.d, e.ended, e.open,
       round(e.open::numeric / e.ended, 4) AS open_share,
       round(coalesce(b.share, 0), 4) AS baseline_share,
       (e.ended >= 10 AND e.open::numeric / e.ended > coalesce(b.share, 0) + 0.10) AS settling,
       now() AS as_of
FROM e
LEFT JOIN base b ON b.house = e.house
WHERE e.d >= (now() AT TIME ZONE 'UTC')::date - 14
WITH NO DATA;

CREATE UNIQUE INDEX mv_market_settling_days_house_d ON public.mv_market_settling_days (house, d);
COMMENT ON MATERIALIZED VIEW public.mv_market_settling_days IS
  'Settling clock for market_pace_series (20261210113300): per measured house and UTC end day of the last 14, public '
  'auction episodes (vehicle_events) that ended (ended) and still read open (open: listed, upcoming, active, pending, live), '
  'the house''s own open share 15-45 days back (baseline_share), and settling = 10+ ended and open_share > baseline + 0.10. '
  'Hourly: job refresh-market-settling-days (refresh_market_settling_days()).';
REVOKE ALL ON public.mv_market_settling_days FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.mv_market_settling_days TO service_role;

CREATE OR REPLACE FUNCTION public.refresh_market_settling_days()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF (SELECT c.relispopulated FROM pg_class c WHERE c.oid = 'public.mv_market_settling_days'::regclass) THEN
    REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_settling_days;
  ELSE
    REFRESH MATERIALIZED VIEW public.mv_market_settling_days;
  END IF;
END;
$function$;
REVOKE ALL ON FUNCTION public.refresh_market_settling_days() FROM PUBLIC, anon, authenticated;

DO $cron$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-market-settling-days';
  PERFORM cron.schedule('refresh-market-settling-days', '17 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SET lock_timeout = '5s'; SELECT public.refresh_market_settling_days()$cmd$);
END
$cron$;

CREATE OR REPLACE FUNCTION public.market_pace_series(p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_houses text[];
  v_as_of timestamptz;
  v_fold_day date;
  v_open_from date;
  v_settling_from date;
  v_last date;
  v_first date;
  v_out jsonb;
BEGIN
  IF p_family_key IS NOT NULL AND p_brand IS NULL THEN
    RETURN NULL;
  END IF;

  -- The fold's own clock and the houses it measured (treemap_populations() snapshot at the build): one row, no recompute
  -- of v_market_house_coverage (0.5 s) per read.
  SELECT r.refreshed_at,
         ARRAY(SELECT jsonb_array_elements_text(r.populations -> 'measured_houses'))
    INTO v_as_of, v_houses
  FROM public.treemap_refreshes r
  ORDER BY r.refreshed_at DESC
  LIMIT 1;
  IF v_houses IS NULL OR cardinality(v_houses) = 0 THEN
    v_houses := public.market_measured_houses();
  END IF;
  v_fold_day := coalesce((v_as_of AT TIME ZONE 'UTC')::date, current_date);

  IF (SELECT c.relispopulated FROM pg_class c WHERE c.oid = 'public.mv_market_settling_days'::regclass) THEN
    SELECT min(m.d) INTO v_open_from
    FROM public.mv_market_settling_days m
    WHERE m.settling AND m.d >= v_fold_day - 7 AND m.d < v_fold_day;
  END IF;

  v_settling_from := least(coalesce(v_open_from, v_fold_day), v_fold_day);
  v_last := v_settling_from - 1;

  SELECT min(s.sale_date) INTO v_first
  FROM public.mv_family_sales s
  WHERE s.source = ANY (v_houses)
    AND (p_brand IS NULL OR s.brand = p_brand)
    AND (p_family_key IS NULL OR s.family_key = p_family_key);

  IF v_first IS NULL THEN
    RETURN jsonb_build_object(
      'scope', jsonb_build_object('brand', p_brand, 'family_key', p_family_key),
      'houses', to_jsonb(v_houses), 'as_of', v_as_of, 'fold_day', v_fold_day,
      'settling_from', v_settling_from, 'last_settled', v_last, 'window_days', 30,
      'days', '[]'::jsonb, 'weeks', '[]'::jsonb, 'ranges', '{}'::jsonb);
  END IF;

  WITH agg AS (
    SELECT s.sale_date AS d, count(*)::bigint AS n, sum(s.usd)::bigint AS usd
    FROM public.mv_family_sales s
    WHERE s.source = ANY (v_houses)
      AND (p_brand IS NULL OR s.brand = p_brand)
      AND (p_family_key IS NULL OR s.family_key = p_family_key)
      AND s.sale_date <= current_date
    GROUP BY 1
  ), dense AS (
    SELECT g::date AS d, coalesce(a.n, 0) AS n, coalesce(a.usd, 0) AS usd
    FROM generate_series(v_first - 29, current_date, interval '1 day') g
    LEFT JOIN agg a ON a.d = g::date
  ), w AS (
    SELECT d, n, usd,
           sum(n)   OVER (ORDER BY d ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS n30,
           sum(usd) OVER (ORDER BY d ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS usd30,
           sum(n)   OVER (ORDER BY d ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS n7,
           sum(usd) OVER (ORDER BY d ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS usd7
    FROM dense
  ), p AS (
    SELECT d, n, usd, n7, usd7, n30,
           CASE WHEN d >= v_first AND d <= v_last THEN round(n30 / 30.0, 2) END AS pace_n,
           CASE WHEN d >= v_first AND d <= v_last THEN round(usd30 / 30.0) END AS pace_usd
    FROM w
    WHERE d >= v_first
  ), rng AS (
    SELECT k.key, k.ord,
           greatest(CASE WHEN k.days IS NULL THEN (SELECT min(x.d) FROM p x WHERE x.n30 >= 10 AND x.d <= v_last)
                         ELSE v_last - k.days END, v_first) AS start_d
    FROM (VALUES ('1w', 1, 7), ('1m', 2, 30), ('3m', 3, 91), ('1y', 4, 365), ('5y', 5, 1826), ('all', 6, NULL::int))
      AS k(key, ord, days)
  ), rr AS (
    SELECT r.key, r.ord, r.start_d,
           ps.pace_n AS ps_n, ps.pace_usd AS ps_usd, ps.n30 AS ps_n30,
           pe.pace_n AS pe_n, pe.pace_usd AS pe_usd, pe.n30 AS pe_n30,
           (SELECT sum(x.n) FROM p x WHERE x.d > r.start_d AND x.d <= v_last) AS sold,
           (SELECT sum(x.usd) FROM p x WHERE x.d > r.start_d AND x.d <= v_last) AS usd
    FROM rng r
    LEFT JOIN p ps ON ps.d = r.start_d
    LEFT JOIN p pe ON pe.d = v_last
  )
  SELECT jsonb_build_object(
    'scope', jsonb_build_object('brand', p_brand, 'family_key', p_family_key),
    'houses', to_jsonb(v_houses),
    'as_of', v_as_of,
    'fold_day', v_fold_day,
    'settling_from', v_settling_from,
    'last_settled', v_last,
    'window_days', 30,
    'days', coalesce((
      SELECT jsonb_agg(jsonb_build_array(p.d, p.n, p.usd, p.pace_n, p.pace_usd) ORDER BY p.d)
      FROM p WHERE p.d >= current_date - 366), '[]'::jsonb),
    'weeks', coalesce((
      SELECT jsonb_agg(jsonb_build_array(p.d, p.n7, p.usd7, p.pace_n, p.pace_usd) ORDER BY p.d)
      FROM p WHERE p.d <= v_last AND (v_last - p.d) % 7 = 0), '[]'::jsonb),
    'ranges', coalesce((
      SELECT jsonb_object_agg(rr.key, jsonb_build_object(
        'start', rr.start_d, 'end', v_last,
        'pace_n_start', rr.ps_n, 'pace_n_end', rr.pe_n,
        'pace_usd_start', rr.ps_usd, 'pace_usd_end', rr.pe_usd,
        'change_n', CASE WHEN rr.ps_n > 0 THEN round(rr.pe_n / rr.ps_n - 1, 4) END,
        'change_usd', CASE WHEN rr.ps_usd > 0 THEN round(rr.pe_usd / rr.ps_usd - 1, 4) END,
        'n30_start', rr.ps_n30, 'n30_end', rr.pe_n30,
        'sold', coalesce(rr.sold, 0), 'usd', coalesce(rr.usd, 0),
        'enough', coalesce(rr.ps_n30 >= 10 AND rr.pe_n30 >= 10, false)))
      FROM rr), '{}'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$function$;

COMMENT ON FUNCTION public.market_pace_series(text, text) IS
  'The market page line (20261210113300): per drill scope (all makes; p_brand; p_brand + p_family_key as mv_family_sales keys them), '
  'daily sales and dollars at the measured houses from mv_family_sales, trailing 30-day pace, settling_from (fold build day, or '
  'the first of the prior 7 days with >10% of measured-house episodes ended but still open), and per-range change of pace '
  'from range start to the last settled day (enough = 10+ sales in both 30-day windows). Range buttons zoom; nothing compares windows.';

REVOKE ALL ON FUNCTION public.market_pace_series(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_pace_series(text, text) TO anon, authenticated, service_role;
