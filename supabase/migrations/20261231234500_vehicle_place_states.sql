-- What happened to a place on a car, told by its photographs: rusted through until one day, a new panel in from another.
--
-- WHY   A photo reading can file a place, a side and a state (20261231215500). On the car's page those rows had no reader: the build record says
--       "4 parts", the day page prints one line per row, "condition observation, 60%". What the readings add up to stood nowhere.
-- SHAPE vehicle_place_states(vehicle): one entry per place and side, its states in the order they were photographed, each with the days, the number
--       of photographs and a few of them to open. A place is followed once a rule says that a bought part goes there
--       (part_installation_rules.place_key). Its states are those of the metal itself (condition_taxonomy, exterior.metal.*) and the one the rule names
--       for a new part (fitted_state). No list of places or states is written here: the next place is one rule row.
-- RULES A visitor gets a car he may open, and photographs the gallery shows him. A replaced reading drops out. The day is the local one, from
--       vehicle_photo_days, the same the day page uses. Nothing is concluded beyond the readings: a place with no new part read says so by its absence.
--       New rule floor_pan: a bought floor panel goes to interior.floor. No receipt line in the database names one yet (read on 31 December 2026).
-- Tables touched: one row added to part_installation_rules. No other row changes.
-- Contract: supabase/sql/test_vehicle_place_states.sql. Undo: supabase/rollbacks/20261231234500_vehicle_place_states_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF to_regclass('public.part_installation_rules') IS NULL THEN
    RAISE EXCEPTION 'part_installation_rules is still a list inside a function: 20261231233500 goes first';
  END IF;
  IF to_regprocedure('public.vehicle_photo_days(uuid[],date)') IS NULL THEN
    RAISE EXCEPTION 'vehicle_photo_days(uuid[],date) is missing: the day of a photograph comes from it';
  END IF;
END $guard$;

INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state)
  VALUES ('floor_pan', 950, '\yfloor (pan|panel|section|patch)s?\y', 'says a new floor panel is in', 'interior.floor', 'exterior.body.panel_replaced')
  ON CONFLICT (rule) DO NOTHING;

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
      FROM per_state s GROUP BY s.place_key, s.place, s.side)
  SELECT jsonb_build_object('version', 1, 'vehicle_id', c.id,
           'places', coalesce((SELECT jsonb_agg(jsonb_build_object('place_key', p.place_key, 'place', p.place, 'side', p.side,
               'system_key', public.photo_part_key_system(p.place_key), 'replaced_on', p.replaced_on, 'states', p.states)
               ORDER BY (p.replaced_on IS NULL), p.place COLLATE "C", p.side COLLATE "C" NULLS LAST) FROM per_place p), '[]'::jsonb),
           'limitation', 'Read from photographs: each state is what a reading says of the photographs it opens. A photograph nobody has read for this place is not counted.')
    FROM car c
$function$;
COMMENT ON FUNCTION public.vehicle_place_states(uuid) IS
  'For the car''s page: each place a bought part goes (part_installation_rules.place_key), by side, with the states its photographs show in time order (the metal''s own, then a new part in), each with its local days, the number of photographs, up to six a day to open, and the readings behind them. Only standing keyed readings, only photographs the gallery shows the caller. NULL for a car the caller may not open.';
REVOKE ALL ON FUNCTION public.vehicle_place_states(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_place_states(uuid) TO anon, authenticated, service_role;

COMMIT;
