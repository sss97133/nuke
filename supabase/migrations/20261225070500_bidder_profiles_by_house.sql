-- Bidder profiles hold every house: a house column, one dated row a house, and the function that loads a house.
--
--   mv_bidder_profiles.house   the identity platform (external_identities.platform). Existing rows are the February
--                              Bring a Trailer snapshot: a constant default labels them with no table rewrite, then the
--                              default goes, so a later insert has to say its house. Their numbers do not change.
--   bidder_profile_houses      one row a house: the date its profiles count to, and how far its load has got. The
--                              person page shows a house's profiles only when finished_at is set.
--   load_bidder_profiles()     folds one house's linked bids and won lots, a batch of handles at a time, from where the
--                              last call stopped. Nothing calls it here; it is run by hand after 20261225071000.
--                                SELECT public.load_bidder_profiles('<house>');   -- repeat until "done": true
--                              A batch is 500 handles; another starts only within the first p_seconds. The fold of one
--                              batch read 3,200 to 6,000 disk pages in 2.3 to 3.7 s on production (2026-12-25, four batches).
--
-- Next: 20261225070700 (indexes), 20261225071000 (the read, and the old one-house key goes).
-- Contract: supabase/sql/test_actor_profile_read.sql. Undo: supabase/sql/revert_20261225071000_actor_profile_read_by_house.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.mv_bidder_profiles ADD COLUMN IF NOT EXISTS house text NOT NULL DEFAULT 'bat';
ALTER TABLE public.mv_bidder_profiles ALTER COLUMN house DROP DEFAULT;
COMMENT ON COLUMN public.mv_bidder_profiles.house IS 'The house the handle bids at, spelled as external_identities.platform.';
COMMENT ON COLUMN public.mv_bidder_profiles.bat_username IS 'The handle at that house. The name dates from when the table held one house.';

CREATE TABLE IF NOT EXISTS public.bidder_profile_houses (
  house text PRIMARY KEY,
  as_of timestamptz NOT NULL,
  after_handle text NOT NULL DEFAULT '',
  handles_read bigint NOT NULL DEFAULT 0,
  profiles bigint NOT NULL DEFAULT 0,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz
);
COMMENT ON TABLE public.bidder_profile_houses IS
  'One row a house in mv_bidder_profiles: the date its profiles count to and how far load_bidder_profiles has got. Read by actor_profile_read, which shows a house only when finished_at is set.';
ALTER TABLE public.bidder_profile_houses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.bidder_profile_houses FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.bidder_profile_houses TO service_role;

-- The snapshot already there, dated by its newest bid: the same date the page shows today.
INSERT INTO public.bidder_profile_houses (house, as_of, profiles, finished_at)
SELECT house, max(last_seen), count(*), now() FROM public.mv_bidder_profiles GROUP BY house
ON CONFLICT (house) DO NOTHING;

CREATE OR REPLACE FUNCTION public.load_bidder_profiles(
  p_house text, p_as_of timestamptz DEFAULT NULL, p_handles integer DEFAULT 500, p_seconds numeric DEFAULT 2)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO ''
SET lock_timeout TO '3s'
SET plan_cache_mode TO 'force_custom_plan'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  st public.bidder_profile_houses;
  v_handles int; v_last text; v_rows int; v_batches int := 0;
BEGIN
  IF p_handles IS NULL OR p_handles NOT BETWEEN 1 AND 2000 OR p_seconds IS NULL OR p_seconds NOT BETWEEN 0 AND 30 THEN
    RAISE EXCEPTION 'p_handles is 1 to 2000 and p_seconds 0 to 30';
  END IF;
  IF p_as_of > now() THEN RAISE EXCEPTION 'p_as_of is in the future'; END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid = 'public.mv_bidder_profiles'::regclass AND contype = 'p') THEN
    RAISE EXCEPTION 'mv_bidder_profiles still has its one-house key: run 20261225071000 first';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.auction_source_identity_platforms WHERE platform = p_house) THEN
    RAISE EXCEPTION 'no auction source is mapped to identity platform %', p_house;
  END IF;

  INSERT INTO public.bidder_profile_houses (house, as_of) VALUES (p_house, coalesce(p_as_of, now())) ON CONFLICT (house) DO NOTHING;
  SELECT * INTO st FROM public.bidder_profile_houses WHERE house = p_house FOR UPDATE;
  -- Every batch of one load counts to one date: the first call's.
  IF p_as_of IS NOT NULL AND p_as_of <> st.as_of THEN
    RAISE EXCEPTION 'the load of % counts to %', p_house, st.as_of;
  END IF;

  WHILE st.finished_at IS NULL LOOP
    -- WITH TIES keeps the case variants of one handle in one batch.
    WITH h AS MATERIALIZED (
      SELECT ei.id, ei.handle, lower(ei.handle) AS k FROM public.external_identities ei
       WHERE ei.platform = p_house AND lower(ei.handle) > st.after_handle
       ORDER BY lower(ei.handle) FETCH FIRST (p_handles) ROWS WITH TIES),
    bid AS (  -- one row a lot and amount: a bid also held on the lot's duplicate row counts once
      SELECT h.k, coalesce(ae.duplicate_of, ae.id) AS lot, b.bid_amount, min(b.bid_timestamp) AS first_at, max(b.bid_timestamp) AS last_at
        FROM h
        JOIN public.external_auction_bids b ON b.bidder_external_identity_id = h.id AND b.superseded_by IS NULL AND b.bid_timestamp <= st.as_of
        JOIN public.auction_events ae ON ae.id = b.auction_event_id
       GROUP BY 1, 2, 3),
    lot AS (
      SELECT k, lot, count(*) AS n, sum(bid_amount) AS total, max(bid_amount) AS top, min(first_at) AS first_at, max(last_at) AS last_at
        FROM bid GROUP BY 1, 2),
    won AS (  -- the lot row names the winner; the bid rows' winning flag is not filled at every house
      SELECT DISTINCT h.k, ae.id AS lot
        FROM h JOIN public.auction_events ae ON ae.winning_bidder_external_identity_id = h.id
       WHERE ae.outcome = 'sold' AND ae.duplicate_of IS NULL AND (ae.auction_end_date IS NULL OR ae.auction_end_date <= st.as_of)),
    fold AS (  -- a lot won was entered, whether or not its bids are held
      SELECT coalesce(l.k, w.k) AS k, coalesce(sum(l.n), 0) AS bids, count(*) AS entered, count(w.lot) AS wins,
             round(sum(l.total) / nullif(sum(l.n), 0)) AS avg_bid, max(l.top) AS max_bid, min(l.first_at) AS first_at, max(l.last_at) AS last_at
        FROM lot l FULL JOIN won w ON w.k = l.k AND w.lot = l.lot
       GROUP BY 1),
    put AS (
      INSERT INTO public.mv_bidder_profiles AS p
        (house, bat_username, total_bids, auctions_entered, wins, win_rate, avg_bid, max_bid, first_seen, last_seen)
      SELECT p_house, (SELECT min(h.handle) FROM h WHERE h.k = f.k), f.bids, f.entered, f.wins, round(100.0 * f.wins / f.entered, 1),
             f.avg_bid, f.max_bid, f.first_at, f.last_at
        FROM fold f
      ON CONFLICT (house, lower(bat_username)) DO UPDATE SET
        total_bids = EXCLUDED.total_bids, auctions_entered = EXCLUDED.auctions_entered, wins = EXCLUDED.wins, win_rate = EXCLUDED.win_rate,
        avg_bid = EXCLUDED.avg_bid, max_bid = EXCLUDED.max_bid, first_seen = EXCLUDED.first_seen, last_seen = EXCLUDED.last_seen
      RETURNING 1)
    SELECT (SELECT count(*) FROM h), (SELECT max(k) FROM h), (SELECT count(*) FROM put) INTO v_handles, v_last, v_rows;

    UPDATE public.bidder_profile_houses
       SET after_handle = coalesce(v_last, after_handle), handles_read = handles_read + v_handles, profiles = profiles + v_rows,
           finished_at = CASE WHEN v_handles < p_handles THEN clock_timestamp() END
     WHERE house = p_house RETURNING * INTO st;
    v_batches := v_batches + 1;
    EXIT WHEN clock_timestamp() >= v_start + make_interval(secs => p_seconds::double precision);
  END LOOP;

  RETURN jsonb_build_object('house', st.house, 'as_of', st.as_of, 'batches', v_batches, 'handles_read', st.handles_read,
    'profiles', st.profiles, 'done', st.finished_at IS NOT NULL);
END
$function$;
COMMENT ON FUNCTION public.load_bidder_profiles(text, timestamptz, integer, numeric) IS
  'Loads one house into mv_bidder_profiles, a batch of handles at a time from where the last call stopped. Repeat until done is true. A finished house is left as it is.';
REVOKE ALL ON FUNCTION public.load_bidder_profiles(text, timestamptz, integer, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.load_bidder_profiles(text, timestamptz, integer, numeric) TO service_role;
COMMIT;
