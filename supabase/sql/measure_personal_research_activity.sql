-- Operator acceptance: aggregate account-checked receipts in the last 24h.
-- Expected rows are present even when a writer has received nothing.
WITH surfaces(client, surface) AS (
  VALUES ('ios', 'explore_browse'), ('web', 'vehicle_profile')
), recent AS (
  SELECT s.client, s.surface, s.received_at, s.at, s.kind, s.dwell_ms, s.vehicle_id,
         v.id AS visible_vehicle_id, s.image_id,
         CASE WHEN s.kind='photo_open' THEN s.image_id IS NOT NULL
           AND private.public_research_photo(s.image_id,s.vehicle_id)
           WHEN s.kind='zone_panel_open' THEN panel.event_id IS NOT NULL ELSE true END AS eligible_subject
    FROM public.feed_signals s
    LEFT JOIN public.vehicles v ON v.id = s.vehicle_id
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    LEFT JOIN private.research_card_panels panel ON panel.user_id=s.user_id AND panel.event_id=s.id AND panel.vehicle_id=s.vehicle_id
   WHERE s.capture_account_checked AND s.received_at >= now() - interval '24 hours'
)
SELECT a.client, a.surface, count(r.received_at) AS received_24h,
       count(r.vehicle_id) AS vehicle_keyed_24h,
       count(r.visible_vehicle_id) AS visible_vehicle_events_24h,
       count(DISTINCT r.visible_vehicle_id) AS visible_vehicles_24h,
       count(r.visible_vehicle_id) FILTER (
         WHERE r.at >= now() - interval '30 days' AND r.at <= now()
           AND r.eligible_subject AND (r.kind <> 'dwell' OR r.dwell_ms IS NOT NULL)
       ) AS reader_eligible_events_received_24h,
       count(*) FILTER (WHERE r.kind='photo_open') AS photo_opens_received_24h,
       count(DISTINCT r.image_id) FILTER (WHERE r.kind='photo_open' AND r.eligible_subject) AS distinct_public_photos_received_24h,
       max(r.received_at) AS newest_receipt_in_window, now() AS measured_at
  FROM surfaces a LEFT JOIN recent r USING (client, surface)
 GROUP BY a.client, a.surface ORDER BY a.client, a.surface;
