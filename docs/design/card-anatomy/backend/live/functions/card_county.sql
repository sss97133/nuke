-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_county(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, lower(nullif(btrim(v.make), '')) AS make_key, nullif(btrim(v.make), '') AS make
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL
  ), h AS (
    -- The listing's own place first; a photo's GPS gives the county only, never its ZIP.
    SELECT o.county_fips, o.county_name, o.region_code, o.source_platform, o.source_type, o.observed_at,
           CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
      FROM public.vehicle_location_observations o, v
     WHERE o.vehicle_id = v.id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
     ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST
     LIMIT 1
  )
  SELECT jsonb_build_object(
    'vehicle_id', v.id,
    'county_fips', h.county_fips,
    'county_name', h.county_name,
    'region_code', h.region_code,
    'zip', h.zip,
    'located_by', h.source_platform,
    'located_kind', h.source_type,
    'located_at', h.observed_at,
    'make', v.make,
    'all_makes', (SELECT to_jsonb(a) - 'county_fips' - 'make_key' - 'run_id' FROM public.card_county_stats a
                   WHERE a.county_fips = h.county_fips AND a.make_key = ''),
    'same_make', (SELECT to_jsonb(m) - 'county_fips' - 'make_key' - 'run_id' - 'zips' FROM public.card_county_stats m
                   WHERE m.county_fips = h.county_fips AND m.make_key = v.make_key)
  )
  FROM v LEFT JOIN h ON true
$function$
