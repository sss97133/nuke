-- market-day-v2: the day verdict reads every auction house. Replaces the readers of 20261223234500, which named one house.
--
-- Owner, 2026-12-23: "the homepage right now is supposed to be telling a user if its a good or bad day for the
-- market. simple as that are we red or green thats step one. the next is to be able to watch as the day goes by."
-- Owner, same day: "the tables for bids, wins, reserves is supposed to be normalized across all sources so that
-- when we query ... we see it across the board and if wanted can filter to a specific source."
--
-- No house is named in this file. Every row comes from auction_events (through auction_events_canonical,
-- duplicate_of is null), source is a column, and each house is measured against its own history.
-- The measure: of the lots that closed today with a reserve, how many sold.
--   met   = outcome sold, vehicle not marked no_reserve.
--   unmet = outcome reserve_not_met, no_sale or bid_to.
--   A no-reserve lot always sells, so it is counted and returned (no_reserve_sold) but not in this share; whether
--   it sold well or undersold is a price question for its own reader.
-- Grain and keys
--   market_day_results: one row per Pacific calendar day x auction_events.source: what closed on that day.
--   (market_source_days is a daily snapshot of cumulative totals, a different grain.) Key (day, source).
--   Reserve status is vehicles.reserve_status of the lot's vehicle_id.
-- Writer
--   market_day_results_fold(p_days, p_skip): upserts closed Pacific days [today - p_skip - p_days, today - p_skip),
--   every source. A late result changes its day's row on the next run. Job market-day-results-fold, hourly.
-- Reader
--   market_day_read(): today's lots from auction_events by the end-date index, each source's usual share for this
--   weekday over its 90 closed days before today, the verdict, the houses that have lots today, the last 30 days.
-- Verdict rule (in SQL, not in the page): market_day_state()
--   For each source s with a usual share p_s: expected = sum(closed_s * p_s), variance = sum(closed_s * p_s * (1 - p_s)).
--   met above expected + 2*sqrt(variance) is up, below expected - 2*sqrt(variance) is down; inside, up_slight or
--   down_slight by side; under 20 scored closed lots is early. p_s is the source's same-weekday share when it has
--   4 or more such days, else its share over all its days, else the source is unscored (returned, not judged).
--   A house whose results land late simply shows as awaiting; a house with no history shows as unscored.
-- Measured 2026-12-23 (read-only): 2026-12-22 had 223 Bring a Trailer, 8 Cars & Bids and 2 PCarMarket lots with a
--   result; reserve-lot share on Bring a Trailer ran 47-85% a day over 24 days, about 59% overall.

SET statement_timeout = '120s';
SET lock_timeout = '5s';

COMMENT ON COLUMN public.market_day_results.source IS 'auction_events.source: every house that closed a lot that day.';
COMMENT ON COLUMN public.market_day_results.reserve_unmet IS 'Closed lots that did not sell: outcome reserve_not_met, no_sale or bid_to.';

CREATE OR REPLACE FUNCTION public.market_day_results_fold(p_days integer DEFAULT 3, p_skip integer DEFAULT 0)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_to date := (now() AT TIME ZONE 'America/Los_Angeles')::date - least(greatest(coalesce(p_skip, 0), 0), 400);
  v_from date := v_to - least(greatest(coalesce(p_days, 3), 1), 60);
  v_rows integer;
BEGIN
  INSERT INTO public.market_day_results AS t (day, source, reserve_met, reserve_unmet, no_reserve_sold, sold_usd, recorded_at)
  SELECT (a.auction_end_date AT TIME ZONE 'America/Los_Angeles')::date,
         a.source,
         count(*) FILTER (WHERE a.outcome = 'sold' AND v.reserve_status IS DISTINCT FROM 'no_reserve'),
         count(*) FILTER (WHERE a.outcome IN ('reserve_not_met', 'no_sale', 'bid_to')),
         count(*) FILTER (WHERE a.outcome = 'sold' AND v.reserve_status = 'no_reserve'),
         coalesce(sum(a.winning_bid) FILTER (WHERE a.outcome = 'sold'), 0),
         now()
  FROM public.auction_events_canonical a
  LEFT JOIN public.vehicles v ON v.id = a.vehicle_id
  WHERE a.outcome IN ('sold', 'reserve_not_met', 'no_sale', 'bid_to')
    AND a.source IS NOT NULL
    AND a.duplicate_of IS NULL
    AND a.auction_end_date >= v_from::timestamp AT TIME ZONE 'America/Los_Angeles'
    AND a.auction_end_date <  v_to::timestamp AT TIME ZONE 'America/Los_Angeles'
  GROUP BY 1, 2
  ON CONFLICT (day, source) DO UPDATE
    SET reserve_met = excluded.reserve_met, reserve_unmet = excluded.reserve_unmet,
        no_reserve_sold = excluded.no_reserve_sold, sold_usd = excluded.sold_usd, recorded_at = excluded.recorded_at
    WHERE (t.reserve_met, t.reserve_unmet, t.no_reserve_sold, t.sold_usd)
      IS DISTINCT FROM (excluded.reserve_met, excluded.reserve_unmet, excluded.no_reserve_sold, excluded.sold_usd);
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END
$fn$;
COMMENT ON FUNCTION public.market_day_results_fold(integer, integer) IS
  'market-day-v2: re-folds p_days closed Pacific days ending p_skip days before today, every source, into market_day_results. Returns rows written or changed. At most 60 days a call.';
REVOKE ALL ON FUNCTION public.market_day_results_fold(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_day_results_fold(integer, integer) TO service_role;

DROP FUNCTION IF EXISTS public.market_day_state(integer, integer, numeric);

-- One day's verdict from its scored reserve lots. The page never decides the colour.
CREATE OR REPLACE FUNCTION public.market_day_state(p_met integer, p_closed integer, p_expected numeric, p_variance numeric)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, public
AS $fn$
  SELECT CASE
    WHEN p_expected IS NULL OR p_variance IS NULL OR coalesce(p_closed, 0) = 0 AND p_expected IS NULL THEN 'unknown'
    WHEN coalesce(p_closed, 0) < 20 THEN 'early'
    WHEN p_met > p_expected + 2 * sqrt(greatest(p_variance, 0)) THEN 'up'
    WHEN p_met < p_expected - 2 * sqrt(greatest(p_variance, 0)) THEN 'down'
    WHEN p_met > p_expected THEN 'up_slight'
    WHEN p_met < p_expected THEN 'down_slight'
    ELSE 'normal' END
$fn$;
COMMENT ON FUNCTION public.market_day_state(integer, integer, numeric, numeric) IS
  'market-day-v2 verdict over scored reserve lots: up or down when met is more than two standard deviations (sqrt of p_variance) from p_expected; up_slight or down_slight inside that band, by side; normal when equal; early under 20 closed lots; unknown with no expectation.';

CREATE OR REPLACE FUNCTION public.market_day_read()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
SET statement_timeout = '8s'
AS $fn$
WITH b AS MATERIALIZED (
  SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date AS day,
         extract(dow FROM (now() AT TIME ZONE 'America/Los_Angeles')::date)::integer AS dow,
         (now() AT TIME ZONE 'America/Los_Angeles')::date::timestamp AT TIME ZONE 'America/Los_Angeles' AS starts
), lots AS MATERIALIZED (
  -- s: sold, reserve met. u: did not sell. n: sold at no reserve. o: still open. q: still open at no reserve.
  SELECT a.source, a.auction_end_date AS ends,
         CASE WHEN a.outcome IN ('reserve_not_met', 'no_sale', 'bid_to') THEN 'u'
              WHEN a.outcome = 'sold' AND v.reserve_status = 'no_reserve' THEN 'n'
              WHEN a.outcome = 'sold' THEN 's'
              WHEN v.reserve_status = 'no_reserve' THEN 'q'
              ELSE 'o' END AS code,
         a.auction_end_date <= now() AS due,
         CASE WHEN a.outcome = 'sold' THEN a.winning_bid END AS bid
  FROM public.auction_events_canonical a
  LEFT JOIN public.vehicles v ON v.id = a.vehicle_id
  CROSS JOIN b
  WHERE a.source IS NOT NULL
    AND a.duplicate_of IS NULL
    AND a.outcome IN ('sold', 'reserve_not_met', 'no_sale', 'bid_to', 'live', 'pending')
    AND a.auction_end_date >= b.starts AND a.auction_end_date < b.starts + interval '1 day'
), hist AS MATERIALIZED (
  SELECT r.day, r.source, extract(dow FROM r.day)::integer AS dow, r.reserve_met AS met, r.reserve_unmet AS unmet
  FROM public.market_day_results r CROSS JOIN b
  WHERE r.day >= b.day - 90 AND r.day < b.day AND r.reserve_met + r.reserve_unmet > 0
), src AS (
  SELECT h.source, count(*) AS days, sum(h.met)::numeric / sum(h.met + h.unmet) AS share FROM hist h GROUP BY h.source
), src_dow AS (
  SELECT h.source, h.dow, count(*) AS days, sum(h.met)::numeric / sum(h.met + h.unmet) AS share FROM hist h GROUP BY h.source, h.dow
), usual AS (
  -- One usual share per source and weekday: the same-weekday share with 4+ days, else the source's own share with 4+ days.
  SELECT s.source, d.dow,
         CASE WHEN sd.days >= 4 THEN sd.share WHEN s.days >= 4 THEN s.share END AS share
  FROM src s CROSS JOIN generate_series(0, 6) AS d(dow)
  LEFT JOIN src_dow sd ON sd.source = s.source AND sd.dow = d.dow
), house AS (
  SELECT l.source,
         count(*) FILTER (WHERE l.code = 's')::integer AS met,
         count(*) FILTER (WHERE l.code = 'u')::integer AS unmet,
         count(*) FILTER (WHERE l.code = 'n')::integer AS no_reserve_sold,
         count(*) FILTER (WHERE l.code = 'o' AND NOT l.due)::integer AS upcoming,
         count(*) FILTER (WHERE l.code = 'q' AND NOT l.due)::integer AS upcoming_no_reserve,
         count(*) FILTER (WHERE l.code IN ('o', 'q') AND l.due)::integer AS awaiting,
         coalesce(sum(l.bid), 0) AS sold_usd,
         (SELECT u.share FROM usual u, b WHERE u.source = l.source AND u.dow = b.dow) AS share
  FROM lots l GROUP BY l.source
), today AS (
  SELECT coalesce(sum(met) FILTER (WHERE share IS NOT NULL), 0)::integer AS met,
         coalesce(sum(unmet) FILTER (WHERE share IS NOT NULL), 0)::integer AS unmet,
         coalesce(sum(met + unmet) FILTER (WHERE share IS NULL), 0)::integer AS unscored,
         coalesce(sum(no_reserve_sold), 0)::integer AS no_reserve_sold,
         coalesce(sum(upcoming), 0)::integer AS upcoming,
         coalesce(sum(upcoming_no_reserve), 0)::integer AS upcoming_no_reserve,
         coalesce(sum(awaiting), 0)::integer AS awaiting,
         coalesce(sum(sold_usd), 0) AS sold_usd,
         sum((met + unmet) * share) AS expected,
         sum((met + unmet) * share * (1 - share)) AS variance,
         -- Before anything closes, the usual share of today's own mix of houses.
         sum((met + unmet + upcoming + awaiting) * share) / nullif(sum(met + unmet + upcoming + awaiting) FILTER (WHERE share IS NOT NULL), 0) AS mix_share
  FROM house
), past AS (
  SELECT h.day, sum(h.met)::integer AS met, sum(h.unmet)::integer AS unmet,
         sum((h.met + h.unmet) * u.share) AS expected, sum((h.met + h.unmet) * u.share * (1 - u.share)) AS variance
  FROM hist h JOIN usual u ON u.source = h.source AND u.dow = h.dow AND u.share IS NOT NULL
  CROSS JOIN b WHERE h.day >= b.day - 30
  GROUP BY h.day
)
SELECT jsonb_build_object(
  'v', 1,
  'as_of', now(),
  'day', (SELECT day FROM b),
  'weekday', trim(to_char((SELECT day FROM b), 'Day')),
  'timezone', 'America/Los_Angeles',
  'houses', coalesce((SELECT jsonb_agg(jsonb_build_object(
      'source', h.source, 'label', public.market_venue_label(h.source), 'met', h.met, 'unmet', h.unmet,
      'no_reserve_sold', h.no_reserve_sold, 'open', h.upcoming + h.upcoming_no_reserve, 'awaiting', h.awaiting,
      'usual_share', round(h.share, 4)) ORDER BY h.met + h.unmet + h.no_reserve_sold + h.upcoming + h.upcoming_no_reserve + h.awaiting DESC, h.source)
    FROM house h), '[]'::jsonb),
  'met', t.met, 'unmet', t.unmet, 'unscored', t.unscored, 'no_reserve_sold', t.no_reserve_sold,
  'upcoming', t.upcoming, 'upcoming_no_reserve', t.upcoming_no_reserve, 'awaiting', t.awaiting,
  'sold_usd', t.sold_usd,
  'first_close', (SELECT min(ends) FROM lots), 'last_close', (SELECT max(ends) FROM lots),
  'usual_share', round(coalesce(t.expected / nullif(t.met + t.unmet, 0), t.mix_share), 4),
  'state', public.market_day_state(t.met, t.met + t.unmet, t.expected, t.variance),
  'lots', coalesce((SELECT jsonb_agg(jsonb_build_array(l.ends, l.code) ORDER BY l.ends) FROM lots l), '[]'::jsonb),
  'days', coalesce((
    SELECT jsonb_agg(jsonb_build_array(p.day, p.met, p.unmet,
             public.market_day_state(p.met, p.met + p.unmet, p.expected, p.variance)) ORDER BY p.day)
    FROM past p), '[]'::jsonb)
)
FROM today t
$fn$;
COMMENT ON FUNCTION public.market_day_read() IS
  'market-day-v2 public reader: today (Pacific) across every auction_events source. met / unmet (scored reserve lots), unscored (closed lots of a source with no usual share yet), no_reserve_sold, upcoming, upcoming_no_reserve, awaiting; houses[] one object per source with lots today (source, label, counts, its usual_share); each lot as [ends, code] (s reserve met, u did not sell, n sold at no reserve, o open, q open at no reserve); usual_share = expected share for today''s mix; state from market_day_state(); the last 30 days as [day, met, unmet, state]. Aggregates and public auction results only.';
REVOKE ALL ON FUNCTION public.market_day_read() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_day_read() TO anon, authenticated, service_role;

-- Backfill the baseline window in four 30-day folds (36 days of this scan with the vehicles join ran past 10 s on
-- 2026-12-23; 12 days ran inside it).
SELECT public.market_day_results_fold(30, 0);
SELECT public.market_day_results_fold(30, 30);
SELECT public.market_day_results_fold(30, 60);
SELECT public.market_day_results_fold(30, 90);

