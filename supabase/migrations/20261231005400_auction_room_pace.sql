-- auction_room_pace: how many bids and comments an open auction usually draws a minute, by the time left on its clock
-- and the hour of the day.
--
-- The live auction room compares what just happened with what is usual for the cars open now. The usual was a local file.
-- This keeps it in the database, by house, from the comment rows every house's lots land in (auction_comments).
--
-- The clock is the one that stood at that moment. A late bid extends a lot, so its final closing time is not known live.
-- Counted from the final time, the last two minutes hold no bids at all: every bid there had moved the end. A live row
-- carries the time left after it (hours_until_close), so the clock before an event is the one the event before it left.
--
-- Grain and keys
--   auction_room_pace_days: Pacific day x hour x auction_events.source x bin of time left. Key (day, hour, source, bin).
--   It holds lot-minutes open, bids and comments, so a rate is a sum over a sum and any window can be read back.
--   The hour is there because a car with days to go draws a bid at noon and none at night: by time left alone, 1 am
--   Pacific expected 8.7 bids in ten minutes and got 1.1 (held-out days 2026-12-08 to 22).
--   A lot is its listing address (normalize_listing_url_key), so a lot filed under two vehicles counts once. Parts lots
--   are in: nothing here asks what kind of thing was sold.
-- Reader
--   auction_room_usual: the 28 newest days added up, for every hour and bin, with the window they cover and when they
--   were counted. An hour with under 600 lot-minutes in a bin takes the bin's rate over all hours, and says so.
-- Writer
--   auction_room_pace_fold(p_days, p_seconds): counts the closed days of the last p_days that have no rows, newest first,
--   and stops starting days after p_seconds. A day is counted once.
-- What counts: an event that landed within two minutes of being posted. On 2026-12-30 one bid in ten and half of the
-- questions landed later than that, after a reconnect or a page read. A live reading cannot see those yet, so a usual that
-- held them would call every room quiet. Their time left is not believed either: it is measured to a later clock.
--   Job auction-room-pace, once a day: one new day each night, and the first nights fill the window.
-- Undo: supabase/sql/revert_20261231005400_auction_room_pace.sql. Contract: supabase/sql/test_auction_room_pace.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE public.auction_room_pace_days (
  day         date NOT NULL,
  hour        smallint NOT NULL CHECK (hour BETWEEN 0 AND 23),
  source      text NOT NULL,
  bin         smallint NOT NULL,
  lots        integer NOT NULL CHECK (lots >= 0),
  lot_minutes numeric NOT NULL CHECK (lot_minutes >= 0),
  bids        integer NOT NULL CHECK (bids >= 0),
  comments    integer NOT NULL CHECK (comments >= 0),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, hour, source, bin)
);
COMMENT ON TABLE public.auction_room_pace_days IS
  'Per Pacific day and hour, auction house and time left on the clock (auction_room_bins): how long lots were open there, and the bids and comments that landed. Folded from auction_comments and auction_events_canonical, public vehicles only, one lot per listing address. Writer: auction_room_pace_fold(). Read it through auction_room_usual.';
COMMENT ON COLUMN public.auction_room_pace_days.day IS 'Pacific calendar day the minutes and events fall in.';
COMMENT ON COLUMN public.auction_room_pace_days.hour IS 'Pacific hour of the day, 0 to 23.';
COMMENT ON COLUMN public.auction_room_pace_days.source IS 'auction_events.source of the lots.';
COMMENT ON COLUMN public.auction_room_pace_days.bin IS 'Time left, by auction_room_bins().';
COMMENT ON COLUMN public.auction_room_pace_days.lots IS 'Distinct listing addresses that spent time in this bin in this hour.';
COMMENT ON COLUMN public.auction_room_pace_days.lot_minutes IS 'Minutes those lots spent in this bin in this hour, added up, on the clock as it stood at each moment.';
COMMENT ON COLUMN public.auction_room_pace_days.bids IS 'Bids that landed within two minutes, posted while the lot was in this bin, by the clock before the bid.';
COMMENT ON COLUMN public.auction_room_pace_days.comments IS 'Comments, questions and seller answers that landed within two minutes, posted while the lot was in this bin. The sale line is neither.';
COMMENT ON COLUMN public.auction_room_pace_days.recorded_at IS 'When the day was counted.';
ALTER TABLE public.auction_room_pace_days ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.auction_room_pace_days FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.auction_room_pace_days TO anon, authenticated, service_role;
CREATE POLICY auction_room_pace_days_read ON public.auction_room_pace_days FOR SELECT TO anon, authenticated, service_role USING (true);

-- Minutes left: more than lo, up to and including hi. Bin 0 is the ten minutes after the clock ran out.
CREATE FUNCTION public.auction_room_bins()
RETURNS TABLE (bin smallint, lo double precision, hi double precision)
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog AS $fn$
  VALUES (0::smallint, -10::float8, 0::float8), (1::smallint, 0, 2), (2::smallint, 2, 5), (3::smallint, 5, 10), (4::smallint, 10, 30),
         (5::smallint, 30, 60), (6::smallint, 60, 180), (7::smallint, 180, 720), (8::smallint, 720, 1440), (9::smallint, 1440, 2880),
         (10::smallint, 2880, 4320), (11::smallint, 4320, 10080)
$fn$;
COMMENT ON FUNCTION public.auction_room_bins() IS 'The time-left bins of auction_room_pace_days, in minutes on the clock: more than lo, up to hi. Bin 0 is the ten minutes after it ran out.';

-- What each open lot did between two moments, by the time left on its clock. The count of a past day and the live reading
-- are the same statement, so "usual" and "now" cannot mean different things.
CREATE FUNCTION public.auction_room_lot_pace(p_from timestamptz, p_to timestamptz, p_back interval, p_late interval)
RETURNS TABLE (source text, lot text, vehicle_id uuid, source_url text, ends_at timestamptz, hour smallint, bin smallint,
               minutes double precision, bids integer, comments integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
SET plan_cache_mode = force_custom_plan
AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH lots AS MATERIALIZED (
    SELECT DISTINCT ON (k.lot) k.lot, e.source, e.vehicle_id, e.source_url, e.auction_end_date AS ends_at
    FROM public.auction_events_canonical e
    JOIN public.vehicles v ON v.id = e.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
    CROSS JOIN LATERAL (SELECT public.normalize_listing_url_key(e.source_url) AS lot) k
    WHERE e.auction_end_date > p_from - interval '10 minutes' AND e.auction_end_date < p_to + interval '7 days'
      AND e.duplicate_of IS NULL AND e.source IS NOT NULL AND k.lot IS NOT NULL
      AND e.outcome IS DISTINCT FROM 'cancelled' AND e.outcome IS DISTINCT FROM 'relisted'
    ORDER BY k.lot, e.auction_end_date DESC, e.vehicle_id
  ), said AS MATERIALIZED (
    -- One row per event, and only events that landed within two minutes, as a live reading sees them.
    SELECT DISTINCT ON (x.lot, x.native) x.lot, x.native, x.at, x.is_bid, x.is_talk, x.clock
    FROM (
      SELECT public.normalize_listing_url_key(c.source_url) AS lot,
             coalesce(c.bat_comment_id::text, c.source_comment_id, c.content_hash, c.id::text) AS native,
             c.posted_at AS at,
             c.comment_type = 'bid' AND c.bid_amount > 0 AS is_bid,
             c.comment_type IS DISTINCT FROM 'bid' AND c.comment_type IS DISTINCT FROM 'sold' AS is_talk,
             CASE WHEN c.hours_until_close > 0 THEN c.posted_at + round(c.hours_until_close * 3600)::float8 * interval '1 second' END AS clock
      FROM public.auction_comments c
      WHERE c.created_at >= p_from - p_back AND c.created_at < p_to + p_late
        AND c.posted_at >= p_from - p_back AND c.posted_at < p_to AND c.created_at < c.posted_at + interval '2 minutes'
    ) x
    ORDER BY x.lot, x.native, x.clock NULLS LAST
  ), step AS (
    SELECT s.lot, s.native, s.at, s.is_bid, s.is_talk,
           max(s.clock) OVER (PARTITION BY s.lot ORDER BY s.at, s.native) AS clock,
           lead(s.at) OVER (PARTITION BY s.lot ORDER BY s.at, s.native) AS next_at
    FROM said s
  ), opening AS (
    -- Before the first event in reach, the clock is the one that event left, or the lot's own end when nothing was said.
    SELECT l.lot, f.at AS first_at, coalesce(f.clock, l.ends_at) AS clock
    FROM lots l
    LEFT JOIN (SELECT t.lot, min(t.at) AS at, min(t.clock) AS clock FROM step t GROUP BY t.lot) f ON f.lot = l.lot
  ), stretch AS (
    SELECT o.lot, p_from AS s, least(coalesce(o.first_at, p_to), p_to) AS e, o.clock FROM opening o
    UNION ALL
    SELECT t.lot, greatest(t.at, p_from), least(coalesce(t.next_at, p_to), p_to), coalesce(t.clock, o.clock)
    FROM step t JOIN opening o ON o.lot = t.lot
  ), piece AS (
    SELECT g.lot, g.clock, greatest(g.s, h.t) AS s, least(g.e, h.t + interval '1 hour') AS e, extract(hour FROM h.t AT TIME ZONE 'America/Los_Angeles')::smallint AS hour
    FROM stretch g
    JOIN generate_series(date_trunc('hour', p_from), p_to, interval '1 hour') h(t) ON h.t < g.e AND h.t + interval '1 hour' > g.s
    WHERE g.e > g.s
  ), part AS (
    SELECT g.lot, g.hour, b.bin,
           least(b.hi, extract(epoch FROM g.clock - g.s)::float8 / 60) - greatest(b.lo, extract(epoch FROM g.clock - g.e)::float8 / 60) AS minutes,
           0 AS bids, 0 AS comments
    FROM piece g
    JOIN public.auction_room_bins() b
      ON extract(epoch FROM g.clock - g.s)::float8 / 60 > b.lo AND extract(epoch FROM g.clock - g.e)::float8 / 60 < b.hi
    UNION ALL
    SELECT h.lot, extract(hour FROM h.at AT TIME ZONE 'America/Los_Angeles')::smallint, b.bin, 0, h.is_bid::int, h.is_talk::int
    FROM (
      SELECT t.lot, t.at, t.is_bid, t.is_talk,
             extract(epoch FROM coalesce(lag(t.clock) OVER (PARTITION BY t.lot ORDER BY t.at, t.native), o.clock) - t.at)::float8 / 60 AS m
      FROM step t JOIN opening o ON o.lot = t.lot
    ) h
    JOIN public.auction_room_bins() b ON h.m > b.lo AND h.m <= b.hi
    WHERE h.at >= p_from AND (h.is_bid OR h.is_talk)
  )
  SELECT l.source, l.lot, l.vehicle_id, l.source_url, l.ends_at, p.hour, p.bin, sum(p.minutes), sum(p.bids)::integer, sum(p.comments)::integer
  FROM part p JOIN lots l ON l.lot = p.lot
  GROUP BY l.source, l.lot, l.vehicle_id, l.source_url, l.ends_at, p.hour, p.bin;
END
$fn$;
COMMENT ON FUNCTION public.auction_room_lot_pace(timestamptz, timestamptz, interval, interval) IS
  'Internal to the auction room: per listing address, Pacific hour and time-left bin, the minutes a public lot spent there between p_from and p_to and the bids and comments posted. The clock is the one that stood before each event. An event counts when it landed within two minutes of being posted. p_back: how far before p_from to look for the event that set the clock. p_late: how long after p_to an event may still have landed. Readers: auction_room_pace_fold, auction_room_read.';
REVOKE ALL ON FUNCTION public.auction_room_lot_pace(timestamptz, timestamptz, interval, interval) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auction_room_lot_pace(timestamptz, timestamptz, interval, interval) TO service_role;

CREATE FUNCTION public.auction_room_pace_fold(p_days integer DEFAULT 28, p_seconds integer DEFAULT 40)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_began timestamptz := clock_timestamp();
  v_today date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
  v_day date;
  v_rows integer;
  v_total integer := 0;
BEGIN
  FOR v_day IN
    SELECT d::date FROM generate_series(v_today - 1, v_today - least(greatest(coalesce(p_days, 28), 1), 90), interval '-1 day') d
    WHERE NOT EXISTS (SELECT 1 FROM public.auction_room_pace_days t WHERE t.day = d::date)
    ORDER BY d DESC
  LOOP
    EXIT WHEN clock_timestamp() > v_began + make_interval(secs => least(greatest(coalesce(p_seconds, 40), 1), 100));
    -- Only a house whose bids land as comment rows has a pace. The others get no row, never a zero.
    INSERT INTO public.auction_room_pace_days (day, hour, source, bin, lots, lot_minutes, bids, comments)
    SELECT v_day, s.hour, s.source, s.bin, s.lots, s.minutes, s.bids, s.comments
    FROM (
      SELECT p.source, p.hour, p.bin, count(DISTINCT p.lot)::integer AS lots, round(sum(p.minutes)::numeric, 1) AS minutes,
             sum(p.bids)::integer AS bids, sum(p.comments)::integer AS comments,
             sum(sum(p.bids)) OVER (PARTITION BY p.source) AS house_bids
      FROM public.auction_room_lot_pace(v_day::timestamp AT TIME ZONE 'America/Los_Angeles',
                                        (v_day + 1)::timestamp AT TIME ZONE 'America/Los_Angeles', interval '1 day', interval '2 minutes') p
      GROUP BY p.source, p.hour, p.bin
    ) s
    WHERE s.house_bids > 0
    ON CONFLICT (day, hour, source, bin) DO NOTHING;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    v_total := v_total + v_rows;
  END LOOP;
  RETURN v_total;
END
$fn$;
COMMENT ON FUNCTION public.auction_room_pace_fold(integer, integer) IS
  'Counts the Pacific days of the last p_days that auction_room_pace_days does not hold yet, newest first. Starts no day after p_seconds. Returns rows written.';
REVOKE ALL ON FUNCTION public.auction_room_pace_fold(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auction_room_pace_fold(integer, integer) TO service_role;

CREATE VIEW public.auction_room_usual WITH (security_invoker = true) AS
WITH cell AS (
  SELECT d.source, d.hour, d.bin, sum(d.lot_minutes) AS lot_minutes, sum(d.bids) AS bids, sum(d.comments) AS comments
  FROM public.auction_room_pace_days d
  WHERE d.day > (SELECT max(x.day) FROM public.auction_room_pace_days x) - 28
  GROUP BY d.source, d.hour, d.bin
), whole AS (
  SELECT c.source, c.bin, sum(c.lot_minutes) AS lot_minutes, sum(c.bids) AS bids, sum(c.comments) AS comments FROM cell c GROUP BY c.source, c.bin
), span AS (
  SELECT d.source, count(DISTINCT d.day) AS days, min(d.day) AS from_day, max(d.day) AS to_day, max(d.recorded_at) AS recorded_at
  FROM public.auction_room_pace_days d
  WHERE d.day > (SELECT max(x.day) FROM public.auction_room_pace_days x) - 28
  GROUP BY d.source
)
SELECT w.source, h.hour::smallint AS hour, w.bin, b.lo AS minutes_left_over, b.hi AS minutes_left_to,
       CASE WHEN c.lot_minutes >= 600 THEN c.bids / c.lot_minutes ELSE w.bids / nullif(w.lot_minutes, 0) END AS bids_a_minute,
       CASE WHEN c.lot_minutes >= 600 THEN c.comments / c.lot_minutes ELSE w.comments / nullif(w.lot_minutes, 0) END AS comments_a_minute,
       coalesce(c.lot_minutes >= 600, false) AS by_hour, coalesce(c.lot_minutes, 0) AS lot_minutes, coalesce(c.bids, 0) AS bids, coalesce(c.comments, 0) AS comments,
       s.days, s.from_day, s.to_day, s.recorded_at
FROM whole w
CROSS JOIN generate_series(0, 23) AS h(hour)
JOIN span s ON s.source = w.source
JOIN public.auction_room_bins() b ON b.bin = w.bin
LEFT JOIN cell c ON c.source = w.source AND c.bin = w.bin AND c.hour = h.hour;
COMMENT ON VIEW public.auction_room_usual IS
  'The usual bids and comments of one open lot in one minute, as they land live (within two minutes of being posted), by house, Pacific hour and time left on the clock, over the 28 newest counted days (from_day to to_day, counted at recorded_at). by_hour = false: that hour had under 600 lot-minutes there, so the rate is the bin''s over all hours. A house without rows has no usual: show its events, never a comparison.';
REVOKE ALL ON public.auction_room_usual FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.auction_room_usual TO anon, authenticated, service_role;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT 'auction_room_pace_days', NULL, 'auction_room_pace_fold', 'Bids, comments and lot-minutes per Pacific day, auction house and time left on the clock.', true,
       'auction_room_pace_fold(p_days, p_seconds), job auction-room-pace.'
WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry r WHERE r.table_name = 'auction_room_pace_days');

SELECT cron.schedule('auction-room-pace', '34 11 * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '110s'; SET lock_timeout = '3s'; SELECT public.auction_room_pace_fold(28, 40);$cmd$);
SELECT public.job_registry_register('auction-room-pace', 'market',
  'Keeps auction_room_usual current: counts each closed day''s bids and comments by the time left on every open lot''s clock.',
  110000, 1, 0.34, interval '7 days', 0.02,
  'One new day a night. It starts no day after 40 s, so the first run fills as much of the 28-day window as fits and the next nights finish it. A day of 187 closing lots took 0.7 s on a local copy, 2026-12-30.',
  'migration 20261231005400_auction_room_pace', false, 3, 'supabase/migrations/20261231005400_auction_room_pace.sql');
COMMIT;
