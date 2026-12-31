-- From a photo to the photo shown in its place, once, for every reader; and the gallery's Sessions view uses it.
--
-- A photo marked as a copy leaves the gallery and names the photo that stays in duplicate_of. What was tied to the copy
-- (a session, a question, a reading) still belongs to the shot. vehicle_images_kept() is that step. get_vehicle_sessions()
-- listed and counted the members as they were stored, so a session of copies had a heading with a count and no picture.
-- Now a session shows, counts and covers with the photos that stay, each once. An automatic session with no photo to show
-- is left out.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE FUNCTION public.vehicle_images_kept(p_image_ids uuid[])
RETURNS TABLE (image_id uuid, kept_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
  WITH RECURSIVE step (image_id, at_id, vehicle_id, is_copy, next_id, hops) AS (
    SELECT v.id, v.id, v.vehicle_id, v.is_duplicate IS TRUE, v.duplicate_of, 0
      FROM public.vehicle_images v
     WHERE v.id = ANY (p_image_ids)
    UNION ALL
    -- a kept photo can be marked later as the copy of another one; two rows that name each other end the walk
    SELECT s.image_id, n.id, s.vehicle_id, n.is_duplicate IS TRUE, n.duplicate_of, s.hops + 1
      FROM step s
      JOIN public.vehicle_images n ON n.id = s.next_id AND n.vehicle_id = s.vehicle_id
     WHERE s.is_copy AND s.hops < 8
  ), car AS MATERIALIZED (
    -- a photo is as readable as its car: asked once for each car (OFFSET 0 keeps the question from being asked for each photo)
    SELECT c.vehicle_id FROM (SELECT DISTINCT s.vehicle_id FROM step s OFFSET 0) c WHERE public.data_set_can_read_vehicle(c.vehicle_id)
  )
  SELECT s.image_id, k.id
    FROM step s
    JOIN car ON car.vehicle_id = s.vehicle_id
    JOIN public.vehicle_images k ON k.id = s.at_id
   WHERE public.vehicle_image_gallery_eligible(k) -- never a copy
$function$;

COMMENT ON FUNCTION public.vehicle_images_kept(uuid[]) IS
  'For each photo the photo the gallery shows in its place: itself, or for a marked copy the photo at the end of its duplicate_of chain on the same car. No row when that photo is not in the gallery (vehicle_image_gallery_eligible), is on another car or on none, when the chain names none, or when the caller may not open the car (data_set_can_read_vehicle). Readers join on it instead of dropping a marked copy.';

REVOKE ALL ON FUNCTION public.vehicle_images_kept(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_images_kept(uuid[]) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_vehicle_sessions(p_vehicle_id uuid, p_include_manual boolean DEFAULT false)
RETURNS TABLE(session_id uuid, session_name text, session_type_key text, session_type_label text, session_type_category text,
  session_start timestamp with time zone, session_end timestamp with time zone, duration_minutes numeric, image_count bigint,
  cover_image_url text, cover_image_id uuid, narrative text, detection_method text, is_auto_session boolean,
  predecessor_session_id uuid, successor_session_id uuid, image_ids uuid[])
LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  WITH sets AS (
    SELECT s.*
      FROM public.image_sets s
     WHERE s.vehicle_id = p_vehicle_id AND (s.is_auto_session = true OR p_include_manual = true)
  ), member AS (
    SELECT m.image_set_id, m.image_id, m.role = 'cover' AS is_cover, m.display_order
      FROM sets s
      JOIN public.image_set_members m ON m.image_set_id = s.id
  ), shot AS (
    -- two members that are copies of one shot are one photo; the caller's own row access decides on the photo that stays
    SELECT m.image_set_id, v.id, v.image_url, coalesce(bool_or(m.is_cover), false) AS is_cover, min(m.display_order) AS display_order
      FROM member m
      JOIN public.vehicle_images_kept(ARRAY(SELECT DISTINCT x.image_id FROM member x)) k ON k.image_id = m.image_id
      JOIN public.vehicle_images v ON v.id = k.kept_id AND v.vehicle_id = p_vehicle_id
     GROUP BY m.image_set_id, v.id, v.image_url
  ), shown AS (
    SELECT p.image_set_id, count(*) AS photos, array_agg(p.id ORDER BY p.display_order, p.id) AS ids,
           (array_agg(p.id ORDER BY p.is_cover DESC, p.display_order, p.id))[1] AS cover_id,
           (array_agg(p.image_url ORDER BY p.is_cover DESC, p.display_order, p.id))[1] AS cover_url
      FROM shot p
     GROUP BY p.image_set_id
  )
  SELECT s.id, s.name, s.session_type_key, coalesce(t.display_label, 'Unclassified'), coalesce(t.category, 'documentation'),
         s.session_start, s.session_end, s.session_duration_minutes, coalesce(p.photos, 0), p.cover_url, p.cover_id, s.narrative,
         s.detection_method, s.is_auto_session, s.predecessor_session_id, s.successor_session_id, coalesce(p.ids, '{}'::uuid[])
    FROM sets s
    LEFT JOIN shown p ON p.image_set_id = s.id
    LEFT JOIN public.session_type_taxonomy t ON t.canonical_key = s.session_type_key
   WHERE p.photos > 0 OR s.is_auto_session IS NOT TRUE
   ORDER BY s.session_start ASC NULLS LAST, s.created_at ASC
$function$;

COMMENT ON FUNCTION public.get_vehicle_sessions(uuid, boolean) IS
  'The photo sessions of a car (and, on request, the sets made by hand), each with its cover, narrative, type and the photos the gallery shows for it: a member marked as a copy counts as the photo that stays (vehicle_images_kept), each photo once. An automatic session with no photo to show is left out.';

COMMIT;
