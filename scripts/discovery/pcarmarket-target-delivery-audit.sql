-- PCarMarket delivery: source target -> queue -> retained capture -> exact auction episode.
-- Read-only. One queue row per URL, last seven processed days; cap 500 to bound probes.
-- A completion is not an auction episode and an auction episode is not a confirmed sale.
-- Marketplace addresses are included ONLY for capture lookup: asking is not an auction result.
WITH q AS MATERIALIZED (
  SELECT id, listing_url, vehicle_id, status, snapshot_id, processed_at, revision_reason,
         revision_detail->>'reason' AS hold_reason, outcome,
         CASE WHEN pg_input_is_valid(raw_data->>'target_id', 'bigint')
              THEN (raw_data->>'target_id')::bigint END AS target_id,
         regexp_replace(regexp_replace(regexp_replace(listing_url,'[?#].*$',''),'/+$',''),
                        '^https?://(www[.])?pcarmarket[.]com/(auction/marketplace-|auction/|results/|marketplace/)','', 'i') AS slug
  FROM public.import_queue
  WHERE extractor_version='pcarmarket-targets:1' AND processed_at >= now()-interval '7 days'
  ORDER BY processed_at DESC,id LIMIT 500
), aliases AS MATERIALIZED (
  SELECT DISTINCT q.id, h||p||q.slug||s AS url, p<>'marketplace/' AS auction_alias
  FROM q
  CROSS JOIN (VALUES ('https://www.pcarmarket.com/'),('https://pcarmarket.com/'),('http://www.pcarmarket.com/'),('http://pcarmarket.com/')) hosts(h)
  CROSS JOIN (VALUES ('auction/'),('results/'),('auction/marketplace-'),('marketplace/')) paths(p)
  CROSS JOIN (VALUES (''),('/')) suffix(s)
  WHERE q.slug <> '' AND q.slug !~ '[/?:#]'
), episodes AS (
  SELECT a.id AS queue_id, count(DISTINCT e.id) AS episodes,
         count(DISTINCT e.id) FILTER (WHERE e.vehicle_id=q.vehicle_id) AS same_car_episodes,
         count(DISTINCT e.id) FILTER (WHERE q.vehicle_id IS NOT NULL AND e.vehicle_id<>q.vehicle_id) AS other_car_episodes
  FROM aliases a JOIN q ON q.id=a.id
  JOIN public.vehicle_events e ON e.source_url=a.url AND e.source_platform='pcarmarket'
        AND e.event_type='auction' AND e.duplicate_of_event_id IS NULL
  WHERE a.auction_alias GROUP BY a.id
), captures AS (
  SELECT a.id AS queue_id, count(DISTINCT s.id) FILTER (WHERE s.success) AS retained,
         count(DISTINCT s.id) FILTER (WHERE s.success AND s.id=q.snapshot_id) AS linked,
         count(DISTINCT s.id) FILTER (WHERE s.success AND s.fetched_at BETWEEN q.processed_at-interval '2 hours' AND q.processed_at+interval '2 hours') AS near_run
  FROM aliases a JOIN q ON q.id=a.id
  JOIN public.listing_page_snapshots s ON s.listing_url=a.url AND s.platform='pcarmarket'
  GROUP BY a.id
), reconciled AS (
  SELECT q.id, q.listing_url, q.processed_at, q.status, q.outcome, q.target_id,
         t.id IS NOT NULL AS target_exists, q.revision_reason, q.hold_reason, q.vehicle_id,
         coalesce(e.episodes,0) AS episodes, coalesce(e.same_car_episodes,0) AS same_car_episodes,
         coalesce(e.other_car_episodes,0) AS other_car_episodes,
         coalesce(c.retained,0) AS retained, coalesce(c.linked,0) AS linked, coalesce(c.near_run,0) AS near_run,
         CASE WHEN q.status='resolved' AND q.outcome IN ('non_vehicle','dead_page') THEN 'terminal_non_episode'
              WHEN coalesce(e.episodes,0)=0 AND coalesce(c.retained,0)=0 THEN 'no_capture_or_episode'
              WHEN coalesce(e.episodes,0)=0 THEN 'captured_no_episode'
              WHEN coalesce(e.other_car_episodes,0)>0 THEN 'other_car_episode'
              WHEN coalesce(e.same_car_episodes,0)=0 THEN 'episode_queue_car_unassigned'
              WHEN coalesce(c.retained,0)=0 THEN 'episode_no_retained_capture'
              WHEN coalesce(c.linked,0)=0 THEN 'episode_capture_not_keyed_to_queue'
              ELSE 'linked_same_car_episode' END AS delivery
  FROM q LEFT JOIN public.source_targets t ON t.id=q.target_id AND t.source_slug='pcarmarket'
  LEFT JOIN episodes e ON e.queue_id=q.id LEFT JOIN captures c ON c.queue_id=q.id
)
SELECT status, (target_id IS NOT NULL) AS tagged_target, delivery, count(*) AS queue_rows,
       min(processed_at) AS oldest, max(processed_at) AS newest,
       jsonb_agg(jsonb_build_object('queue_id',id,'url',listing_url,'target_id',target_id,'target_exists',target_exists,
         'vehicle_id',vehicle_id,'reason',revision_reason,'hold',hold_reason,'episodes',episodes,'same_car',same_car_episodes,
         'other_car',other_car_episodes,'retained',retained,'linked',linked,'near_run',near_run) ORDER BY processed_at DESC,id)
         FILTER (WHERE delivery NOT IN ('linked_same_car_episode','terminal_non_episode')) AS inspection
FROM reconciled GROUP BY status, tagged_target, delivery ORDER BY status, tagged_target DESC, delivery;
