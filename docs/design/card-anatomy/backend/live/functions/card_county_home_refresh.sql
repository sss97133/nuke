-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_county_home_refresh(p_limit integer DEFAULT 4000, p_use_ccb boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_lim integer := least(greatest(coalesce(p_limit, 4000), 1), 20000);
  v_ins integer := 0;
  v_upd integer := 0;
BEGIN
  -- 1) Seed newly-added cohort vehicles missing from card_county_vehicle_home.
  IF p_use_ccb THEN
    INSERT INTO public.card_county_vehicle_home AS x
      (vehicle_id, county_fips, probed_at, zip, zip_v, make_key, is_public_active)
    SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1,
           coalesce(lower(nullif(btrim(v.make), '')), ''),
           coalesce(
             v.is_public IS TRUE
             AND v.deleted_at IS NULL
             AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate'),
             false
           )
      FROM (
        SELECT c.vehicle_id
          FROM _ccb c
         WHERE NOT EXISTS (SELECT 1 FROM public.card_county_vehicle_home x2 WHERE x2.vehicle_id = c.vehicle_id)
         ORDER BY c.as_of DESC, c.vehicle_id
         LIMIT v_lim
      ) b
      LEFT JOIN public.vehicles v ON v.id = b.vehicle_id
      LEFT JOIN LATERAL (
        SELECT o.county_fips,
               CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                    THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
          FROM public.vehicle_location_observations o
         WHERE o.vehicle_id = b.vehicle_id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
         ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST LIMIT 1
      ) h ON true
    ON CONFLICT (vehicle_id) DO UPDATE
      SET county_fips = EXCLUDED.county_fips,
          probed_at = EXCLUDED.probed_at,
          zip = EXCLUDED.zip,
          zip_v = 1,
          make_key = EXCLUDED.make_key,
          is_public_active = EXCLUDED.is_public_active;
  ELSE
    INSERT INTO public.card_county_vehicle_home AS x
      (vehicle_id, county_fips, probed_at, zip, zip_v, make_key, is_public_active)
    SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1,
           coalesce(lower(nullif(btrim(v.make), '')), ''),
           coalesce(
             v.is_public IS TRUE
             AND v.deleted_at IS NULL
             AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate'),
             false
           )
      FROM (
        -- Wave 80C: hourly runs scan 24h cohort window (13k vs 96k rows, 3.4x faster);
        -- daily 00:xx UTC run performs full 7d safety sweep.
        SELECT c.vehicle_id
          FROM public.vehicle_card_cohort c
         WHERE c.as_of >= now() - CASE WHEN extract(hour FROM now()) = 0 THEN interval '7 days' ELSE interval '24 hours' END
           AND NOT EXISTS (SELECT 1 FROM public.card_county_vehicle_home x2 WHERE x2.vehicle_id = c.vehicle_id)
         GROUP BY c.vehicle_id
         ORDER BY max(c.as_of) DESC, c.vehicle_id
         LIMIT v_lim
      ) b
      LEFT JOIN public.vehicles v ON v.id = b.vehicle_id
      LEFT JOIN LATERAL (
        SELECT o.county_fips,
               CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                    THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
          FROM public.vehicle_location_observations o
         WHERE o.vehicle_id = b.vehicle_id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
         ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST LIMIT 1
      ) h ON true
    ON CONFLICT (vehicle_id) DO UPDATE
      SET county_fips = EXCLUDED.county_fips,
          probed_at = EXCLUDED.probed_at,
          zip = EXCLUDED.zip,
          zip_v = 1,
          make_key = EXCLUDED.make_key,
          is_public_active = EXCLUDED.is_public_active;
  END IF;
  GET DIAGNOSTICS v_ins = ROW_COUNT;

  -- 2) Re-probe stale rows directly (make_key & is_public_active are kept in sync by
  --    trg_sync_card_county_vehicle_home_attrs on public.vehicles, so no vehicles join needed).
  IF v_ins < v_lim THEN
    WITH stale AS (
      SELECT x2.vehicle_id
        FROM public.card_county_vehicle_home x2
       -- W78B (2026-12-23): 7-day re-probe window (was 24h, which re-probed 48k vehicles/day across vehicle_location_observations)
       WHERE (x2.zip_v < 1 OR x2.probed_at < now() - interval '7 days')
         AND EXISTS (SELECT 1 FROM public.vehicle_card_cohort c WHERE c.vehicle_id = x2.vehicle_id)
       ORDER BY x2.zip_v, x2.probed_at NULLS FIRST
       LIMIT (v_lim - v_ins)
    ),
    probed AS (
      SELECT s.vehicle_id, h.county_fips, h.zip
        FROM stale s
        LEFT JOIN LATERAL (
          SELECT o.county_fips,
                 CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                      THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
            FROM public.vehicle_location_observations o
           WHERE o.vehicle_id = s.vehicle_id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
           ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST LIMIT 1
        ) h ON true
    )
    UPDATE public.card_county_vehicle_home x
       SET county_fips = p.county_fips,
           zip = p.zip,
           probed_at = now(),
           zip_v = 1
      FROM probed p
     WHERE x.vehicle_id = p.vehicle_id;
    GET DIAGNOSTICS v_upd = ROW_COUNT;
  END IF;

  RETURN v_ins + v_upd;
END;
$function$
