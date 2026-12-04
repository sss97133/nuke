-- card_lot_engagement reads the live lot's own listing, not the vehicle's first one.
--
-- Measured 2026-12-04 ~13:50Z after 20261204131500 deployed: for the live 2009 Corvette GT1 (8b715b1b-...) the reader
-- returned 13 bids, 38 comments, last post 2022-11-21, 322 watchers and 9,295 views. Those are the car's 2018 BaT run
-- (.../2009-chevrolet-corvette-11, reserve not met): vehicles.listing_url still names that listing, and
-- vehicles.bat_views / bat_watchers were read from its page. The live run is .../2009-chevrolet-corvette-coupe-20
-- (auction_events_canonical, outcome 'live', 123 watchers). A relisted car printed a past auction's engagement as live.
--
-- The lot is now the vehicle's open BaT event in auction_events_canonical (outcome 'live' or an end in the future, the
-- latest end first): its source_url's slug picks the thread rows, and its page_views, watchers and updated_at are the
-- page counts with a real read time (page_read_at). Measured the same minute on market_pulse_live's 884 open lots:
-- 883 have such an event with views and watchers, newest read 13:38Z, median read 13 h old. A vehicle with no open
-- event returns no thread and no page counts (the card yields the row), never the vehicle's older listing.
--
-- Return type gains page_read_at, so the function is dropped and made again (no SQL dependents; the phone decodes by
-- key and ignores the new one until it reads it).
-- REVERT: re-run the card_lot_engagement definition in 20261204131500_card_zone_doctrine_and_lot_engagement.sql.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

DROP FUNCTION IF EXISTS public.card_lot_engagement(uuid[]);

CREATE FUNCTION public.card_lot_engagement(p_vehicle_ids uuid[])
RETURNS TABLE (
  vehicle_id      uuid,
  bids            integer,
  bids_24h        integer,
  bidders         integer,
  comments        integer,
  comments_24h    integer,
  questions       integer,
  seller_replies  integer,
  last_posted_at  timestamptz,
  thread_read_at  timestamptz,
  views           integer,
  watchers        integer,
  watch_rate      numeric,
  page_basis      text,
  page_read_at    timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), lot AS (
    SELECT v.id,
           substring(e.source_url FROM '/listing/([^/?#]+)') AS slug,
           nullif(e.page_views, 0) AS views,
           nullif(e.watchers, 0)   AS watchers,
           e.updated_at            AS page_read_at
    FROM vehicles v
    JOIN ids ON ids.id = v.id
    LEFT JOIN LATERAL (
      SELECT e.source_url, e.page_views, e.watchers, e.updated_at
      FROM auction_events_canonical e
      WHERE e.vehicle_id = v.id
        AND e.source = 'bat'
        AND (e.outcome = 'live' OR e.auction_end_date > now())
      ORDER BY e.auction_end_date DESC NULLS LAST
      LIMIT 1
    ) e ON true
    WHERE v.deleted_at IS NULL
  )
  SELECT lot.id,
         count(c.id) FILTER (WHERE c.comment_type = 'bid')::int AS bids,
         count(c.id) FILTER (WHERE c.comment_type = 'bid' AND c.posted_at > now() - interval '24 hours')::int AS bids_24h,
         count(DISTINCT c.author_username) FILTER (WHERE c.comment_type = 'bid')::int AS bidders,
         count(c.id) FILTER (WHERE c.comment_type <> 'bid')::int AS comments,
         count(c.id) FILTER (WHERE c.comment_type <> 'bid' AND c.posted_at > now() - interval '24 hours')::int AS comments_24h,
         count(c.id) FILTER (WHERE c.comment_type = 'question')::int AS questions,
         count(c.id) FILTER (WHERE c.comment_type = 'seller_response')::int AS seller_replies,
         max(c.posted_at) AS last_posted_at,
         max(c.created_at) AS thread_read_at,
         lot.views,
         lot.watchers,
         CASE WHEN lot.views > 0 AND lot.watchers IS NOT NULL THEN round(lot.watchers::numeric / lot.views, 4) END AS watch_rate,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL
              THEN 'the live listing''s page (auction_events_canonical), as of page_read_at' END AS page_basis,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL THEN lot.page_read_at END AS page_read_at
  FROM lot
  LEFT JOIN auction_comments c
    ON c.vehicle_id = lot.id
   AND lot.slug IS NOT NULL
   AND substring(c.source_url FROM '/listing/([^/?#]+)') = lot.slug
  GROUP BY lot.id, lot.views, lot.watchers, lot.page_read_at;
$$;

COMMENT ON FUNCTION public.card_lot_engagement(uuid[]) IS
  'Per vehicle (at most 200 a call): the open BaT lot''s own thread folded to counts (bids, bids in 24 h, bidders, comments, comments in 24 h, questions, seller replies, last post, the thread''s read time) and that listing page''s views and watchers with the watch rate and page_read_at (auction_events_canonical). A vehicle with no open lot returns no counts. Counts only. Reader for the card''s engagement zone (card_zone_doctrine).';

REVOKE ALL ON FUNCTION public.card_lot_engagement(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_lot_engagement(uuid[]) TO anon, authenticated, service_role;
