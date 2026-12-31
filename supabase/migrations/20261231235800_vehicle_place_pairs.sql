-- Before and after, for a place on a car whose part was replaced: one photograph of the damage beside one of the new part in the same spot.
--
-- WHY   vehicle_place_states says when a place was rusted through and when a new panel went in, and lists the photographs. The pair a buyer asks to see was
--       not there. The app has a section for it, "The build", empty until the owner picks both photographs: choosing them by date alone had once paired an
--       interior with a VIN plate.
-- SHAPE One more key per place, pair: {before: {image_id, image_url, day, state}, after: {the same, part: {item_id, description, bought_on}}}, or null.
--       Everything else the reader returns stays as it was.
-- RULES before: the last photograph of the damage on the day the job began. That is the first of the days that lead into the new part with never more than a
--       week between them; when none is that near, the last day before it. Where one day shows two states, the one more of its photographs show.
--       after: the last photograph of the new part that also answers for a part bought for that place and side (vehicle_part_installation_evidence), so a
--       reading, a second look and a receipt line stand behind it. Without such a photograph, or without the damage, there is no pair.
--       The same visitors, photographs and local days as before. The page's list of bought parts is asked for only when a place has a new part in.
-- Tables touched: none. One function's body changes; its arguments, grants and returned type stay.
-- Contract: supabase/sql/test_vehicle_place_pairs.sql. Undo: supabase/rollbacks/20261231235800_vehicle_place_pairs_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE body text := (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.vehicle_place_states(uuid)'));
BEGIN
  IF body IS NULL THEN
    RAISE EXCEPTION 'vehicle_place_states(uuid) is missing: 20261231234500 goes first';
  ELSIF body NOT IN ('301e60dcae95ac4f7ac4e6965767e7ea', '1710ba1bab8e45f8afd439ce35b91554') THEN
    RAISE EXCEPTION 'vehicle_place_states(uuid) has changed since this was written (%): start from its current body', body;
  END IF;
  IF to_regprocedure('public.vehicle_part_installation_evidence(uuid)') IS NULL OR to_regprocedure('public.part_text_side(text)') IS NULL THEN
    RAISE EXCEPTION 'vehicle_part_installation_evidence(uuid) and part_text_side(text) are read here and one is missing';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.vehicle_place_states(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH car AS MATERIALIZED (
    SELECT v.id
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  followed AS MATERIALIZED (
    SELECT p.place_key, s.display_name AS place, t.descriptor_id, t.canonical_key AS state_key, t.display_label AS state, t.canonical_key = p.fitted_state AS fitted
      FROM (SELECT DISTINCT r.place_key, r.fitted_state FROM public.part_installation_rules r WHERE r.place_key IS NOT NULL) p
      JOIN public.subject_taxonomy s ON s.subject_key = p.place_key
      JOIN public.condition_taxonomy t ON t.canonical_key = p.fitted_state OR t.canonical_key LIKE 'exterior.metal.%'),
  reading AS MATERIALIZED (
    SELECT o.id, o.descriptor_id, o.structured_data ->> 'part_key' AS place_key, nullif(o.structured_data ->> 'part_side', '') AS side,
           CASE WHEN o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN (o.structured_data ->> 'image_id')::uuid END AS image_id
      FROM car c
      JOIN public.vehicle_observations o ON o.vehicle_id = c.id
     WHERE o.is_superseded IS NOT TRUE AND o.descriptor_id IN (SELECT f.descriptor_id FROM followed f)),
  shown AS MATERIALIZED (
    -- one row per photograph, however many readings say the same of it. A car with no such reading asks for no days.
    SELECT f.place_key, f.place, r.side, f.state_key, f.state, f.fitted, i.id AS image_id, i.image_url, d.at, d.day, array_agg(r.id ORDER BY r.id) AS readings
      FROM reading r
      JOIN followed f ON f.descriptor_id = r.descriptor_id AND f.place_key = r.place_key
      JOIN public.vehicle_images i ON i.id = r.image_id AND i.vehicle_id = p_vehicle_id
      JOIN public.vehicle_photo_days(ARRAY(SELECT c.id FROM car c WHERE EXISTS (SELECT 1 FROM reading))) d ON d.image_id = i.id
     WHERE public.vehicle_image_gallery_eligible(i) AND coalesce(i.is_sensitive, false) = false
     GROUP BY f.place_key, f.place, r.side, f.state_key, f.state, f.fitted, i.id, i.image_url, d.at, d.day),
  numbered AS (
    SELECT s.*, row_number() OVER (PARTITION BY s.place_key, s.side, s.state_key, s.day ORDER BY s.at, s.image_id) AS nth,
           count(*) OVER (PARTITION BY s.place_key, s.side, s.state_key, s.day) AS n
      FROM shown s),
  per_day AS (
    -- six at most to look at, spread over the day
    SELECT n.place_key, n.place, n.side, n.state_key, n.state, n.fitted, n.day, count(*) AS photos,
           jsonb_agg(jsonb_build_object('image_id', n.image_id, 'image_url', n.image_url) ORDER BY n.nth)
             FILTER (WHERE n.nth = 1 OR (n.nth - 1) * 6 / n.n > (n.nth - 2) * 6 / n.n) AS sample,
           jsonb_agg(to_jsonb(n.readings) ORDER BY n.nth) AS readings
      FROM numbered n GROUP BY n.place_key, n.place, n.side, n.state_key, n.state, n.fitted, n.day),
  per_state AS (
    SELECT p.place_key, p.place, p.side, p.state_key, p.state, p.fitted, min(p.day) AS first_day, max(p.day) AS last_day, sum(p.photos)::int AS photos,
           jsonb_agg(jsonb_build_object('day', p.day, 'photos', p.photos, 'sample', p.sample,
             'observation_ids', (SELECT jsonb_agg(x ORDER BY x) FROM jsonb_array_elements(p.readings) a, jsonb_array_elements(a) x)) ORDER BY p.day) AS days
      FROM per_day p GROUP BY p.place_key, p.place, p.side, p.state_key, p.state, p.fitted),
  per_place AS (
    SELECT s.place_key, s.place, s.side, min(s.first_day) FILTER (WHERE s.fitted) AS replaced_on,
           jsonb_agg(jsonb_build_object('state_key', s.state_key, 'state', s.state, 'fitted', s.fitted, 'first_day', s.first_day, 'last_day', s.last_day,
             'photos', s.photos, 'days', s.days) ORDER BY s.fitted, s.first_day, s.state_key COLLATE "C") AS states
      FROM per_state s GROUP BY s.place_key, s.place, s.side),
  worn AS MATERIALIZED (
    -- the damage photographed before the first photograph of the new part
    SELECT s.place_key, s.side, s.state_key, s.state, s.image_id, s.image_url, s.at, s.day, p.replaced_on
      FROM per_place p JOIN shown s ON s.place_key = p.place_key AND s.side IS NOT DISTINCT FROM p.side
     WHERE NOT s.fitted AND s.at < (SELECT min(f.at) FROM shown f WHERE f.fitted AND f.place_key = p.place_key AND f.side IS NOT DISTINCT FROM p.side)),
  worn_day AS (
    SELECT w.place_key, w.side, w.day, lead(w.day, 1, w.replaced_on) OVER (PARTITION BY w.place_key, w.side ORDER BY w.day) - w.day AS to_next
      FROM (SELECT DISTINCT x.place_key, x.side, x.replaced_on, x.day FROM worn x) w),
  job_day AS (
    -- the day the job began: the first of the days that lead into the new part with never more than a week between them, else the last day before it
    SELECT DISTINCT ON (d.place_key, d.side) d.place_key, d.side, d.day
      FROM (SELECT w.place_key, w.side, w.day, bool_and(w.to_next <= 7) OVER back AS in_job, row_number() OVER back AS nth_back
              FROM worn_day w WINDOW back AS (PARTITION BY w.place_key, w.side ORDER BY w.day DESC)) d
     WHERE d.in_job OR d.nth_back = 1
     ORDER BY d.place_key, d.side, d.day),
  before AS (
    -- of that day, what most of its photographs show, and the last of those: people step closer as they go
    SELECT DISTINCT ON (b.place_key, b.side) b.*
      FROM (SELECT w.*, count(*) OVER (PARTITION BY w.place_key, w.side, w.state_key) AS alike
              FROM worn w JOIN job_day j ON j.place_key = w.place_key AND j.side IS NOT DISTINCT FROM w.side AND j.day = w.day) b
     ORDER BY b.place_key, b.side, b.alike DESC, b.at DESC, b.image_id),
  after AS (
    -- the last photograph of the new part that also answers for a part bought for this place and side: a reading and the page's own evidence agree on it.
    -- The page's list is asked for only when a place has a new part in
    SELECT DISTINCT ON (s.place_key, s.side) s.place_key, s.side, s.state_key, s.state, s.image_id, s.image_url, s.day,
           l ->> 'item_id' AS item_id, l ->> 'description' AS description, l ->> 'day' AS bought_on
      FROM jsonb_array_elements(CASE WHEN EXISTS (SELECT 1 FROM per_place p WHERE p.replaced_on IS NOT NULL)
                                     THEN public.vehicle_part_installation_evidence(p_vehicle_id) -> 'lines' ELSE '[]'::jsonb END) l
      JOIN public.part_installation_rules r ON r.rule = l ->> 'rule' AND r.place_key IS NOT NULL
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(l -> 'seen') = 'array' THEN l -> 'seen' ELSE '[]'::jsonb END) seen
      JOIN shown s ON s.image_id::text = seen ->> 'image_id' AND s.place_key = r.place_key AND s.fitted
       AND (public.part_text_side(l ->> 'description') <> public.part_text_side(s.side)) IS NOT TRUE
     ORDER BY s.place_key, s.side, s.at DESC, s.image_id, l ->> 'item_id'),
  pair AS (
    SELECT b.place_key, b.side,
           jsonb_build_object(
             'before', jsonb_build_object('image_id', b.image_id, 'image_url', b.image_url, 'day', b.day, 'state_key', b.state_key, 'state', b.state),
             'after', jsonb_build_object('image_id', a.image_id, 'image_url', a.image_url, 'day', a.day, 'state_key', a.state_key, 'state', a.state,
               'part', jsonb_build_object('item_id', a.item_id, 'description', a.description, 'bought_on', a.bought_on))) AS pair
      FROM before b JOIN after a ON a.place_key = b.place_key AND a.side IS NOT DISTINCT FROM b.side)
  SELECT jsonb_build_object('version', 1, 'vehicle_id', c.id,
           'places', coalesce((SELECT jsonb_agg(jsonb_build_object('place_key', p.place_key, 'place', p.place, 'side', p.side,
               'system_key', public.photo_part_key_system(p.place_key), 'replaced_on', p.replaced_on, 'states', p.states, 'pair', pair.pair)
               ORDER BY (p.replaced_on IS NULL), p.place COLLATE "C", p.side COLLATE "C" NULLS LAST)
             FROM per_place p LEFT JOIN pair ON pair.place_key = p.place_key AND pair.side IS NOT DISTINCT FROM p.side), '[]'::jsonb),
           'limitation', 'Read from photographs: each state is what a reading says of the photographs it opens. A photograph nobody has read for this place is not counted.')
    FROM car c
$function$;
COMMENT ON FUNCTION public.vehicle_place_states(uuid) IS
  'For the car''s page: each place a bought part goes (part_installation_rules.place_key), by side, with the states its photographs show in time order (the metal''s own, then a new part in), each with its local days, the number of photographs, up to six a day to open, and the readings behind them. pair: one photograph of the damage from the day the job began beside one of the new part that also answers for a part bought for that place and side, or null. Only standing keyed readings, only photographs the gallery shows the caller. NULL for a car the caller may not open.';

COMMIT;
