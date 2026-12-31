-- Down for 20261231235900_vehicle_images_kept.sql: the sessions reader as it was live before (md5 4db7bf6381b4), and no step function.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.get_vehicle_sessions(p_vehicle_id uuid, p_include_manual boolean DEFAULT false)
 RETURNS TABLE(session_id uuid, session_name text, session_type_key text, session_type_label text, session_type_category text, session_start timestamp with time zone, session_end timestamp with time zone, duration_minutes numeric, image_count bigint, cover_image_url text, cover_image_id uuid, narrative text, detection_method text, is_auto_session boolean, predecessor_session_id uuid, successor_session_id uuid, image_ids uuid[])
 LANGUAGE sql
 STABLE
AS $function$
  SELECT
    s.id AS session_id,
    s.name AS session_name,
    s.session_type_key,
    COALESCE(t.display_label, 'Unclassified') AS session_type_label,
    COALESCE(t.category, 'documentation') AS session_type_category,
    s.session_start,
    s.session_end,
    s.session_duration_minutes AS duration_minutes,
    COUNT(m.id) AS image_count,
    -- Cover image: first member with role='cover', or first by display_order
    (SELECT vi.image_url FROM image_set_members cm
     JOIN vehicle_images vi ON vi.id = cm.image_id
     WHERE cm.image_set_id = s.id
     ORDER BY (cm.role = 'cover') DESC, cm.display_order ASC
     LIMIT 1) AS cover_image_url,
    (SELECT cm.image_id FROM image_set_members cm
     WHERE cm.image_set_id = s.id
     ORDER BY (cm.role = 'cover') DESC, cm.display_order ASC
     LIMIT 1) AS cover_image_id,
    s.narrative,
    s.detection_method,
    s.is_auto_session,
    s.predecessor_session_id,
    s.successor_session_id,
    ARRAY_AGG(m.image_id ORDER BY m.display_order) AS image_ids
  FROM image_sets s
  LEFT JOIN image_set_members m ON m.image_set_id = s.id
  LEFT JOIN session_type_taxonomy t ON t.canonical_key = s.session_type_key
  WHERE s.vehicle_id = p_vehicle_id
    AND (s.is_auto_session = true OR p_include_manual = true)
  GROUP BY s.id, t.display_label, t.category
  ORDER BY s.session_start ASC NULLS LAST, s.created_at ASC;
$function$;

DROP FUNCTION IF EXISTS public.vehicle_images_kept(uuid[]);

COMMIT;
