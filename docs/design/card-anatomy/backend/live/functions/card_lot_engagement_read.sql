-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_lot_engagement_read(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer, questions integer, seller_replies integer, last_posted_at timestamp with time zone, thread_read_at timestamp with time zone, views integer, watchers integer, watch_rate numeric, page_basis text, page_read_at timestamp with time zone, discussion_auction jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), lot AS (
    -- The lot is the vehicle's own open listing on any venue: the event filed under the vehicle, else the open event
    -- whose listing URL is the vehicle's own (an event can be filed under a sibling record of the same listing). A lot
    -- that closed in the last 72 hours still answers with its final read (a live card whose auction just ended).
    SELECT v.id, e.event_id,
           -- The exact same event supplies both the counts and the optional path to their entries.
           -- Never expose an ambiguous link, an ineligible parent, or a stale auction as a current one.
           CASE WHEN e.open_count = 1 AND e.outcome = 'live' AND e.auction_end_date > now()
                  AND e.vehicle_id <> v.id AND e.source_url = v.listing_url
                  AND v.is_public AND v.merged_into_vehicle_id IS NULL
                  AND (v.status IS NULL OR v.status NOT IN ('deleted','merged','rejected','duplicate'))
                  AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
                  AND EXISTS (
                    SELECT 1 FROM public.vehicles parent
                    WHERE parent.id = e.vehicle_id AND parent.is_public AND parent.deleted_at IS NULL
                      AND parent.merged_into_vehicle_id IS NULL
                      AND (parent.status IS NULL OR parent.status NOT IN ('deleted','merged','rejected','duplicate'))
                      AND parent.listing_kind IS DISTINCT FROM 'non_vehicle_item'
                  )
                THEN jsonb_build_object('id', e.event_id, 'vehicle_id', e.vehicle_id, 'source_url', e.source_url,
                                        'source', e.source, 'outcome', e.outcome, 'auction_end_date', e.auction_end_date)
           END AS discussion_auction,
           substring(e.source_url FROM '/listing/([^/?#]+)') AS slug,
           nullif(e.page_views, 0) AS views,
           nullif(e.watchers, 0)   AS watchers,
           nullif(e.total_bids, 0) AS event_bids,
           nullif(e.unique_bidders, 0) AS event_bidders,
           nullif(e.comments_count, 0) AS event_comments,
           e.updated_at            AS page_read_at,
           e.is_open
    FROM public.vehicles v
    JOIN ids ON ids.id = v.id
    LEFT JOIN LATERAL (
      SELECT x.*, count(*) FILTER (WHERE x.is_open) OVER () AS open_count
      FROM (
        SELECT e.id AS event_id, e.vehicle_id, e.source, e.outcome, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now()) AS is_open
        FROM public.auction_events_canonical e
        WHERE e.vehicle_id = v.id
        UNION ALL
        SELECT e.id, e.vehicle_id, e.source, e.outcome, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now())
        FROM public.auction_events_canonical e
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
      FROM public.auction_comments c
      WHERE lot.event_id IS NOT NULL AND c.auction_event_id = lot.event_id
      UNION ALL
      SELECT c.id, c.comment_type, c.posted_at, c.author_username, c.created_at
      FROM public.auction_comments c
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
              THEN lot.page_read_at END AS page_read_at,
         lot.discussion_auction
  FROM lot
  LEFT JOIN thread t ON t.id = lot.id;
END;
$function$
