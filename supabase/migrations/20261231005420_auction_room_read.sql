-- auction_room_read: is the room loud or quiet right now, for the cars that are open.
--
-- The last ten minutes of bids and comments, and what auction_room_usual says the same open lots draw in ten minutes at
-- this hour and the time left on their clocks: for the room, and for each lot. Late in an afternoon with forty cars closing, eighty
-- bids can be quiet. The reserve result of the day comes from market_day_read, which already has its own usual share.
--
-- One method: auction_room_lot_pace counts the past days and this window, by the same clock, and both count only events
-- that landed within two minutes of being posted.
-- The verdict is made here, never by the page (as market_day_state does for the day):
--   auction_room_state: a ten-minute count varies about 1.4 times as much as pure chance would (variance twice the
--   usual count, measured on 2,143 held-out windows, 2026-12-08 to 22). quiet and loud are more than two such steps from
--   usual, quieter and busier more than one, thin is a usual under five bids, where no count can tell.
--   silent: nothing at all landed for so long that eight events were due. That is a stopped feed, not a quiet room.
-- A house whose bids do not land one by one has no usual, so its lots are not in the comparison (auction_room_events
-- shows them).
-- Undo: supabase/sql/revert_20261231005420_auction_room_read.sql. Contract: supabase/sql/test_auction_room_read.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE FUNCTION public.auction_room_state(p_bids numeric, p_usual numeric)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog AS $fn$
  SELECT CASE
    WHEN p_usual IS NULL OR p_bids IS NULL THEN 'unknown'
    WHEN p_usual < 5 THEN 'thin'
    WHEN p_bids > p_usual + 2 * sqrt(2 * p_usual) THEN 'loud'
    WHEN p_bids < p_usual - 2 * sqrt(2 * p_usual) THEN 'quiet'
    WHEN p_bids > p_usual + sqrt(2 * p_usual) THEN 'busier'
    WHEN p_bids < p_usual - sqrt(2 * p_usual) THEN 'quieter'
    ELSE 'usual' END
$fn$;
COMMENT ON FUNCTION public.auction_room_state(numeric, numeric) IS
  'Bids of ten minutes against the usual count for the same open lots: loud or quiet beyond two steps of sqrt(2 x usual), busier or quieter beyond one, usual inside it, thin when fewer than five are usual, unknown without a usual.';
REVOKE ALL ON FUNCTION public.auction_room_state(numeric, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.auction_room_state(numeric, numeric) TO anon, authenticated, service_role;

CREATE FUNCTION public.auction_room_read()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_now timestamptz := statement_timestamp();
  v_from timestamptz := v_now - interval '10 minutes';
  v_out jsonb;
BEGIN
  WITH usual AS MATERIALIZED (
    SELECT u.source, u.hour, u.bin, u.bids_a_minute, u.comments_a_minute, u.from_day, u.to_day, u.recorded_at FROM public.auction_room_usual u
  ), lots AS MATERIALIZED (
    SELECT p.source, p.lot, p.vehicle_id, p.source_url, p.ends_at, sum(p.bids)::integer AS bids, sum(p.comments)::integer AS comments,
           sum(p.minutes * u.bids_a_minute)::numeric AS usual_bids, sum(p.minutes * u.comments_a_minute)::numeric AS usual_comments
    FROM public.auction_room_lot_pace(v_from, v_now, interval '1 hour', interval '0') p
    JOIN usual u ON u.source = p.source AND u.hour = p.hour AND u.bin = p.bin
    GROUP BY p.source, p.lot, p.vehicle_id, p.source_url, p.ends_at
  ), room AS (
    SELECT sum(l.bids)::integer AS bids, sum(l.comments)::integer AS comments, sum(l.usual_bids) AS usual_bids, sum(l.usual_comments) AS usual_comments,
           count(*) FILTER (WHERE l.ends_at > v_now) AS open_lots, count(*) FILTER (WHERE l.ends_at > v_now AND l.ends_at <= v_now + interval '1 hour') AS closing
    FROM lots l
  ), feed AS (
    SELECT max(f.created_at) AS last_at FROM (
      SELECT c.created_at FROM public.auction_comments c
      WHERE c.created_at > v_now - interval '1 hour' AND c.created_at <= v_now AND c.posted_at > c.created_at - interval '2 minutes'
      ORDER BY c.created_at DESC LIMIT 1) f
  ), day AS (SELECT public.market_day_read() AS d)
  SELECT jsonb_build_object('v', 1, 'as_of', v_now, 'minutes', 10,
    'state', CASE WHEN extract(epoch FROM v_now - coalesce(f.last_at, v_now - interval '1 hour')) / 600 * (r.usual_bids + r.usual_comments) >= 8 THEN 'silent'
                  ELSE public.auction_room_state(r.bids, r.usual_bids) END,
    'bids', coalesce(r.bids, 0), 'usual_bids', round(r.usual_bids, 1),
    'comments', coalesce(r.comments, 0), 'usual_comments', round(r.usual_comments, 1),
    'open_lots', r.open_lots, 'closing_within_hour', r.closing, 'last_arrival_at', f.last_at,
    'usual_from', (SELECT min(u.from_day) FROM usual u), 'usual_to', (SELECT max(u.to_day) FROM usual u), 'usual_counted_at', (SELECT max(u.recorded_at) FROM usual u),
    'reserve', jsonb_build_object('day', g.d -> 'day', 'sold', g.d -> 'met', 'not_sold', g.d -> 'unmet', 'usual_share', g.d -> 'usual_share', 'state', g.d -> 'state'),
    'lots', coalesce((SELECT jsonb_agg(jsonb_build_object('lot', l.lot, 'url', l.source_url, 'vehicle_id', l.vehicle_id, 'house', public.market_venue_label(l.source),
        'ends_at', l.ends_at, 'bids', l.bids, 'usual_bids', round(l.usual_bids, 2), 'comments', l.comments, 'usual_comments', round(l.usual_comments, 2)) ORDER BY l.ends_at, l.lot)
      FROM lots l WHERE l.ends_at > v_now AND (l.ends_at <= v_now + interval '1 day' OR l.bids + l.comments > 0)), '[]'::jsonb))
  INTO v_out FROM room r CROSS JOIN feed f CROSS JOIN day g;
  RETURN v_out;
END
$fn$;
COMMENT ON FUNCTION public.auction_room_read() IS
  'Public. The last ten minutes of the auction room against usual for the lots open in them: state (auction_room_state, or silent when the feed has stopped), bids and usual_bids, comments and usual_comments, the day''s reserve auctions from market_day_read, and one entry per open lot that closes within a day or had an event, keyed by listing address. usual_from and usual_to are the days the usual was counted over. Only houses with a usual are compared. Ask every half minute; auction_room_events is the one to ask every few seconds.';
REVOKE ALL ON FUNCTION public.auction_room_read() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.auction_room_read() TO anon, authenticated, service_role;
COMMIT;
