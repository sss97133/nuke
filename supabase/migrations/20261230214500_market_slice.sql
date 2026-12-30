-- One cut of the market: a period, and inside it a make, a family or a model.
--
-- The market page had two pictures under one control. The line was cut to the chosen period (market_pace_series); the
-- treemap divided every year's sales whatever was chosen (treemap_brand_family_map), so 1W, 1M and ALL drew the same
-- boxes and the header read $21.8B on all of them. The line also counts the four measured houses and the map all of them.
--
-- market_slice() is the one answer both pictures are drawn from: the period's bars and its groups come out of the same
-- rows of mv_family_sales, every house, so the bars, the boxes and the total always add up to the same cars. Each box
-- carries its own bars, so a page can cut both to one bar without another read. market_slice_cars() gives the cars
-- themselves for the same days and the same make, family or model.
--
-- Measured 2026-12-30 before this: last 7 days 645 cars, $35,521,057; all years 348,998 cars, $20,657,768,212. The
-- answers for every make take 0.3 to 1.3 s to compute, so market_slice_refresh() stores those six, in the same job that
-- rebuilds mv_family_sales (refresh-family-sales, 10:10Z) and right after it: the stored answers, the answers computed for
-- one make and the list of cars then always read the same fold. One make's cut is computed when it is asked for (the
-- largest, Chevrolet over all years: 1.5 s; a week: under 0.1 s).

SET lock_timeout = '3s';

CREATE TABLE public.market_slice_snapshot (
  period text PRIMARY KEY CHECK (period IN ('1w', '1m', '3m', '1y', '5y', 'all')),
  through date NOT NULL,
  fold_as_of timestamptz NOT NULL,
  payload jsonb NOT NULL,
  built_at timestamptz NOT NULL DEFAULT now(),
  build_ms integer NOT NULL CHECK (build_ms >= 0)
);
COMMENT ON TABLE public.market_slice_snapshot IS
  'market_slice() answers for every make, one per period, written by market_slice_refresh() right after mv_family_sales is rebuilt. fold_as_of is when that was; through is the last whole UTC day it holds, the last day of every period. 20261230214500.';
ALTER TABLE public.market_slice_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.market_slice_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.market_slice_snapshot TO service_role;

-- Which bar of a period a day falls in, counted from 0. Days and weeks count back from the last day, so every week is a
-- whole one; months and years are the calendar's.
CREATE FUNCTION public.market_slice_bar(p_unit text, p_bars integer, p_through date, p_first_year integer, p_day date)
RETURNS integer LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO 'pg_catalog'
AS $function$
  SELECT CASE p_unit
    WHEN 'day' THEN p_bars - 1 - (p_through - p_day)
    WHEN 'week' THEN p_bars - 1 - (p_through - p_day) / 7
    WHEN 'month' THEN p_bars - 1 - ((extract(year FROM p_through) - extract(year FROM p_day)) * 12
                                    + extract(month FROM p_through) - extract(month FROM p_day))::integer
    WHEN 'year' THEN extract(year FROM p_day)::integer - p_first_year
  END
$function$;

CREATE FUNCTION public.market_slice_build(p_through date, p_as_of timestamptz, p_period text, p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET plan_cache_mode TO 'force_custom_plan'
AS $function$
#variable_conflict use_column
DECLARE
  v_unit text; v_bars integer; v_first_year integer := 1999; v_after date;
  v_cells jsonb; v_family text; v_model text; v_out jsonb;
BEGIN
  v_unit := CASE p_period WHEN '1w' THEN 'day' WHEN '1m' THEN 'day' WHEN '3m' THEN 'week' WHEN '1y' THEN 'week' WHEN '5y' THEN 'month' WHEN 'all' THEN 'year' END;
  -- One sale is dated 1968 and the next one 1999: that one is left out rather than drawn behind thirty empty years.
  v_bars := CASE p_period WHEN '1w' THEN 7 WHEN '1m' THEN 30 WHEN '3m' THEN 13 WHEN '1y' THEN 52 WHEN '5y' THEN 60
                          WHEN 'all' THEN extract(year FROM p_through)::integer - v_first_year + 1 END;
  v_after := CASE v_unit WHEN 'day' THEN p_through - v_bars WHEN 'week' THEN p_through - 7 * v_bars
                         WHEN 'month' THEN (date_trunc('month', p_through) - make_interval(months => v_bars - 1))::date - 1
                         WHEN 'year' THEN make_date(v_first_year, 1, 1) - 1 END;

  -- One row per bar, group and part: [bar, group key, group name, part key, part name, cars, dollars].
  IF p_brand IS NULL THEN
    WITH c AS MATERIALIZED (
      SELECT public.market_slice_bar(v_unit, v_bars, p_through, v_first_year, s.sale_date) AS i, s.brand, s.family_key,
             count(*) AS n, sum(s.usd) AS usd
      FROM public.mv_family_sales s
      WHERE s.sale_date > v_after AND s.sale_date <= p_through
      GROUP BY 1, 2, 3
    ), name AS (
      SELECT k.brand, k.family_key, (SELECT m.family FROM public.mv_family_market m
                                     WHERE m.brand = k.brand AND m.family_key = k.family_key AND m.family IS NOT NULL LIMIT 1) AS family
      FROM (SELECT DISTINCT brand, family_key FROM c) k
    )
    SELECT jsonb_agg(jsonb_build_array(c.i, c.brand, c.brand, c.family_key, name.family, c.n, c.usd))
      INTO v_cells FROM c JOIN name USING (brand, family_key);
  ELSE
    -- A model is its keyed name (model_name_decodes); a name not decoded yet stands alone under its own key.
    WITH c AS MATERIALIZED (
      SELECT public.market_slice_bar(v_unit, v_bars, p_through, v_first_year, s.sale_date) AS i, s.family_key,
             coalesce(d.sub_model_key, o.model_key, '') AS model_key, coalesce(d.sub_model, nullif(o.model, '')) AS model, s.usd
      FROM public.mv_family_sales s
      LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = s.vehicle_id
      LEFT JOIN public.model_name_decodes d ON d.brand = s.brand AND d.family_key = s.family_key AND d.model_key = o.model_key
      WHERE s.brand = p_brand AND s.sale_date > v_after AND s.sale_date <= p_through
        AND (p_family_key IS NULL OR s.family_key = p_family_key)
    ), t AS (
      SELECT c.i, c.family_key, c.model_key, count(*) AS n, sum(c.usd) AS usd
      FROM c WHERE p_model_key IS NULL OR c.model_key = p_model_key
      GROUP BY 1, 2, 3
    ), family AS (
      SELECT k.family_key, (SELECT m.family FROM public.mv_family_market m
                            WHERE m.brand = p_brand AND m.family_key = k.family_key AND m.family IS NOT NULL LIMIT 1) AS family
      FROM (SELECT DISTINCT family_key FROM c) k
    ), model AS (
      SELECT c.family_key, c.model_key, mode() WITHIN GROUP (ORDER BY c.model) AS model FROM c GROUP BY 1, 2
    )
    SELECT jsonb_agg(CASE WHEN p_family_key IS NULL
                          THEN jsonb_build_array(t.i, t.family_key, family.family, t.model_key, model.model, t.n, t.usd)
                          ELSE jsonb_build_array(t.i, t.model_key, model.model, NULL, NULL, t.n, t.usd) END),
           max(family.family), CASE WHEN p_model_key IS NOT NULL THEN max(model.model) END
      INTO v_cells, v_family, v_model
    FROM t JOIN family USING (family_key) JOIN model USING (family_key, model_key);
    IF p_family_key IS NULL THEN v_family := NULL; END IF;
  END IF;

  WITH cell AS MATERIALIZED (
    SELECT (r->>0)::integer AS i, r->>1 AS g, r->>2 AS g_name, r->>3 AS k, r->>4 AS k_name, (r->>5)::integer AS n, (r->>6)::bigint AS usd
    FROM jsonb_array_elements(coalesce(v_cells, '[]'::jsonb)) r
  ), bar AS (
    SELECT b.i,
           CASE v_unit WHEN 'day' THEN p_through - (v_bars - 1 - b.i)
                       WHEN 'week' THEN p_through - 7 * (v_bars - 1 - b.i) - 6
                       WHEN 'month' THEN (date_trunc('month', p_through) - make_interval(months => v_bars - 1 - b.i))::date
                       ELSE make_date(v_first_year + b.i, 1, 1) END AS first_day,
           CASE v_unit WHEN 'day' THEN p_through - (v_bars - 1 - b.i)
                       WHEN 'week' THEN p_through - 7 * (v_bars - 1 - b.i)
                       WHEN 'month' THEN least(p_through, (date_trunc('month', p_through) - make_interval(months => v_bars - 2 - b.i))::date - 1)
                       ELSE least(p_through, make_date(v_first_year + b.i, 12, 31)) END AS last_day,
           coalesce(t.n, 0) AS n, coalesce(t.usd, 0) AS usd
    FROM generate_series(0, v_bars - 1) AS b(i)
    LEFT JOIN (SELECT i, sum(n) AS n, sum(usd) AS usd FROM cell GROUP BY i) t USING (i)
  ), g_all AS (
    SELECT g, max(g_name) AS g_name, sum(n) AS n, sum(usd) AS usd,
           row_number() OVER (ORDER BY sum(usd) DESC, g) AS by_usd, row_number() OVER (ORDER BY sum(n) DESC, sum(usd) DESC, g) AS by_n
    FROM cell GROUP BY g
  ), g_kept AS (
    -- The largest by dollars and the largest by cars; the rest are one group without a name.
    SELECT g FROM g_all WHERE by_usd <= 100 OR by_n <= 100
  ), k_all AS (
    SELECT g, k, row_number() OVER (ORDER BY sum(usd) DESC, g, k) AS by_usd, row_number() OVER (ORDER BY sum(n) DESC, sum(usd) DESC, g, k) AS by_n
    FROM cell JOIN g_kept USING (g) WHERE k IS NOT NULL GROUP BY g, k
  ), part AS (
    SELECT CASE WHEN g_kept.g IS NOT NULL THEN cell.g END AS g,
           CASE WHEN g_kept.g IS NULL OR cell.k IS NULL THEN NULL
                WHEN cell.k = 'other' OR k_all.by_usd <= 300 OR k_all.by_n <= 300 THEN cell.k ELSE 'more' END AS k,
           cell.i, max(cell.k_name) AS k_name, sum(cell.n) AS n, sum(cell.usd) AS usd
    FROM cell LEFT JOIN g_kept USING (g) LEFT JOIN k_all ON k_all.g = cell.g AND k_all.k = cell.k
    GROUP BY 1, 2, 3
  ), part_bars AS (
    SELECT g, k, CASE WHEN k IS DISTINCT FROM 'more' THEN max(k_name) END AS k_name, sum(usd) AS usd,
           jsonb_agg(jsonb_build_array(i, n, usd) ORDER BY i) AS at
    FROM part GROUP BY g, k
  ), grouped AS (
    SELECT p.g, sum(p.usd) AS usd, jsonb_agg(jsonb_build_array(p.k, p.k_name, p.at) ORDER BY p.usd DESC, p.k) AS parts
    FROM part_bars p GROUP BY p.g
  )
  SELECT jsonb_build_object(
    'v', 1, 'period', p_period, 'unit', v_unit, 'as_of', p_as_of, 'through', p_through,
    'brand', p_brand, 'family_key', p_family_key, 'family', v_family, 'model_key', p_model_key, 'model', v_model,
    'n', (SELECT coalesce(sum(n), 0) FROM cell), 'usd', (SELECT coalesce(sum(usd), 0) FROM cell),
    'bars', (SELECT jsonb_agg(jsonb_build_array(first_day, last_day, n, usd) ORDER BY i) FROM bar),
    'groups', coalesce((SELECT jsonb_agg(jsonb_build_array(grouped.g, g_all.g_name, grouped.parts)
                                         ORDER BY (grouped.g IS NULL), grouped.usd DESC, grouped.g)
                        FROM grouped LEFT JOIN g_all USING (g)), '[]'::jsonb),
    'unnamed_groups', (SELECT count(*) FROM g_all) - (SELECT count(*) FROM g_kept))
  INTO v_out;
  RETURN v_out;
END
$function$;

CREATE FUNCTION public.market_slice(p_period text DEFAULT '1w', p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET statement_timeout TO '8s'
AS $function$
DECLARE s public.market_slice_snapshot;
BEGIN
  IF p_period IS NULL OR p_period NOT IN ('1w', '1m', '3m', '1y', '5y', 'all')
     OR (p_family_key IS NOT NULL AND p_brand IS NULL) OR (p_model_key IS NOT NULL AND p_family_key IS NULL)
     OR octet_length(p_brand) > 192 OR octet_length(p_family_key) > 192 OR octet_length(p_model_key) > 192 THEN
    RETURN NULL;
  END IF;
  SELECT * INTO s FROM public.market_slice_snapshot x WHERE x.period = p_period;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF p_brand IS NULL THEN RETURN s.payload; END IF;
  -- One make, on the same last day as the answer for every make.
  RETURN public.market_slice_build(s.through, s.fold_as_of, p_period, p_brand, p_family_key, p_model_key);
END
$function$;
COMMENT ON FUNCTION public.market_slice(text, text, text, text) IS
  'One cut of the market: a period (1w, 1m, 3m, 1y, 5y, all) and optionally a make, family and model. n and usd are every confirmed sale with a price of those days, all houses; bars are [first day, last day, cars, dollars], none missing; groups are [key, name, parts] and parts [key, name, [[bar, cars, dollars], ...]], so a page can cut the bars and the boxes to one bar from the same answer. A group without a key is the smaller ones together (unnamed_groups of them); part "more" is a group''s smaller parts, "other" the cars without a recorded family. NULL when the selection is not valid or nothing is stored yet. 20261230214500.';

CREATE FUNCTION public.market_slice_cars(p_from date, p_to date, p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL,
                                         p_limit integer DEFAULT 24, p_offset integer DEFAULT 0)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET plan_cache_mode TO 'force_custom_plan' SET statement_timeout TO '8s'
AS $function$
DECLARE v_out jsonb;
BEGIN
  IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to) OR p_from > p_to OR p_to > current_date
     OR (p_family_key IS NOT NULL AND p_brand IS NULL) OR (p_model_key IS NOT NULL AND p_family_key IS NULL)
     OR octet_length(p_brand) > 192 OR octet_length(p_family_key) > 192 OR octet_length(p_model_key) > 192
     OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 60 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 6000 THEN
    RETURN NULL;
  END IF;
  WITH s AS MATERIALIZED (
    SELECT s.vehicle_id, s.brand, s.usd, s.sale_date
    FROM public.mv_family_sales s
    WHERE s.sale_date >= p_from AND s.sale_date <= p_to
      AND (p_brand IS NULL OR s.brand = p_brand) AND (p_family_key IS NULL OR s.family_key = p_family_key)
      AND (p_model_key IS NULL OR EXISTS (
        SELECT FROM public.mv_family_outcomes o
        LEFT JOIN public.model_name_decodes d ON d.brand = s.brand AND d.family_key = s.family_key AND d.model_key = o.model_key
        WHERE o.vehicle_id = s.vehicle_id AND coalesce(d.sub_model_key, o.model_key, '') = p_model_key))
  ), page AS (
    SELECT * FROM s ORDER BY usd DESC, vehicle_id LIMIT p_limit OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'v', 1, 'from', p_from, 'to', p_to, 'n', (SELECT count(*) FROM s), 'usd', (SELECT coalesce(sum(usd), 0) FROM s), 'offset', p_offset,
    -- What these sell for: the price a quarter of them stayed under, the middle one and the one a quarter went over. Each is a real sale.
    'middle', (SELECT to_jsonb(percentile_disc(ARRAY[0.25, 0.5, 0.75]) WITHIN GROUP (ORDER BY usd)) FROM s),
    -- Only a car anyone may open: one made private since the last fold is counted above and not listed.
    'cars', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'id', v.id, 'year', v.year, 'make', p.brand, 'model', nullif(btrim(v.model), ''),
               'title', CASE WHEN nullif(btrim(v.model), '') IS NULL THEN v.title END, 'image', v.primary_image_url,
               'usd', p.usd, 'on', p.sale_date, 'house', h.source)) ORDER BY p.usd DESC, p.vehicle_id)
             FROM page p
             JOIN public.vehicles v ON v.id = p.vehicle_id AND v.is_public AND v.deleted_at IS NULL
             LEFT JOIN LATERAL (SELECT x.source FROM public.v_family_sales_by_venue x WHERE x.vehicle_id = p.vehicle_id LIMIT 1) h ON true), '[]'::jsonb))
  INTO v_out;
  RETURN v_out;
END
$function$;
COMMENT ON FUNCTION public.market_slice_cars(date, date, text, text, text, integer, integer) IS
  'The cars of a cut of the market, highest price first: the sales market_slice() counts from p_from to p_to inclusive for the same make, family and model. n, usd and middle (the prices at a quarter, half and three quarters) are the whole cut; cars is one page of it. NULL when the selection is not valid. 20261230214500.';

CREATE FUNCTION public.market_slice_refresh(p_fold_as_of timestamptz DEFAULT now())
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  -- The fold is rebuilt in the middle of a UTC day: the day before is the last one it holds whole.
  v_through date := (p_fold_as_of AT TIME ZONE 'UTC')::date - 1;
  v_period text; v jsonb; t timestamptz; v_cars bigint[] := '{}';
BEGIN
  FOREACH v_period IN ARRAY ARRAY['1w', '1m', '3m', '1y', '5y', 'all'] LOOP
    t := clock_timestamp();
    v := public.market_slice_build(v_through, p_fold_as_of, v_period);
    INSERT INTO public.market_slice_snapshot (period, through, fold_as_of, payload, built_at, build_ms)
    VALUES (v_period, v_through, p_fold_as_of, v, clock_timestamp(), round(extract(epoch FROM clock_timestamp() - t) * 1000)::integer)
    ON CONFLICT (period) DO UPDATE SET through = excluded.through, fold_as_of = excluded.fold_as_of, payload = excluded.payload,
      built_at = excluded.built_at, build_ms = excluded.build_ms;
    v_cars := v_cars || (v->>'n')::bigint;
  END LOOP;
  RETURN jsonb_build_object('through', v_through, 'as_of', p_fold_as_of, 'cars', to_jsonb(v_cars));
END
$function$;
COMMENT ON FUNCTION public.market_slice_refresh(timestamptz) IS
  'Stores the six market_slice() answers for every make. Runs in refresh-family-sales right after mv_family_sales is rebuilt; p_fold_as_of is when that was. 20261230214500.';

REVOKE ALL ON FUNCTION public.market_slice_bar(text, integer, date, integer, date),
  public.market_slice_build(date, timestamptz, text, text, text, text), public.market_slice_refresh(timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_slice_bar(text, integer, date, integer, date),
  public.market_slice_build(date, timestamptz, text, text, text, text), public.market_slice_refresh(timestamptz) TO service_role;
REVOKE ALL ON FUNCTION public.market_slice(text, text, text, text), public.market_slice_cars(date, date, text, text, text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_slice(text, text, text, text), public.market_slice_cars(date, date, text, text, text, integer, integer)
  TO anon, authenticated, service_role;

-- The job that rebuilds the fold stores the answers from it. The COMMIT keeps the fold when an answer cannot be built.
DO $job$
BEGIN
  PERFORM cron.alter_job(jobid, command :=
    $cmd$SET client_min_messages = error; SET statement_timeout = '20min'; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_family_sales; COMMIT; SET statement_timeout = '60s'; SELECT public.market_slice_refresh();$cmd$)
  FROM cron.job WHERE jobname = 'refresh-family-sales';
  IF NOT FOUND THEN RAISE EXCEPTION 'refresh-family-sales is not scheduled'; END IF;
END
$job$;

-- The first answers, from the fold as it stands.
DO $first$
DECLARE v timestamptz;
BEGIN
  SELECT max(d.end_time) INTO v FROM cron.job_run_details d JOIN cron.job j USING (jobid)
  WHERE j.jobname = 'refresh-family-sales' AND d.status = 'succeeded';
  IF v IS NOT NULL THEN PERFORM public.market_slice_refresh(v); END IF;
END
$first$;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('market-periods-are-their-sales', 'Each of the market page''s six periods is at most two days old and counts exactly the sales of its own days.',
   $q$SELECT count(*) FILTER (WHERE s.period IS NULL OR s.through < (now() AT TIME ZONE 'UTC')::date - 2 OR (s.payload->>'n')::bigint IS DISTINCT FROM (SELECT count(*) FROM public.mv_family_sales f WHERE f.sale_date >= (s.payload#>>'{bars,0,0}')::date AND f.sale_date <= s.through)) AS left_n, count(*) AS of_n FROM unnest(ARRAY['1w','1m','3m','1y','5y','all']) p(period) LEFT JOIN public.market_slice_snapshot s USING (period)$q$,
   'supabase/migrations/20261230214500_market_slice.sql')
ON CONFLICT (key) DO NOTHING;
