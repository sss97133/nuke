-- Compute the first covered day, ranges, attribution and totals from one
-- sale-venue resolution in this statement. No new cache or refresh schedule.
-- Restore 20261213050022 and its 20261213072532 patch to reverse.
SET statement_timeout = '9s';
SET lock_timeout = '1s';
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.market_pace_series(text,text)'::regprocedure
    AND md5(prosrc) IN ('d6eab8bbaacd47b36665b9a329210527','3144ff701b5f741bd60439ce5ad0381a')
    AND prosecdef AND provolatile='s') THEN
    RAISE EXCEPTION 'market_pace_series has changed. Check scopes and time windows.';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.market_pace_series(p_brand text DEFAULT NULL::text, p_family_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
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

  -- Resolve sale venues once for the scoped population. A future sale
  -- can determine the first recorded date, but is never counted today.
  WITH sales_days AS MATERIALIZED (
    SELECT s.sale_date AS d, s.source, count(*)::bigint AS n, sum(s.usd) AS usd
    FROM public.v_family_sales_by_venue s
    WHERE (s.source = ANY (v_houses) OR s.sale_date BETWEEN v_last - 29 AND v_last)
      AND (p_brand IS NULL OR s.brand = p_brand)
      AND (p_family_key IS NULL OR s.family_key = p_family_key)
    GROUP BY 1, 2
  ), first_sale AS (
    SELECT min(d) AS first_day FROM sales_days WHERE source = ANY (v_houses)
  ), by_house AS MATERIALIZED (
    SELECT * FROM sales_days WHERE d <= current_date
  ), agg AS (
    SELECT d, sum(n)::bigint AS n, sum(usd)::bigint AS usd
    FROM by_house WHERE source = ANY (v_houses)
    GROUP BY d
  ), dense AS (
    SELECT g::date AS d, coalesce(a.n, 0) AS n, coalesce(a.usd, 0) AS usd
    FROM generate_series((SELECT first_day FROM first_sale) - 29, current_date, interval '1 day') g
    LEFT JOIN agg a ON a.d = g::date
  ), w AS (
    SELECT d, n, usd,
           sum(n)   OVER (ORDER BY d ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS n30,
           sum(usd) OVER (ORDER BY d ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS usd30,
           sum(n)   OVER (ORDER BY d ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS n7,
           sum(usd) OVER (ORDER BY d ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS usd7
    FROM dense
  ), p AS (
    SELECT d, n, usd, n7, usd7, n30, usd30,
           CASE WHEN d >= (SELECT first_day FROM first_sale) AND d <= v_last THEN round(n30 / 30.0, 2) END AS pace_n,
           CASE WHEN d >= (SELECT first_day FROM first_sale) AND d <= v_last THEN round(usd30 / 30.0) END AS pace_usd
    FROM w
    WHERE d >= (SELECT first_day FROM first_sale)
  ), rng AS (
    SELECT k.key, k.ord,
           greatest(CASE WHEN k.days IS NULL THEN (SELECT min(x.d) FROM p x WHERE x.n30 >= 10 AND x.d <= v_last)
                         ELSE v_last - k.days END, (SELECT first_day FROM first_sale)) AS start_d
    FROM (VALUES ('1w', 1, 7), ('1m', 2, 30), ('3m', 3, 91), ('1y', 4, 365), ('5y', 5, 1826), ('all', 6, NULL::int))
      AS k(key, ord, days)
  ), composition AS (
    -- Compare exactly the two rolling samples behind each change. Include zero houses.
    SELECT r.key, h.house,
           coalesce(sum(b.n) FILTER (WHERE b.d BETWEEN v_last - 29 AND v_last), 0) AS recent,
           coalesce(sum(b.n) FILTER (WHERE b.d BETWEEN r.start_d - 29 AND r.start_d), 0) AS base
    FROM rng r CROSS JOIN unnest(v_houses) AS h(house)
    LEFT JOIN by_house b ON b.source = h.house AND
      (b.d BETWEEN v_last - 29 AND v_last OR b.d BETWEEN r.start_d - 29 AND r.start_d)
    GROUP BY r.key, h.house
  ), rr AS (
    SELECT r.key, r.ord, r.start_d,
           ps.pace_n AS ps_n, ps.pace_usd AS ps_usd, ps.n30 AS ps_n30, ps.usd30 AS ps_usd30,
           pe.pace_n AS pe_n, pe.pace_usd AS pe_usd, pe.n30 AS pe_n30, pe.usd30 AS pe_usd30,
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
      FROM p WHERE p.d >= least(current_date - 366, v_last - 365)), '[]'::jsonb),
    'weeks', coalesce((
      SELECT jsonb_agg(jsonb_build_array(p.d, p.n7, p.usd7, p.pace_n, p.pace_usd) ORDER BY p.d)
      FROM p WHERE p.d <= v_last AND ((v_last - p.d) % 7 = 0 OR p.d = v_last - 1826)), '[]'::jsonb),
    'ranges', coalesce((
      SELECT jsonb_object_agg(rr.key, jsonb_build_object(
        'start', rr.start_d, 'end', v_last,
        'pace_n_start', rr.ps_n, 'pace_n_end', rr.pe_n,
        'pace_usd_start', rr.ps_usd, 'pace_usd_end', rr.pe_usd,
        -- ALL has no change: from the first measured month to now it is mostly the growth of what we capture
        -- (all makes 2003 -> 2026: 0.3 -> 133 sales/day), not of the market.
        'change_n', CASE WHEN rr.key <> 'all' AND rr.ps_n30 > 0 THEN round(rr.pe_n30 / rr.ps_n30 - 1, 4) END,
        'change_usd', CASE WHEN rr.key <> 'all' AND rr.ps_usd30 > 0 THEN round(rr.pe_usd30 / rr.ps_usd30 - 1, 4) END,
        'sample', jsonb_build_object(
          'from', v_last - 29, 'through', v_last, 'base_from', rr.start_d - 29,
          'all_sources', (SELECT coalesce(sum(b.n), 0) FROM by_house b WHERE b.d BETWEEN v_last - 29 AND v_last),
          'movement', CASE WHEN rr.key <> 'all' AND rr.ps_n30 >= 10 AND rr.pe_n30 >= 10
                                AND rr.ps_n30 <> rr.pe_n30 THEN (
            -- Only the handful of rows already computed for the house table.
            -- The largest contributor in the net direction and the other
            -- venues combined add back to the exact change in counted sales.
            SELECT jsonb_build_object('house', t.house, 'change', t.delta, 'others', t.net - t.delta)
            FROM (
              SELECT c.house, c.recent - c.base AS delta, rr.pe_n30 - rr.ps_n30 AS net,
                     sum(c.recent) OVER () AS latest, sum(c.base) OVER () AS earlier,
                     count(*) OVER () AS houses,
                     count(*) OVER (PARTITION BY c.recent - c.base) AS ties
              FROM composition c WHERE c.key = rr.key
              ORDER BY sign(rr.pe_n30 - rr.ps_n30) * (c.recent - c.base) DESC
              LIMIT 1
            ) t
            WHERE t.houses > 1 AND t.ties = 1 AND t.latest = rr.pe_n30 AND t.earlier = rr.ps_n30
          ) END,
          'by_house', (SELECT jsonb_agg(jsonb_build_object(
              'house', c.house, 'recent', c.recent, 'base', c.base) ORDER BY c.recent DESC, c.house)
            FROM composition c WHERE c.key = rr.key)),
        'n30_start', rr.ps_n30, 'n30_end', rr.pe_n30,
        'sold', coalesce(rr.sold, 0), 'usd', coalesce(rr.usd, 0),
        'enough', coalesce(rr.ps_n30 >= 10 AND rr.pe_n30 >= 10, false)))
      FROM rr), '{}'::jsonb)
  ), (SELECT first_day FROM first_sale) INTO v_out, v_first;

  IF v_first IS NULL THEN
    RETURN jsonb_build_object(
      'scope', jsonb_build_object('brand', p_brand, 'family_key', p_family_key),
      'houses', to_jsonb(v_houses), 'as_of', v_as_of, 'fold_day', v_fold_day,
      'settling_from', v_settling_from, 'last_settled', v_last, 'window_days', 30,
      'days', '[]'::jsonb, 'weeks', '[]'::jsonb, 'ranges', '{}'::jsonb);
  END IF;

  RETURN v_out;
END;
$function$;
