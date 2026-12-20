-- One commissioned event at a time. The input is a validated vehicle_events UUID.
-- Reuse the inbox classifier, but do not file historic bidders as current customers.
-- Each question remains a separate witness. A reply, title or link never closes it.
WITH lot AS MATERIALIZED (
  SELECT e.id, e.vehicle_id, rtrim(e.source_url,'/') AS listing
  FROM public.vehicle_events e
  JOIN public.vehicles v ON v.id=e.vehicle_id
  WHERE e.id = :event_id AND e.duplicate_of_event_id IS NULL
    AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.listing_kind='vehicle'
    AND e.source_url ~ '^https://bringatrailer[.]com/listing/[a-zA-Z0-9_-]+/?$'
), messages AS MATERIALIZED (
  SELECT c.id, c.auction_event_id, c.posted_at, c.is_seller, c.question_primary_l2,
    c.has_question, c.comment_text, c.media_urls
  FROM lot l
  JOIN public.auction_events a ON a.vehicle_id=l.vehicle_id AND a.source_url IN (l.listing,l.listing||'/')
  JOIN public.auction_comments c ON c.vehicle_id=l.vehicle_id AND c.auction_event_id=a.id
  WHERE c.is_flagged IS FALSE AND (c.source_url IS NULL OR rtrim(c.source_url,'/')=l.listing)
    AND (c.has_question OR c.question_primary_l2='video_request' OR c.has_media OR c.media_urls IS NOT NULL)
  ORDER BY c.posted_at DESC NULLS LAST, c.id LIMIT 201
), classified AS MATERIALIZED (
  SELECT m.*, CASE WHEN m.has_question AND m.is_seller IS FALSE
    THEN public.classify_comment_question_v1(m.comment_text) END AS reading
  FROM messages m ORDER BY m.posted_at DESC NULLS LAST, m.id LIMIT 200
)
SELECT l.id AS event_id,l.vehicle_id,l.listing,
  (SELECT count(*)>200 FROM messages) AS comments_truncated,
  (SELECT jsonb_agg(jsonb_build_object(
     'request_key','review_motion/'||l.id||'/'||c.id,
     'comment_id',c.id,'auction_event_id',c.auction_event_id,'posted_at',c.posted_at,
     'classification',c.question_primary_l2,'rules',c.reading->>'rule_version',
     'action','review_original','status','open') ORDER BY c.posted_at,c.id)
   FROM classified c WHERE c.is_seller IS FALSE AND (
     c.question_primary_l2='video_request' OR
     (c.reading->>'is_question'='true' AND c.reading->>'joke'='false'
      AND (c.reading->'topics') ? 'video_photos')
   )) AS requests,
  (SELECT jsonb_agg(jsonb_build_object('comment_id',c.id,'auction_event_id',c.auction_event_id,
     'posted_at',c.posted_at,'is_seller',c.is_seller,'youtube_id',link.match[1]) ORDER BY c.posted_at,c.id)
   FROM classified c CROSS JOIN LATERAL regexp_matches(array_to_string(c.media_urls,' '),
     '(?:^| )https://(?:www[.])?(?:youtube[.]com/(?:embed/|watch[?]v=|shorts/)|youtu[.]be/)([a-zA-Z0-9_-]{11})(?:[?&#]|(?= |$))','g') link(match)
  ) AS comment_clips,
  snap.id AS snapshot_id,snap.fetched_at,
  CASE WHEN snap.id IS NULL THEN 'no_retained_body'
       WHEN snap.metadata->>'vehicle_id'=l.vehicle_id::text AND snap.metadata->>'vehicle_matched'='true' THEN 'matched'
       WHEN older.merged_into_vehicle_id=l.vehicle_id THEN 'merged_source_review'
       WHEN snap.metadata->>'vehicle_id' IS NULL OR snap.metadata->>'vehicle_id'=l.vehicle_id::text THEN 'unconfirmed'
       ELSE 'identity_conflict' END AS binding,
  CASE WHEN octet_length(snap.html)<=4000000
       THEN substring(snap.html FROM 'data-video-gallery-items="([^"]*)"') END AS gallery,
  octet_length(snap.html)>4000000 AS over_budget, snap.html_storage_path
FROM lot l
LEFT JOIN LATERAL (
  SELECT s.id,s.fetched_at,s.metadata,s.html,s.html_storage_path
  FROM public.listing_page_snapshots s
  WHERE s.platform='bat' AND s.success AND s.http_status BETWEEN 200 AND 299
    AND s.listing_url IN (l.listing,l.listing||'/')
    AND (s.html IS NOT NULL OR s.html_storage_path IS NOT NULL)
  ORDER BY s.fetched_at DESC NULLS LAST,s.id LIMIT 1
) snap ON true
LEFT JOIN public.vehicles older ON older.id = CASE
  WHEN snap.metadata->>'vehicle_id' ~* '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
  THEN (snap.metadata->>'vehicle_id')::uuid END;
