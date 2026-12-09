-- card_lot_engagement: read the lot's own listing on any venue, and the lot that just closed.
--
-- Owner, 2026-12-08: a zone prints only when the datum is established; engagement counts print when a thread or page was
-- read. Measured 2026-12-09 on the 1,291 live-kind cards: the BaT pipeline already reads its lots (bat-live-pull every
-- minute, 5.5 s a run, 0.09 core over six hours; every live-lot reader together is about 0.16 core), 1,033 of them have an
-- open event with page counts and a fresh thread. The reader missed the rest for three reasons, all in how it picked the
-- lot, none in the extractors:
--   1. 32 cards' events are filed under a sibling vehicle record (same BaT listing URL, another vehicle_id), so a lookup
--      by vehicle_id found no event. The lot is now also the open event whose source_url is the vehicle's own listing_url.
--   2. About 190 cards still carry a 'live' cohort row after their auction closed (the fold only writes lots on the
--      board). A lot that closed in the last 72 hours now answers with its final read, labelled as such in page_basis.
--   3. The reader was BaT-only (source = 'bat', slug match on /listing/). It now takes the open event of any venue and
--      matches the thread by auction_event_id (indexed), keeping the slug match only for unkeyed BaT rows; where a venue
--      has no thread rows, the event's own total_bids, unique_bidders and comments_count stand in (with the page read time).
-- Classifieds still yield: they have no event. Non-BaT venues have no open lot on the board today (Cars & Bids and
-- Collecting Cars crons are disabled; Mecum's events carry no counts); the reader is ready when they do.
-- No cron, no table, no new write: the reader is read-time over indexed lookups. Measured in a rolled-back dry run on 118
-- live cards: ready 96 -> 118, none lost, no changed count on a lot that was already read.
-- REVERT: supabase/rollbacks/20261209030000_card_lot_engagement_any_lot_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.card_lot_engagement(p_vehicle_ids uuid[])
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
AS $fn$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), lot AS (
    -- The lot is the vehicle's own open listing on any venue: the event filed under the vehicle, else the open event
    -- whose listing URL is the vehicle's own (an event can be filed under a sibling record of the same listing). A lot
    -- that closed in the last 72 hours still answers with its final read (a live card whose auction just ended).
    SELECT v.id, e.event_id,
           substring(e.source_url FROM '/listing/([^/?#]+)') AS slug,
           nullif(e.page_views, 0) AS views,
           nullif(e.watchers, 0)   AS watchers,
           nullif(e.total_bids, 0) AS event_bids,
           nullif(e.unique_bidders, 0) AS event_bidders,
           nullif(e.comments_count, 0) AS event_comments,
           e.updated_at            AS page_read_at,
           e.is_open
    FROM vehicles v
    JOIN ids ON ids.id = v.id
    LEFT JOIN LATERAL (
      SELECT x.*
      FROM (
        SELECT e.id AS event_id, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now()) AS is_open
        FROM auction_events_canonical e
        WHERE e.vehicle_id = v.id
        UNION ALL
        SELECT e.id, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now())
        FROM auction_events_canonical e
        WHERE v.listing_url IS NOT NULL AND e.source_url = v.listing_url AND e.vehicle_id IS DISTINCT FROM v.id
      ) x
      WHERE x.is_open OR x.auction_end_date > now() - interval '72 hours'
      ORDER BY x.is_open DESC, x.auction_end_date DESC NULLS LAST
      LIMIT 1
    ) e ON true
    WHERE v.deleted_at IS NULL
  ), thread AS (
    SELECT lot.id,
           count(c.id) FILTER (WHERE c.comment_type = 'bid')::int AS bids,
           count(c.id) FILTER (WHERE c.comment_type = 'bid' AND c.posted_at > now() - interval '24 hours')::int AS bids_24h,
           count(DISTINCT c.author_username) FILTER (WHERE c.comment_type = 'bid')::int AS bidders,
           count(c.id) FILTER (WHERE c.comment_type <> 'bid')::int AS comments,
           count(c.id) FILTER (WHERE c.comment_type <> 'bid' AND c.posted_at > now() - interval '24 hours')::int AS comments_24h,
           count(c.id) FILTER (WHERE c.comment_type = 'question')::int AS questions,
           count(c.id) FILTER (WHERE c.comment_type = 'seller_response')::int AS seller_replies,
           max(c.posted_at) AS last_posted_at,
           max(c.created_at) AS thread_read_at
    FROM lot
    CROSS JOIN LATERAL (
      SELECT c.id, c.comment_type, c.posted_at, c.author_username, c.created_at
      FROM auction_comments c
      WHERE lot.event_id IS NOT NULL AND c.auction_event_id = lot.event_id
      UNION ALL
      SELECT c.id, c.comment_type, c.posted_at, c.author_username, c.created_at
      FROM auction_comments c
      WHERE lot.slug IS NOT NULL AND c.vehicle_id = lot.id AND c.auction_event_id IS NULL
        AND substring(c.source_url FROM '/listing/([^/?#]+)') = lot.slug
    ) c
    GROUP BY lot.id
  )
  SELECT lot.id,
         coalesce(t.bids, lot.event_bids)::int AS bids,
         t.bids_24h,
         coalesce(t.bidders, lot.event_bidders)::int AS bidders,
         coalesce(t.comments, lot.event_comments)::int AS comments,
         t.comments_24h,
         t.questions,
         t.seller_replies,
         t.last_posted_at,
         t.thread_read_at,
         lot.views,
         lot.watchers,
         CASE WHEN lot.views > 0 AND lot.watchers IS NOT NULL THEN round(lot.watchers::numeric / lot.views, 4) END AS watch_rate,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL OR lot.event_bids IS NOT NULL OR lot.event_comments IS NOT NULL
              THEN CASE WHEN lot.is_open THEN 'the live listing''s page (auction_events_canonical), as of page_read_at'
                        ELSE 'the closed lot''s final page read (auction_events_canonical, closed within 72 hours), as of page_read_at' END END AS page_basis,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL OR lot.event_bids IS NOT NULL OR lot.event_comments IS NOT NULL
              THEN lot.page_read_at END AS page_read_at
  FROM lot
  LEFT JOIN thread t ON t.id = lot.id;
$fn$;

COMMENT ON FUNCTION public.card_lot_engagement(uuid[]) IS
  'Per vehicle (at most 200 a call): the lot''s own thread folded to counts and the listing page counts. The lot is the open event of any venue filed under the vehicle or carrying its listing URL, else the event that closed in the last 72 hours (page_basis says which). Thread rows match by auction_event_id (BaT unkeyed rows by listing slug); a venue with no thread rows falls back to the event''s own bid, bidder and comment counts. No open or just-closed event: no row counts, the card yields the zone.';

UPDATE public.card_zone_requirements SET
  source = 'card_lot_engagement(ids): the lot''s own thread and page counts (any venue; the open event under the vehicle or its listing URL, else the one that closed in the last 72 hours)'
WHERE zone_key = 'engagement' AND req_key = 'thread_or_page_counts';

COMMIT;
