-- market_pace_series: clock the series by the sale fold's own build, and give ALL no change.
--
-- 1. mv_family_sales (the series' rows) is built by job refresh-family-sales at 10:10Z from the outcomes folded at 07:10Z
--    (treemap_refreshes). The reader took its fold day from treemap_refreshes, so from 07:10Z to 10:10Z yesterday read
--    as settled while the series held sales only through the day before: an unshaded dip of about 1/30 of the pace,
--    larger than the 1W moves on the face (0.4-0.9% on 2026-12-10). The settling matview now carries fold_built_at
--    (last successful refresh-family-sales run, read hourly), and the reader's fold day is the earlier of the two.
-- 2. ALL's change was the growth of capture (all makes 0.3 sales/day in 2003 against 133 now: +16,500%): null.
-- Objects: mv_market_settling_days (dropped and rebuilt with the new column, empty until the job's next run at :17;
-- the reader skips it while empty), market_pace_series (replaced). Tables written: none.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP MATERIALIZED VIEW public.mv_market_settling_days;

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
       now() AS as_of,
       -- The sale fold's own clock: the last successful build of mv_family_sales (job refresh-family-sales, 10:10Z).
       -- Read here hourly, not per page read (cron.job_run_details has no jobid index: 0.07-0.5 s a lookup).
       (SELECT max(d.end_time) FROM cron.job_run_details d JOIN cron.job j ON j.jobid = d.jobid
         WHERE j.jobname = 'refresh-family-sales' AND d.status = 'succeeded'
           AND d.start_time > now() - interval '3 days') AS fold_built_at
FROM e
LEFT JOIN base b ON b.house = e.house
WHERE e.d >= (now() AT TIME ZONE 'UTC')::date - 14
WITH NO DATA;

CREATE UNIQUE INDEX mv_market_settling_days_house_d ON public.mv_market_settling_days (house, d);
COMMENT ON MATERIALIZED VIEW public.mv_market_settling_days IS
  'Settling clock for market_pace_series (20261210113300, 20261210114100): per measured house and UTC end day of the last '
  '14, public auction episodes (vehicle_events) that ended (ended) and still read open (open: listed, upcoming, active, '
  'pending, live), the house''s own open share 15-45 days back (baseline_share), settling = 10+ ended and open_share > '
  'baseline + 0.10, and fold_built_at = the last successful refresh-family-sales run. Hourly: job '
  'refresh-market-settling-days (refresh_market_settling_days()).';
REVOKE ALL ON public.mv_market_settling_days FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.mv_market_settling_days TO service_role;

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
  v_built timestamptz;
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
    -- mv_family_sales is built at 10:10Z from the outcomes folded at 07:10Z: between the two, and on a day its build
    -- failed, the series holds sales only through the day before its last build. Clock the fold by that build.
    SELECT max(m.fold_built_at) INTO v_built FROM public.mv_market_settling_days m;
    IF v_built IS NOT NULL THEN
      v_fold_day := least(v_fold_day, (v_built AT TIME ZONE 'UTC')::date);
      v_as_of := least(v_as_of, v_built);
    END IF;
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
        -- ALL has no change: from the first measured month to now it is mostly the growth of what we capture
        -- (all makes 2003 -> 2026: 0.3 -> 133 sales/day), not of the market.
        'change_n', CASE WHEN rr.key <> 'all' AND rr.ps_n > 0 THEN round(rr.pe_n / rr.ps_n - 1, 4) END,
        'change_usd', CASE WHEN rr.key <> 'all' AND rr.ps_usd > 0 THEN round(rr.pe_usd / rr.ps_usd - 1, 4) END,
        'n30_start', rr.ps_n30, 'n30_end', rr.pe_n30,
        'sold', coalesce(rr.sold, 0), 'usd', coalesce(rr.usd, 0),
        'enough', coalesce(rr.ps_n30 >= 10 AND rr.pe_n30 >= 10, false)))
      FROM rr), '{}'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$function$;

COMMENT ON FUNCTION public.market_pace_series(text, text) IS
  'The market page line (20261210113300, 20261210114100): per drill scope (all makes; p_brand; p_brand + p_family_key as '
  'mv_family_sales keys them), daily sales and dollars at the measured houses from mv_family_sales, trailing 30-day pace, '
  'settling_from (the earlier of the fold build day, from treemap_refreshes and the last refresh-family-sales run, and the '
  'first settling day of the prior 7 in mv_market_settling_days), and per-range change of pace from range start to the '
  'last settled day (none for ALL; enough = 10+ sales in both 30-day windows). Range buttons zoom; nothing compares windows.';

REVOKE ALL ON FUNCTION public.market_pace_series(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_pace_series(text, text) TO anon, authenticated, service_role;
