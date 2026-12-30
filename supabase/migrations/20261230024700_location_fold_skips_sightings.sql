-- A car row's point is a stated place (a town, a listing's own point), never where one of its photos was taken.
--
-- Defect: 20261116001000 keeps 'exif' rows out of the folds that fill vehicles.gps_latitude and gps_longitude, because a photo's
--   point is where its owner lives or works. The older photo rows, source_type 'sighting' (one load, 2026-03-10), were not excluded.
-- Change: the three folds skip both kinds. A row that holds a sighting's point gets the centre of the town it states, or none; the
--   point it held is kept in superseded_rows, and the sighting stays as it is.
--   fold_vehicle_location_from_observation_stmt serves trg_fold_vehicle_location in production and was in no migration; its text
--   is recorded here, unchanged but for the one line.
-- Tables changed: vehicles (gps_latitude and gps_longitude of those rows), superseded_rows (one row each).
-- Undo: 20261116001000 holds the two earlier folds; the points are in superseded_rows under this file's name.
-- Contract: supabase/sql/test_photo_gps_location_admission.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.fold_vehicle_location_from_observation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_point boolean := NEW.latitude IS NOT NULL AND NEW.longitude IS NOT NULL
                     AND COALESCE(NEW."precision", '') NOT IN ('region', 'country');
BEGIN
  IF NEW.source_type IN ('exif', 'sighting') THEN
    RETURN NULL;
  END IF;
  UPDATE public.vehicles v
     SET city          = COALESCE(NULLIF(v.city, ''), NULLIF(NEW.city, '')),
         state         = COALESCE(NULLIF(v.state, ''), NULLIF(NEW.region_code, '')),
         zip_code      = COALESCE(NULLIF(v.zip_code, ''), NULLIF(NEW.postal_code, '')),
         gps_latitude  = CASE WHEN v_point THEN COALESCE(v.gps_latitude, NEW.latitude) ELSE v.gps_latitude END,
         gps_longitude = CASE WHEN v_point THEN COALESCE(v.gps_longitude, NEW.longitude) ELSE v.gps_longitude END
   WHERE v.id = NEW.vehicle_id
     AND (   (COALESCE(v.city, '') = ''     AND COALESCE(NEW.city, '') <> '')
          OR (COALESCE(v.state, '') = ''    AND COALESCE(NEW.region_code, '') <> '')
          OR (COALESCE(v.zip_code, '') = '' AND COALESCE(NEW.postal_code, '') <> '')
          OR (v_point AND (v.gps_latitude IS NULL OR v.gps_longitude IS NULL)));
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- the observation is the record; a failed fold must never refuse it
  RAISE WARNING 'fold_vehicle_location_from_observation % : %', NEW.id, SQLERRM;
  RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_vehicle_location_from_observation_stmt()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  WITH ranked AS (
    SELECT
      n.vehicle_id,
      NULLIF(n.city, '') AS city,
      NULLIF(n.region_code, '') AS state,
      NULLIF(n.postal_code, '') AS zip_code,
      CASE WHEN n.latitude IS NOT NULL AND n.longitude IS NOT NULL
            AND COALESCE(n."precision", '') NOT IN ('region', 'country')
           THEN n.latitude END AS lat,
      CASE WHEN n.latitude IS NOT NULL AND n.longitude IS NOT NULL
            AND COALESCE(n."precision", '') NOT IN ('region', 'country')
           THEN n.longitude END AS lng,
      n.id
    FROM new_rows n
    WHERE n.vehicle_id IS NOT NULL
      AND COALESCE(n.confidence, 1::real) >= 0.5::double precision
      AND COALESCE(n.source_type, '') NOT IN ('exif', 'sighting')
  ), agg AS (
    SELECT
      vehicle_id,
      (array_agg(city ORDER BY id) FILTER (WHERE city IS NOT NULL))[1] AS city,
      (array_agg(state ORDER BY id) FILTER (WHERE state IS NOT NULL))[1] AS state,
      (array_agg(zip_code ORDER BY id) FILTER (WHERE zip_code IS NOT NULL))[1] AS zip_code,
      (array_agg(lat ORDER BY id) FILTER (WHERE lat IS NOT NULL AND lng IS NOT NULL))[1] AS lat,
      (array_agg(lng ORDER BY id) FILTER (WHERE lat IS NOT NULL AND lng IS NOT NULL))[1] AS lng
    FROM ranked
    GROUP BY vehicle_id
  )
  UPDATE public.vehicles v
     SET city          = COALESCE(NULLIF(v.city, ''), a.city),
         state         = COALESCE(NULLIF(v.state, ''), a.state),
         zip_code      = COALESCE(NULLIF(v.zip_code, ''), a.zip_code),
         gps_latitude  = COALESCE(v.gps_latitude, a.lat),
         gps_longitude = COALESCE(v.gps_longitude, a.lng)
    FROM agg a
   WHERE v.id = a.vehicle_id
     AND (   (COALESCE(v.city, '') = ''     AND a.city IS NOT NULL)
          OR (COALESCE(v.state, '') = ''    AND a.state IS NOT NULL)
          OR (COALESCE(v.zip_code, '') = '' AND a.zip_code IS NOT NULL)
          OR ((v.gps_latitude IS NULL OR v.gps_longitude IS NULL) AND a.lat IS NOT NULL AND a.lng IS NOT NULL));

  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- the observation is the record; a failed fold must never refuse it
  RAISE WARNING 'fold_vehicle_location_from_observation_stmt: %', SQLERRM;
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fold_vehicle_locations_from_observations(p_after uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200)
RETURNS TABLE (last_id uuid, scanned integer, updated integer)
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH b AS (
    SELECT o.id, o.vehicle_id, o.city, o.region_code, o.postal_code, o.latitude, o.longitude, o."precision", o.observed_at,
           o.source_type
    FROM public.vehicle_location_observations o
    WHERE o.id > COALESCE(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
      AND o.vehicle_id IS NOT NULL AND COALESCE(o.confidence, 1) >= 0.5
    ORDER BY o.id
    LIMIT LEAST(GREATEST(p_limit, 1), 1000)
  ), s AS (
    SELECT DISTINCT ON (vehicle_id) vehicle_id, city, region_code, postal_code, latitude, longitude,
           (latitude IS NOT NULL AND longitude IS NOT NULL AND COALESCE("precision", '') NOT IN ('region', 'country')) AS has_point
    FROM b
    WHERE COALESCE(source_type, '') NOT IN ('exif', 'sighting')
    ORDER BY vehicle_id, observed_at DESC NULLS LAST, id DESC
  ), u AS (
    UPDATE public.vehicles v
       SET city          = COALESCE(NULLIF(v.city, ''), NULLIF(s.city, '')),
           state         = COALESCE(NULLIF(v.state, ''), NULLIF(s.region_code, '')),
           zip_code      = COALESCE(NULLIF(v.zip_code, ''), NULLIF(s.postal_code, '')),
           gps_latitude  = CASE WHEN s.has_point THEN COALESCE(v.gps_latitude, s.latitude) ELSE v.gps_latitude END,
           gps_longitude = CASE WHEN s.has_point THEN COALESCE(v.gps_longitude, s.longitude) ELSE v.gps_longitude END
      FROM s
     WHERE v.id = s.vehicle_id
       AND (   (COALESCE(v.city, '') = ''     AND COALESCE(s.city, '') <> '')
            OR (COALESCE(v.state, '') = ''    AND COALESCE(s.region_code, '') <> '')
            OR (COALESCE(v.zip_code, '') = '' AND COALESCE(s.postal_code, '') <> '')
            OR (s.has_point AND (v.gps_latitude IS NULL OR v.gps_longitude IS NULL)))
    RETURNING 1
  )
  SELECT (SELECT id FROM b ORDER BY id DESC LIMIT 1), (SELECT count(*)::integer FROM b), (SELECT count(*)::integer FROM u);
$function$;

REVOKE ALL ON FUNCTION public.fold_vehicle_location_from_observation(), public.fold_vehicle_location_from_observation_stmt(),
  public.fold_vehicle_locations_from_observations(uuid, integer) FROM PUBLIC, anon, authenticated;

-- 0.0005 degree is about 50 m: the row's point is that photo's.
WITH held AS MATERIALIZED (
  SELECT DISTINCT v.id, v.gps_latitude, v.gps_longitude, v.city, v.state
    FROM (SELECT DISTINCT o.vehicle_id, o.latitude, o.longitude FROM public.vehicle_location_observations o
           WHERE o.source_type = 'sighting' AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL) o
    JOIN public.vehicles v ON v.id = o.vehicle_id
     AND abs(v.gps_latitude - o.latitude) < 0.0005 AND abs(v.gps_longitude - o.longitude) < 0.0005
), kept AS (
  INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
  SELECT 'vehicles', h.id,
         jsonb_build_object('field', 'gps_point', 'value', jsonb_build_object('gps_latitude', h.gps_latitude, 'gps_longitude', h.gps_longitude)),
         '20261230024700_location_fold_skips_sightings',
         jsonb_build_object('type', 'rule', 'ref', 'public.fold_vehicle_locations_from_observations(uuid,integer)', 'title', 'A photo point is not a car''s place'),
         'The row holds a stated place; where a photo was taken stays on its sighting.'
    FROM held h
)
UPDATE public.vehicles v
   SET gps_latitude = t.latitude, gps_longitude = t.longitude
  FROM held h
  LEFT JOIN LATERAL (
    SELECT c.latitude, c.longitude FROM public.city_geocode_lookup c
     WHERE lower(c.city) = lower(btrim(h.city)) AND c.state = upper(btrim(h.state)) ORDER BY c.city LIMIT 1
  ) t ON true
 WHERE v.id = h.id AND (t.latitude, t.longitude) IS DISTINCT FROM (h.gps_latitude, h.gps_longitude);
COMMIT;
