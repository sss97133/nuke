-- market-day-v1: is today a good or a bad day for the market, and how is it moving.
--
-- Owner, 2026-12-23: "the homepage right now is supposed to be telling a user if its a good or bad day for the
-- market. simple as that are we red or green thats step one. the next is to be able to watch as the day goes by."
--
-- The measure: of the auctions that closed today with a reserve, how many met it.
--   A no-reserve lot always sells, so it says nothing about the day; it is counted and shown, never scored.
--   Measured 2026-12-23 on Bring a Trailer, 2026-11-29 .. 2026-12-22 (24 days): 31-46% of a day's closed lots were
--   no reserve; reserves met ran 47-85% a day, about 59% overall; 2026-12-22 was 97 of 154.
-- Grain and keys
--   market_day_results: one row per Pacific calendar day x auction house (auction_events.source). It is the count of
--   lots that CLOSED on that day. market_source_days is a different thing: a daily snapshot of cumulative totals.
--   Key (day, source). A fold of auction_events rows (read through auction_events_canonical, duplicate_of is null),
--   each of which carries vehicle_id; reserve status is vehicles.reserve_status of that vehicle.
-- Writer
--   market_day_results_fold(p_days, p_skip): upserts closed Pacific days [today - p_skip - p_days, today - p_skip).
--   A late result changes its day's row on the next run. Job market-day-results-fold, hourly, last 3 days.
-- Reader
--   market_day_read(): today's lots straight from auction_events (about 200 rows by the end-date index), the usual
--   share for this weekday over the 90 closed days before today, the verdict, and the last 30 days.
-- Verdict rule (in SQL, not in the page): market_day_state()
--   reserves met today against the usual share for the same weekday (weekends close fewer, different lots; pooled
--   when a weekday has under 4 days of history). Outside two standard errors of a day with that many reserve lots
--   is up or down; inside it the day is up_slight or down_slight by side, so the colour always answers red or green
--   and the strength says whether the day is outside ordinary wobble; under 20 closed reserve lots is early.
-- Houses: Bring a Trailer only. Its results land within minutes (bat-live-pull, 300 s grace). Cars & Bids rows were
--   still 'live' a day after closing (11 of 19 lots of 2026-12-22, read 2026-12-23), so it cannot score a live day
--   yet; the table is keyed by source so a house joins when its results settle the same day.

SET statement_timeout = '120s';
SET lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.market_day_results (
  day date NOT NULL,
  source text NOT NULL,
  reserve_met integer NOT NULL CHECK (reserve_met >= 0),
  reserve_unmet integer NOT NULL CHECK (reserve_unmet >= 0),
  no_reserve_sold integer NOT NULL CHECK (no_reserve_sold >= 0),
  sold_usd numeric NOT NULL DEFAULT 0 CHECK (sold_usd >= 0),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, source)
);
COMMENT ON TABLE public.market_day_results IS
  'market-day-v1: per Pacific day and auction house, the lots that closed that day: reserve met, reserve not met, sold at no reserve. Folded from auction_events_canonical (duplicate_of is null) and vehicles.reserve_status. Writer: market_day_results_fold(). Reader: market_day_read(). Not a cumulative snapshot (that is market_source_days).';
COMMENT ON COLUMN public.market_day_results.day IS 'Pacific calendar day of auction_end_date.';
COMMENT ON COLUMN public.market_day_results.source IS 'auction_events.source. bat today.';
COMMENT ON COLUMN public.market_day_results.reserve_met IS 'Closed lots with outcome sold whose vehicle is not marked no_reserve.';
COMMENT ON COLUMN public.market_day_results.reserve_unmet IS 'Closed lots with outcome reserve_not_met.';
COMMENT ON COLUMN public.market_day_results.no_reserve_sold IS 'Closed lots with outcome sold whose vehicle is marked no_reserve. Counted, never scored.';
COMMENT ON COLUMN public.market_day_results.sold_usd IS 'Sum of winning_bid over all sold lots, as recorded (USD on bat).';
COMMENT ON COLUMN public.market_day_results.recorded_at IS 'When this row was last folded.';

ALTER TABLE public.market_day_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.market_day_results FROM PUBLIC, anon, authenticated;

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
         count(*) FILTER (WHERE a.outcome = 'reserve_not_met'),
         count(*) FILTER (WHERE a.outcome = 'sold' AND v.reserve_status = 'no_reserve'),
         coalesce(sum(a.winning_bid) FILTER (WHERE a.outcome = 'sold'), 0),
         now()
  FROM public.auction_events_canonical a
  LEFT JOIN public.vehicles v ON v.id = a.vehicle_id
  WHERE a.source = 'bat'
    AND a.outcome IN ('sold', 'reserve_not_met')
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
  'market-day-v1: re-folds p_days closed Pacific days ending p_skip days before today (bat) into market_day_results. Returns rows written or changed. At most 60 days a call.';
REVOKE ALL ON FUNCTION public.market_day_results_fold(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_day_results_fold(integer, integer) TO service_role;

-- One day's verdict from its reserve lots and the usual share. The page never decides the colour.
CREATE OR REPLACE FUNCTION public.market_day_state(p_met integer, p_closed integer, p_usual numeric)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, public
AS $fn$
  SELECT CASE
    WHEN p_usual IS NULL OR p_usual <= 0 OR p_usual >= 1 THEN 'unknown'
    WHEN coalesce(p_closed, 0) < 20 THEN 'early'
    WHEN p_met::numeric / p_closed > p_usual + 2 * sqrt(p_usual * (1 - p_usual) / p_closed) THEN 'up'
    WHEN p_met::numeric / p_closed < p_usual - 2 * sqrt(p_usual * (1 - p_usual) / p_closed) THEN 'down'
    WHEN p_met::numeric / p_closed > p_usual THEN 'up_slight'
    WHEN p_met::numeric / p_closed < p_usual THEN 'down_slight'
    ELSE 'normal' END
$fn$;
COMMENT ON FUNCTION public.market_day_state(integer, integer, numeric) IS
  'market-day-v1 verdict: up or down when the share of p_closed reserve lots that met reserve is more than two standard errors from the usual share; up_slight or down_slight inside that band, by side; normal when equal; early under 20 closed reserve lots.';

CREATE OR REPLACE FUNCTION public.market_day_read()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
SET statement_timeout = '8s'
AS $fn$
WITH b AS MATERIALIZED (
  SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date AS day,
         (now() AT TIME ZONE 'America/Los_Angeles')::date::timestamp AT TIME ZONE 'America/Los_Angeles' AS starts
), lots AS MATERIALIZED (
  -- s: sold, reserve met. u: reserve not met. n: sold at no reserve. o: still open. q: still open at no reserve.
  SELECT a.auction_end_date AS ends,
         CASE WHEN a.outcome = 'reserve_not_met' THEN 'u'
              WHEN a.outcome = 'sold' AND v.reserve_status = 'no_reserve' THEN 'n'
              WHEN a.outcome = 'sold' THEN 's'
              WHEN v.reserve_status = 'no_reserve' THEN 'q'
              ELSE 'o' END AS code,
         a.auction_end_date <= now() AS due,
         CASE WHEN a.outcome = 'sold' THEN a.winning_bid END AS bid
  FROM public.auction_events_canonical a
  LEFT JOIN public.vehicles v ON v.id = a.vehicle_id
  CROSS JOIN b
  WHERE a.source = 'bat'
    AND a.duplicate_of IS NULL
    AND a.outcome IN ('sold', 'reserve_not_met', 'live', 'pending')
    AND a.auction_end_date >= b.starts AND a.auction_end_date < b.starts + interval '1 day'
), today AS (
  SELECT count(*) FILTER (WHERE code = 's')::integer AS met,
         count(*) FILTER (WHERE code = 'u')::integer AS unmet,
         count(*) FILTER (WHERE code = 'n')::integer AS no_reserve_sold,
         count(*) FILTER (WHERE code = 'o' AND NOT due)::integer AS upcoming,
         count(*) FILTER (WHERE code = 'q' AND NOT due)::integer AS upcoming_no_reserve,
         count(*) FILTER (WHERE code IN ('o', 'q') AND due)::integer AS awaiting,
         coalesce(sum(bid), 0) AS sold_usd,
         min(ends) AS first_close, max(ends) AS last_close
  FROM lots
), hist AS MATERIALIZED (
  SELECT r.day, extract(dow FROM r.day)::integer AS dow,
         sum(r.reserve_met)::integer AS met, sum(r.reserve_unmet)::integer AS unmet, sum(r.no_reserve_sold)::integer AS nr
  FROM public.market_day_results r CROSS JOIN b
  WHERE r.source = 'bat' AND r.day >= b.day - 90 AND r.day < b.day
  GROUP BY r.day
), pooled AS (
  SELECT CASE WHEN sum(met + unmet) > 0 THEN sum(met)::numeric / sum(met + unmet) END AS share FROM hist
), by_dow AS (
  SELECT h.dow,
         CASE WHEN count(*) >= 4 AND sum(h.met + h.unmet) > 0 THEN sum(h.met)::numeric / sum(h.met + h.unmet)
              ELSE (SELECT share FROM pooled) END AS share,
         count(*)::integer AS days
  FROM hist h GROUP BY h.dow
), usual AS (
  SELECT coalesce((SELECT d.share FROM by_dow d, b WHERE d.dow = extract(dow FROM b.day)::integer), (SELECT share FROM pooled)) AS share,
         coalesce((SELECT d.days FROM by_dow d, b WHERE d.dow = extract(dow FROM b.day)::integer), 0) AS days
)
SELECT jsonb_build_object(
  'v', 1,
  'as_of', now(),
  'day', (SELECT day FROM b),
  'weekday', trim(to_char((SELECT day FROM b), 'Day')),
  'timezone', 'America/Los_Angeles',
  'houses', jsonb_build_array('Bring a Trailer'),
  'met', t.met, 'unmet', t.unmet, 'no_reserve_sold', t.no_reserve_sold,
  'upcoming', t.upcoming, 'upcoming_no_reserve', t.upcoming_no_reserve, 'awaiting', t.awaiting,
  'sold_usd', t.sold_usd,
  'first_close', t.first_close, 'last_close', t.last_close,
  'usual_share', round(u.share, 4), 'usual_days', u.days,
  'state', public.market_day_state(t.met, t.met + t.unmet, u.share),
  'lots', coalesce((SELECT jsonb_agg(jsonb_build_array(l.ends, l.code) ORDER BY l.ends) FROM lots l), '[]'::jsonb),
  'days', coalesce((
    SELECT jsonb_agg(jsonb_build_array(h.day, h.met, h.unmet,
             public.market_day_state(h.met, h.met + h.unmet, d.share)) ORDER BY h.day)
    FROM hist h JOIN by_dow d ON d.dow = h.dow CROSS JOIN b WHERE h.day >= b.day - 30), '[]'::jsonb)
)
FROM today t CROSS JOIN usual u
$fn$;
COMMENT ON FUNCTION public.market_day_read() IS
  'market-day-v1 public reader: today (Pacific) on Bring a Trailer. met / unmet (reserve lots), no_reserve_sold, upcoming, upcoming_no_reserve, awaiting; each lot as [ends, code] (s reserve met, u not met, n sold at no reserve, o open, q open at no reserve); usual_share for this weekday over the 90 closed days before today; state from market_day_state(); the last 30 days as [day, met, unmet, state]. Aggregates and public auction results only.';
REVOKE ALL ON FUNCTION public.market_day_read() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_day_read() TO anon, authenticated, service_role;

-- Backfill the baseline window in four 30-day folds (36 days of this scan with the vehicles join ran past 10 s on
-- 2026-12-23; 12 days ran inside it).
SELECT public.market_day_results_fold(30, 0);
SELECT public.market_day_results_fold(30, 30);
SELECT public.market_day_results_fold(30, 60);
SELECT public.market_day_results_fold(30, 90);

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('market-day-results-fold', '9 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.market_day_results_fold(3, 0);$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('market-day-results-fold', 'skylar',
  'Keeps market_day_results current: re-folds the last 3 closed Pacific days of Bring a Trailer results so the homepage verdict (market_day_read) has its usual share and a late result corrects its day.',
  30000, 2, 0.34, interval '6 hours', 0.01,
  'market-day-v1: hourly; one end-date index scan over 3 days (about 700 rows) with a vehicles primary-key lookup each and an upsert of at most 3 rows; the 12-day version of the same read ran inside the 10 s role timeout on 2026-12-23, so 30 s is wide headroom.',
  'migration 20261223234500_market_day_read', false, 3,
  'supabase/migrations/20261223234500_market_day_read.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'market-day-results-fold');
