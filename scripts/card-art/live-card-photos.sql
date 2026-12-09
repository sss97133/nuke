-- Photos of vehicles on live cards that the frame reader has not measured, as JSON lines for
-- detect-vehicle-frame.py. Live card: a vehicle with an active listing event that has not ended. The first
-- :per_vehicle gallery photos (cover first, then position) are the card art candidates. Keep each call under 55 s:
-- page with :after_vehicle (the last vehicle_id of the previous page).
WITH live AS (
  SELECT DISTINCT vehicle_id FROM public.vehicle_events
   WHERE event_status = 'active' AND ended_at > now() AND vehicle_id IS NOT NULL
     AND vehicle_id > COALESCE(NULLIF(:'after_vehicle', '')::uuid, '00000000-0000-0000-0000-000000000000')
   ORDER BY vehicle_id LIMIT 100
)
SELECT json_build_object('id', p.id, 'vehicle_id', l.vehicle_id, 'image_url', p.image_url, 'angle', COALESCE(p.angle, p.ai_detected_angle))
  FROM live l
  CROSS JOIN LATERAL (
    SELECT vi.id, vi.image_url, vi.angle, vi.ai_detected_angle, vi.frame_read_at
      FROM public.vehicle_images vi
     WHERE vi.vehicle_id = l.vehicle_id AND vi.is_sensitive IS NOT TRUE AND vi.is_superseded IS NOT TRUE
       AND vi.image_url IS NOT NULL
     ORDER BY vi.is_primary DESC NULLS LAST, vi.position NULLS LAST, vi.created_at
     LIMIT :per_vehicle
  ) p
 WHERE p.frame_read_at IS NULL;
