-- market-day-v1: is today a good or a bad day for the market, and how is it moving.
--
-- Owner, 2026-12-23: "the homepage right now is supposed to be telling a user if its a good or bad day for the
-- market. simple as that are we red or green thats step one. the next is to be able to watch as the day goes by."
--
-- Grain and keys
--   market_day_results: one row per Pacific calendar day x auction house. Counts of lots that closed that day in
--   public.auction_events (read through auction_events_canonical, duplicates excluded): sold, reserve not met.
--   Key (day, source). No vehicle key: it is a fold of auction_events rows, each of which carries vehicle_id.
-- Writer
--   market_day_results_fold(p_days): upserts the last p_days closed Pacific days. A late result changes its day's
--   row on the next run. Job market-day-results-fold, hourly.
-- Reader
--   market_day_read(): today's lots straight from auction_events (about 200 rows by the end-date index), the usual
--   sold share over the 90 closed days before today, the verdict, and the last 30 days.
-- Verdict rule (in SQL, not in the page)
--   sold share today against the usual share. Outside two standard errors of a day with that many closed lots is
--   up or down; inside it the day is up_slight or down_slight by side (the colour always answers red or green,
--   the strength says whether the day is outside ordinary wobble); under 20 closed lots is early. Measured 2026-12-23 over 118 days of both houses:
--   mean 75.0%, day-to-day sd 5.3 points, counting noise 4.0 points, 13 days outside the band.
-- Houses: the two whose unsold lots are recorded (bat, cars_and_bids). Mecum rows carry no reserve-not-met outcome.

SET statement_timeout = '120s';
SET lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.market_day_results (
  day date NOT NULL,
  source text NOT NULL,
  sold integer NOT NULL CHECK (sold >= 0),
  unsold integer NOT NULL CHECK (unsold >= 0),
  sold_usd numeric NOT NULL DEFAULT 0 CHECK (sold_usd >= 0),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, source)
);
COMMENT ON TABLE public.market_day_results IS
  'market-day-v1: per Pacific day and auction house, lots that closed sold and reserve-not-met, folded from auction_events_canonical (duplicate_of is null). Writer: market_day_results_fold(). Reader: market_day_read().';
COMMENT ON COLUMN public.market_day_results.day IS 'Pacific calendar day of auction_end_date.';
COMMENT ON COLUMN public.market_day_results.source IS 'auction_events.source: bat or cars_and_bids.';
COMMENT ON COLUMN public.market_day_results.sold IS 'Closed lots with outcome sold.';
COMMENT ON COLUMN public.market_day_results.unsold IS 'Closed lots with outcome reserve_not_met.';
COMMENT ON COLUMN public.market_day_results.sold_usd IS 'Sum of winning_bid over sold lots, as recorded (BaT and Cars & Bids run in USD).';
COMMENT ON COLUMN public.market_day_results.recorded_at IS 'When this row was last folded.';

ALTER TABLE public.market_day_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.market_day_results FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.market_day_results_fold(p_days integer DEFAULT 3)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_today date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
  v_from date := v_today - least(greatest(coalesce(p_days, 3), 1), 400);
  v_rows integer;
BEGIN
  INSERT INTO public.market_day_results AS t (day, source, sold, unsold, sold_usd, recorded_at)
  SELECT (a.auction_end_date AT TIME ZONE 'America/Los_Angeles')::date,
         a.source,
         count(*) FILTER (WHERE a.outcome = 'sold'),
         count(*) FILTER (WHERE a.outcome = 'reserve_not_met'),
         coalesce(sum(a.winning_bid) FILTER (WHERE a.outcome = 'sold'), 0),
         now()
  FROM public.auction_events_canonical a
  WHERE a.source IN ('bat', 'cars_and_bids')
    AND a.outcome IN ('sold', 'reserve_not_met')
    AND a.duplicate_of IS NULL
    AND a.auction_end_date >= v_from::timestamp AT TIME ZONE 'America/Los_Angeles'
    AND a.auction_end_date <  v_today::timestamp AT TIME ZONE 'America/Los_Angeles'
  GROUP BY 1, 2
  ON CONFLICT (day, source) DO UPDATE
    SET sold = excluded.sold, unsold = excluded.unsold, sold_usd = excluded.sold_usd, recorded_at = excluded.recorded_at
    WHERE (t.sold, t.unsold, t.sold_usd) IS DISTINCT FROM (excluded.sold, excluded.unsold, excluded.sold_usd);
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END
$fn$;
COMMENT ON FUNCTION public.market_day_results_fold(integer) IS
  'market-day-v1: re-folds the last p_days closed Pacific days of bat and cars_and_bids results into market_day_results. Returns rows written or changed.';
REVOKE ALL ON FUNCTION public.market_day_results_fold(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_day_results_fold(integer) TO service_role;

-- One day's verdict from its counts and the usual share. The page never decides the colour.
CREATE OR REPLACE FUNCTION public.market_day_state(p_sold integer, p_closed integer, p_usual numeric)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, public
AS $fn$
  SELECT CASE
    WHEN p_usual IS NULL OR p_usual <= 0 OR p_usual >= 1 THEN 'unknown'
    WHEN coalesce(p_closed, 0) < 20 THEN 'early'
    WHEN p_sold::numeric / p_closed > p_usual + 2 * sqrt(p_usual * (1 - p_usual) / p_closed) THEN 'up'
    WHEN p_sold::numeric / p_closed < p_usual - 2 * sqrt(p_usual * (1 - p_usual) / p_closed) THEN 'down'
    WHEN p_sold::numeric / p_closed > p_usual THEN 'up_slight'
    WHEN p_sold::numeric / p_closed < p_usual THEN 'down_slight'
    ELSE 'normal' END
$fn$;
COMMENT ON FUNCTION public.market_day_state(integer, integer, numeric) IS
  'market-day-v1 verdict: up or down when the sold share of p_closed lots is more than two standard errors from the usual share; up_slight or down_slight inside that band, by side; normal when equal; early under 20 closed lots.';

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
  SELECT a.auction_end_date AS ends, a.outcome,
         CASE WHEN a.outcome = 'sold' THEN a.winning_bid END AS bid
  FROM public.auction_events_canonical a CROSS JOIN b
  WHERE a.source IN ('bat', 'cars_and_bids')
    AND a.duplicate_of IS NULL
    AND a.outcome IN ('sold', 'reserve_not_met', 'live', 'pending')
    AND a.auction_end_date >= b.starts AND a.auction_end_date < b.starts + interval '1 day'
), today AS (
  SELECT count(*) FILTER (WHERE outcome = 'sold')::integer AS sold,
         count(*) FILTER (WHERE outcome = 'reserve_not_met')::integer AS unsold,
         count(*) FILTER (WHERE outcome IN ('live', 'pending') AND ends > now())::integer AS upcoming,
         count(*) FILTER (WHERE outcome IN ('live', 'pending') AND ends <= now())::integer AS awaiting,
         coalesce(sum(bid) FILTER (WHERE outcome = 'sold'), 0) AS sold_usd,
         min(ends) AS first_close, max(ends) AS last_close
  FROM lots
), hist AS MATERIALIZED (
  SELECT r.day, sum(r.sold)::integer AS sold, sum(r.unsold)::integer AS unsold
  FROM public.market_day_results r CROSS JOIN b
  WHERE r.day >= b.day - 90 AND r.day < b.day
  GROUP BY r.day
), usual AS (
  SELECT CASE WHEN sum(sold + unsold) > 0 THEN sum(sold)::numeric / sum(sold + unsold) END AS share,
         count(*)::integer AS days, coalesce(sum(sold + unsold), 0)::integer AS lots
  FROM hist
)
SELECT jsonb_build_object(
  'v', 1,
  'as_of', now(),
  'day', (SELECT day FROM b),
  'timezone', 'America/Los_Angeles',
  'houses', jsonb_build_array('Bring a Trailer', 'Cars & Bids'),
  'sold', t.sold, 'unsold', t.unsold, 'upcoming', t.upcoming, 'awaiting', t.awaiting,
  'sold_usd', t.sold_usd,
  'first_close', t.first_close, 'last_close', t.last_close,
  'usual_share', round(u.share, 4), 'usual_days', u.days, 'usual_lots', u.lots,
  'state', public.market_day_state(t.sold, t.sold + t.unsold, u.share),
  'lots', coalesce((
    SELECT jsonb_agg(jsonb_build_array(l.ends,
             CASE l.outcome WHEN 'sold' THEN 's' WHEN 'reserve_not_met' THEN 'u' ELSE 'o' END) ORDER BY l.ends)
    FROM lots l), '[]'::jsonb),
  'days', coalesce((
    SELECT jsonb_agg(jsonb_build_array(h.day, h.sold, h.unsold,
             public.market_day_state(h.sold, h.sold + h.unsold, u.share)) ORDER BY h.day)
    FROM hist h CROSS JOIN b WHERE h.day >= b.day - 30), '[]'::jsonb)
)
FROM today t CROSS JOIN usual u
$fn$;
COMMENT ON FUNCTION public.market_day_read() IS
  'market-day-v1 public reader: today (Pacific) on Bring a Trailer and Cars & Bids. sold / unsold / upcoming / awaiting counts, each lot as [ends, s|u|o] (sold, unsold, open), the usual sold share over the 90 closed days before today, state (up, up_slight, down_slight, down, normal, early, unknown) from market_day_state(), and the last 30 days as [day, sold, unsold, state]. Aggregates and public auction results only.';
REVOKE ALL ON FUNCTION public.market_day_read() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_day_read() TO anon, authenticated, service_role;

-- Backfill the baseline window once (about 120 days, one indexed scan, measured 4.3 s on 2026-12-23).
SELECT public.market_day_results_fold(120);

SELECT public.job_registry_register('market-day-results-fold', 'skylar',
  'Keeps market_day_results current: re-folds the last 3 closed Pacific days of Bring a Trailer and Cars & Bids results so the homepage verdict (market_day_read) has its usual sold share and a late result corrects its day.',
  30000, 2, 0.34, interval '6 hours', 0.01,
  'market-day-v1: hourly; one end-date index scan over 3 days (about 700 rows) and an upsert of at most 6 rows; the 120-day version of the same scan measured 4.3 s on 2026-12-23, so 30 s is wide headroom.',
  'migration 20261223234500_market_day_read', false, 3,
  'supabase/migrations/20261223234500_market_day_read.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'market-day-results-fold');

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('market-day-results-fold', '9 * * * *',
      $cmd$SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.market_day_results_fold(3);$cmd$);
  END IF;
END
$cron$;
