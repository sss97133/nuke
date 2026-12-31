-- Today is a period of the market map: the day that is running, hour by hour, counted the way every other period is.
--
-- Owner, 2026-12-30: "if im clicking to see the data change im expecting to see both visualizer change so i see the tree map of that segment
-- i just chose to inspect". 2026-12-23: "the next is to be able to watch as the day goes by." market_slice() answers for a week and longer,
-- from mv_family_sales, which is folded once a night. The running day had no bars, no map and no list of its own.
--
-- market_slice('1d') gives it in the same shape, with one bar per hour. A sale already stands on its vehicles row when it is confirmed, so the
-- day is read live by the rule of the fold (mv_treemap_outcomes, mv_family_outcomes, mv_family_sales). It is the day after the last one the
-- fold holds, so no sale is in "today" and in the other periods at once. What sells between midnight UTC and the fold (10:10Z) shows once the
-- fold has closed the day before.
--
-- Measured 2026-12-30, read-only on production, the live rule against the fold: 23, 26, 27 and 28 December, 4 and 10 December and 28 November
-- have the same number of cars and the same dollars. Car by car, make, family, model and dollars are equal for every car both hold on 23 to
-- 29 December, 5 December and 23 October. 29 December has three more, sold after that night's fold; 23 October has 393 of the fold's 394.
-- Time for a day: 60 ms (97 sales), 0.23 s (393 sales); of eight days read from disk the slowest took 3.4 s.
--
-- The same check showed 16 of the week's 645 cars listed under a house that did not sell them: market_slice_cars() named the car's house, not
-- the sale's. It now takes the house from the sale itself.

SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE FUNCTION public.market_slice_running_day()
RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  -- The day after the last one the nightly fold holds. The fold runs at 10:10Z, so a finished day stays "today" until it is in the other
  -- periods. From 12:00Z the clock decides: a night without a fold must not leave an old day standing as today.
  SELECT greatest((SELECT s.through + 1 FROM public.market_slice_snapshot s WHERE s.period = '1w'),
                  ((now() AT TIME ZONE 'UTC') - interval '12 hours')::date)
$function$;
COMMENT ON FUNCTION public.market_slice_running_day() IS
  'The market''s running day, a UTC date: the day after the last one market_slice() holds from the nightly fold. 20261231071500.';

-- One day's sales by the rule of the nightly fold, read live. A change to that rule has to be made here too; done_checks
-- "market-today-is-the-folds-rule" compares the two on the last folded day.
CREATE FUNCTION public.market_slice_day_sales(p_day date)
RETURNS TABLE (vehicle_id uuid, brand text, family_key text, family text, model_key text, model text, usd bigint, at timestamptz, house text)
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET plan_cache_mode TO 'force_custom_plan'
AS $function$
#variable_conflict use_column
DECLARE
  v_from timestamptz := p_day::timestamp AT TIME ZONE 'UTC';
  v_to timestamptz := (p_day + 1)::timestamp AT TIME ZONE 'UTC';
  v_folded boolean := coalesce(p_day <= (SELECT s.through FROM public.market_slice_snapshot s WHERE s.period = '1w'), false);
BEGIN
  RETURN QUERY
  WITH clock AS MATERIALIZED (
    SELECT e.vehicle_id, e.source_platform, e.ended_at AS t FROM public.vehicle_events e WHERE e.ended_at >= v_from AND e.ended_at < v_to
    UNION ALL
    SELECT e.vehicle_id, e.source_platform, e.sold_at FROM public.vehicle_events e WHERE e.event_status = 'sold' AND e.sold_at >= v_from AND e.sold_at < v_to
  ), dated AS MATERIALIZED (
    -- A house that gives a day and no time puts a whole session on one second. From October to December 2026 no more than five lots of a house
    -- shared a real closing second, and the smallest session had seven.
    SELECT c.source_platform, c.t FROM clock c GROUP BY 1, 2 HAVING count(DISTINCT c.vehicle_id) > 5
  ), sold AS MATERIALIZED (
    SELECT e.vehicle_id, e.source_platform, e.ended_at, e.sold_at FROM public.vehicle_events e
    WHERE e.event_type = 'auction' AND e.event_status = 'sold' AND e.duplicate_of_event_id IS NULL AND e.ended_at >= v_from AND e.ended_at < v_to
    UNION
    SELECT e.vehicle_id, e.source_platform, e.ended_at, e.sold_at FROM public.vehicle_events e
    WHERE e.event_type = 'auction' AND e.event_status = 'sold' AND e.duplicate_of_event_id IS NULL AND e.sold_at >= v_from AND e.sold_at < v_to
  ), lot AS MATERIALIZED (
    -- When it sold: at its close, or when the sale was confirmed if that was on a later day. Without a time when the house gave none: midnight
    -- to the second is a date too.
    SELECT DISTINCT ON (s.vehicle_id) s.vehicle_id, s.source_platform,
           (SELECT x.t FROM (VALUES (1, s.ended_at), (2, s.sold_at)) x(o, t)
            WHERE x.t > v_from AND x.t < v_to AND NOT EXISTS (SELECT FROM dated d WHERE d.source_platform = s.source_platform AND d.t = x.t)
            ORDER BY x.o LIMIT 1) AS at
    FROM sold s
    ORDER BY s.vehicle_id, (s.ended_at >= v_from AND s.ended_at < v_to) DESC NULLS LAST, s.ended_at DESC NULLS LAST, s.source_platform COLLATE "C"
  ), car AS MATERIALIZED (
    SELECT v.id, coalesce(cm.display_name, initcap(v.make)) AS brand, v.make, v.model, v.year, l.at, l.source_platform,
           CASE WHEN u.vehicle_id IS NOT NULL THEN NULL
                WHEN nullif(v.sale_price, 0) IS NOT NULL
                  THEN CASE WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price::numeric ELSE round(v.sale_price_usd) END
                WHEN coalesce(v.sale_price_currency, 'USD') = 'USD'
                  THEN coalesce(nullif(v.winning_bid, 0)::numeric, nullif(v.bat_sold_price, 0)::numeric, nullif(v.sold_price, 0)::numeric) END AS usd
    FROM lot l
    JOIN public.vehicles v ON v.id = l.vehicle_id
    LEFT JOIN public.canonical_makes cm ON cm.id = v.canonical_make_id
    LEFT JOIN public.vehicle_sale_price_untrusted_ids u ON u.vehicle_id = v.id
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.make IS NOT NULL
      AND (cm.id IS NOT NULL OR (length(v.make) > 2 AND v.make !~* '^[0-9]' AND v.make !~* 'mile|owner|reserve|unknown|other|n/a|none|tbd'))
      AND coalesce(v.sale_date, v.bat_sale_date) = p_day
      AND public.vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url, v.discovery_url, v.sale_price::numeric,
                                    v.notes, v.import_metadata, v.created_at) IS NOT NULL
      -- A day the fold holds is that day's bar of the other periods, sale for sale.
      AND (NOT v_folded OR EXISTS (SELECT FROM public.mv_family_sales f WHERE f.vehicle_id = v.id AND f.sale_date = p_day))
  )
  SELECT c.id, c.brand, coalesce(b.family_key, 'other'), b.family,
         coalesce(d.sub_model_key, lower(btrim(coalesce(c.model, '')))), coalesce(d.sub_model, nullif(c.model, '')),
         c.usd::bigint, c.at, public.market_venue_label(c.source_platform)
  FROM car c
  LEFT JOIN LATERAL public.market_slice_box(c.brand, c.make, c.model, c.year) b ON true
  LEFT JOIN public.model_name_decodes d
    ON d.brand = c.brand AND d.family_key = coalesce(b.family_key, 'other') AND d.model_key = lower(btrim(coalesce(c.model, '')))
  WHERE c.usd > 0;
END
$function$;
COMMENT ON FUNCTION public.market_slice_day_sales(date) IS
  'One UTC day''s confirmed sales with a price, by the rule of mv_family_sales but read live, with the hour and the house of the sale. at is null when the house gave a day and no time. A day the fold already holds has the fold''s cars. Internal: read through market_slice(''1d'') and market_slice_cars(). 20261231071500.';

-- The running day as a market_slice() answer. Bar 0 is what sold without a time, bars 1 to 24 are the hours of the UTC day: always all of them,
-- so a chosen bar stays the same hour while the day goes on.
CREATE FUNCTION public.market_slice_day(p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_day date := public.market_slice_running_day();
  v_sales jsonb; v_running boolean := true; v_out jsonb;
BEGIN
  SELECT jsonb_agg(to_jsonb(s)) INTO v_sales FROM public.market_slice_day_sales(v_day) s;
  -- Nothing sold yet: the last finished day, whole, and it says which day it is.
  IF v_sales IS NULL THEN
    v_running := false;
    v_day := coalesce((SELECT s.through FROM public.market_slice_snapshot s WHERE s.period = '1w'), v_day);
    SELECT jsonb_agg(to_jsonb(s)) INTO v_sales FROM public.market_slice_day_sales(v_day) s;
  END IF;

  WITH cut AS MATERIALIZED (
    SELECT CASE WHEN x.at IS NULL THEN 0 ELSE 1 + extract(hour FROM x.at AT TIME ZONE 'UTC')::integer END AS i,
           CASE WHEN p_brand IS NULL THEN x.brand WHEN p_family_key IS NULL THEN x.family_key ELSE x.model_key END AS g,
           CASE WHEN p_brand IS NULL THEN x.brand WHEN p_family_key IS NULL THEN x.family ELSE x.model END AS g_name,
           CASE WHEN p_brand IS NULL THEN x.family_key WHEN p_family_key IS NULL THEN x.model_key END AS k,
           CASE WHEN p_brand IS NULL THEN x.family WHEN p_family_key IS NULL THEN x.model END AS k_name,
           x.usd, x.family, x.model
    FROM jsonb_to_recordset(v_sales) AS x(brand text, family_key text, family text, model_key text, model text, usd bigint, at timestamptz)
    WHERE (p_brand IS NULL OR x.brand = p_brand) AND (p_family_key IS NULL OR x.family_key = p_family_key) AND (p_model_key IS NULL OR x.model_key = p_model_key)
  ), bar AS (
    SELECT b.i, CASE WHEN b.i > 0 THEN (v_day::timestamp AT TIME ZONE 'UTC') + make_interval(hours => b.i - 1) END AS starts,
           coalesce(t.n, 0) AS n, coalesce(t.usd, 0) AS usd
    FROM generate_series(0, 24) b(i) LEFT JOIN (SELECT c.i, count(*) AS n, sum(c.usd) AS usd FROM cut c GROUP BY c.i) t USING (i)
  ), cell AS (
    SELECT c.g, c.k, c.i, count(*) AS n, sum(c.usd) AS usd FROM cut c GROUP BY 1, 2, 3
  ), part AS (
    SELECT c.g, c.k, sum(c.usd) AS usd, jsonb_agg(jsonb_build_array(c.i, c.n, c.usd) ORDER BY c.i) AS cells FROM cell c GROUP BY 1, 2
  ), part_name AS (
    SELECT c.g, c.k, mode() WITHIN GROUP (ORDER BY c.k_name) AS name FROM cut c GROUP BY 1, 2
  ), grouped AS (
    SELECT p.g, sum(p.usd) AS usd, jsonb_agg(jsonb_build_array(p.k, m.name, p.cells) ORDER BY p.usd DESC, p.k COLLATE "C") AS parts
    FROM part p JOIN part_name m ON m.g = p.g AND m.k IS NOT DISTINCT FROM p.k GROUP BY p.g
  ), group_name AS (
    SELECT c.g, mode() WITHIN GROUP (ORDER BY c.g_name) AS name FROM cut c GROUP BY 1
  )
  SELECT jsonb_build_object(
    'v', 1, 'period', '1d', 'unit', 'hour', 'as_of', now(), 'through', v_day, 'running', v_running,
    'brand', p_brand, 'family_key', p_family_key, 'model_key', p_model_key,
    'family', CASE WHEN p_family_key IS NOT NULL THEN (SELECT max(c.family) FROM cut c) END,
    'model', CASE WHEN p_model_key IS NOT NULL THEN (SELECT mode() WITHIN GROUP (ORDER BY c.model) FROM cut c) END,
    'n', (SELECT count(*) FROM cut), 'usd', (SELECT coalesce(sum(c.usd), 0) FROM cut c),
    'bars', (SELECT jsonb_agg(jsonb_build_array(b.starts, b.starts + interval '1 hour', b.n, b.usd) ORDER BY b.i) FROM bar b),
    'groups', coalesce((SELECT jsonb_agg(jsonb_build_array(q.g, n.name, q.parts) ORDER BY q.usd DESC, q.g COLLATE "C")
                        FROM grouped q JOIN group_name n USING (g)), '[]'::jsonb),
    'unnamed_groups', 0)
  INTO v_out;
  RETURN v_out;
END
$function$;
COMMENT ON FUNCTION public.market_slice_day(text, text, text) IS
  'market_slice(''1d''): the running market day by the hour, or the last finished one while nothing has sold yet (running says which, through is the day). 20261231071500.';

CREATE OR REPLACE FUNCTION public.market_slice(p_period text DEFAULT '1w', p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET statement_timeout TO '8s'
AS $function$
DECLARE s public.market_slice_snapshot;
BEGIN
  IF p_period IS NULL OR p_period NOT IN ('1d', '1w', '1m', '3m', '1y', '5y', 'all')
     OR (p_family_key IS NOT NULL AND p_brand IS NULL) OR (p_model_key IS NOT NULL AND p_family_key IS NULL)
     OR octet_length(p_brand) > 192 OR octet_length(p_family_key) > 192 OR octet_length(p_model_key) > 192 THEN
    RETURN NULL;
  END IF;
  IF p_period = '1d' THEN RETURN public.market_slice_day(p_brand, p_family_key, p_model_key); END IF;
  SELECT * INTO s FROM public.market_slice_snapshot x WHERE x.period = p_period;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF p_brand IS NULL THEN RETURN s.payload; END IF;
  -- One make, on the same last day as the answer for every make.
  RETURN public.market_slice_build(s.through, s.fold_as_of, p_period, p_brand, p_family_key, p_model_key);
END
$function$;
COMMENT ON FUNCTION public.market_slice(text, text, text, text) IS
  'One cut of the market: a period (1d, 1w, 1m, 3m, 1y, 5y, all) and inside it every make, one make, one family or one model. The bars and the groups are the same sales, so either can be cut by the other. 1d is the running day by the hour, read live; the others end on the last day of the nightly fold. 20261230214500, 20261231071500.';

-- One more argument, so it is a new function. Every caller names its arguments, and the ones it names stay.
DROP FUNCTION public.market_slice_cars(date, date, text, text, text, integer, integer);
CREATE FUNCTION public.market_slice_cars(p_from date, p_to date, p_brand text DEFAULT NULL, p_family_key text DEFAULT NULL, p_model_key text DEFAULT NULL,
                                         p_limit integer DEFAULT 24, p_offset integer DEFAULT 0, p_hour timestamptz DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'pg_temp' SET plan_cache_mode TO 'force_custom_plan' SET statement_timeout TO '8s'
AS $function$
DECLARE
  -- One day, cut to an hour of it or not in the fold yet: read live, as market_slice('1d') does.
  v_live boolean := p_from = p_to AND (p_hour IS NOT NULL OR p_from > coalesce((SELECT s.through FROM public.market_slice_snapshot s WHERE s.period = '1w'), '-infinity'));
  v_out jsonb;
BEGIN
  IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to) OR p_from > p_to OR p_to > current_date
     OR (p_family_key IS NOT NULL AND p_brand IS NULL) OR (p_model_key IS NOT NULL AND p_family_key IS NULL)
     OR octet_length(p_brand) > 192 OR octet_length(p_family_key) > 192 OR octet_length(p_model_key) > 192
     OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 60 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 6000
     OR (p_hour IS NOT NULL AND (p_from <> p_to OR NOT (p_hour = '-infinity' OR (p_hour AT TIME ZONE 'UTC')::date = p_from))) THEN
    RETURN NULL;
  END IF;
  WITH s AS MATERIALIZED (
    SELECT s.vehicle_id, s.brand, s.usd, s.sale_date, NULL::timestamptz AS at, NULL::text AS house
    FROM public.mv_family_sales s
    WHERE NOT v_live AND s.sale_date >= p_from AND s.sale_date <= p_to
      AND (p_brand IS NULL OR s.brand = p_brand) AND (p_family_key IS NULL OR s.family_key = p_family_key)
      AND (p_model_key IS NULL OR EXISTS (
        SELECT FROM public.mv_family_outcomes o
        LEFT JOIN public.model_name_decodes d ON d.brand = s.brand AND d.family_key = s.family_key AND d.model_key = o.model_key
        WHERE o.vehicle_id = s.vehicle_id AND coalesce(d.sub_model_key, o.model_key, '') = p_model_key))
    UNION ALL
    SELECT x.vehicle_id, x.brand, x.usd, p_from, x.at, x.house
    FROM public.market_slice_day_sales(p_from) x
    WHERE v_live AND (p_brand IS NULL OR x.brand = p_brand) AND (p_family_key IS NULL OR x.family_key = p_family_key)
      AND (p_model_key IS NULL OR x.model_key = p_model_key)
      -- The hour that starts then; -infinity: what sold without a time.
      AND (p_hour IS NULL OR CASE WHEN p_hour = '-infinity' THEN x.at IS NULL ELSE x.at >= p_hour AND x.at < p_hour + interval '1 hour' END)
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
               'usd', p.usd, 'on', p.sale_date, 'at', p.at, 'house', CASE WHEN v_live THEN p.house WHEN e.found THEN e.house ELSE h.source END))
               ORDER BY p.usd DESC, p.vehicle_id)
             FROM page p
             JOIN public.vehicles v ON v.id = p.vehicle_id AND v.is_public AND v.deleted_at IS NULL
             -- The house of this sale. A car sold before, or offered elsewhere since, has others.
             LEFT JOIN LATERAL (
               SELECT true AS found, public.market_venue_label(x.source_platform) AS house
               FROM public.vehicle_events x
               WHERE NOT v_live AND x.vehicle_id = p.vehicle_id AND x.event_type = 'auction' AND x.event_status = 'sold' AND x.duplicate_of_event_id IS NULL
                 AND p.sale_date IN ((x.ended_at AT TIME ZONE 'UTC')::date, (x.sold_at AT TIME ZONE 'UTC')::date)
               ORDER BY ((x.ended_at AT TIME ZONE 'UTC')::date = p.sale_date) DESC NULLS LAST, x.ended_at DESC NULLS LAST, x.source_platform COLLATE "C" LIMIT 1) e ON true
             LEFT JOIN LATERAL (SELECT x.source FROM public.v_family_sales_by_venue x WHERE NOT v_live AND e.found IS NULL AND x.vehicle_id = p.vehicle_id LIMIT 1) h ON true), '[]'::jsonb))
  INTO v_out;
  RETURN v_out;
END
$function$;
COMMENT ON FUNCTION public.market_slice_cars(date, date, text, text, text, integer, integer, timestamptz) IS
  'The cars of a market_slice() cut, highest price first, a page at a time, with the middle prices and the house that sold each. For one day p_hour cuts to the hour that starts then, or with -infinity to the sales without a time; at is the time of a sale that has one. 20261230214500, 20261231071500.';

REVOKE ALL ON FUNCTION public.market_slice_running_day(), public.market_slice_day_sales(date), public.market_slice_day(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_slice_running_day(), public.market_slice_day_sales(date), public.market_slice_day(text, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.market_slice_cars(date, date, text, text, text, integer, integer, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_slice_cars(date, date, text, text, text, integer, integer, timestamptz) TO anon, authenticated, service_role;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('market-today-is-the-folds-rule', 'Every sale the nightly fold holds for its last day is found by the live rule behind "today", with the same make, family, model and dollars.',
   $q$WITH f AS (SELECT s.vehicle_id, s.brand, s.family_key, coalesce(d.sub_model_key, o.model_key, '') AS model_key, s.usd FROM public.mv_family_sales s LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = s.vehicle_id LEFT JOIN public.model_name_decodes d ON d.brand = s.brand AND d.family_key = s.family_key AND d.model_key = o.model_key WHERE s.sale_date = (SELECT through FROM public.market_slice_snapshot WHERE period = '1w')) SELECT count(*) FILTER (WHERE l.vehicle_id IS NULL) AS left_n, count(*) AS of_n FROM f LEFT JOIN public.market_slice_day_sales((SELECT through FROM public.market_slice_snapshot WHERE period = '1w')) l ON l.vehicle_id = f.vehicle_id AND l.brand = f.brand AND l.family_key = f.family_key AND l.model_key = f.model_key AND l.usd = f.usd$q$,
   'supabase/migrations/20261231071500_market_slice_today.sql')
ON CONFLICT (key) DO NOTHING;
