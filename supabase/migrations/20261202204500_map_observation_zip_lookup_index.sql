-- Select public-search candidates by the county and ZIP of a recorded observation.
-- The index carries no point coordinates. Public vehicle visibility, retained photo
-- evidence, and any selected auction-close window remain reader responsibilities.
-- Autocommit is required. The migration uses the existing CI maintenance session,
-- preserves a shorter caller limit and never changes the public reader's 5s limit.
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
    OR current_setting('statement_timeout')::interval > interval '120 seconds' THEN '120s'
    ELSE current_setting('statement_timeout') END, false);
SELECT set_config('lock_timeout', CASE WHEN current_setting('lock_timeout')::interval = interval '0'
    OR current_setting('lock_timeout')::interval > interval '45 seconds' THEN '45s'
    ELSE current_setting('lock_timeout') END, false);

DO $preflight$
DECLARE
  target oid := to_regclass('public.idx_vlo_county_search_zip_vehicle');
  source_rel regclass := 'public.vehicle_location_observations'::regclass;
BEGIN
  IF EXISTS (
    SELECT FROM (VALUES ('vehicle_id','uuid'),('county_fips','text'),('zcta','text'),
                        ('postal_code','text'),('source_type','text'),('confidence','real')) expected(name, type_name)
    WHERE NOT EXISTS (SELECT FROM pg_attribute a WHERE a.attrelid = source_rel AND a.attname = expected.name
                      AND NOT a.attisdropped AND a.atttypid = to_regtype(expected.type_name))
  ) THEN
    RAISE EXCEPTION 'ZIP lookup source columns changed';
  END IF;
  IF target IS NOT NULL AND NOT EXISTS (
    SELECT FROM pg_index WHERE indexrelid = target AND indrelid = source_rel
      AND md5(pg_get_indexdef(target)) = 'dabb835ed395689873b0abf7e96cad34'
  ) THEN
    RAISE EXCEPTION 'Different object already uses the ZIP lookup index name';
  END IF;
  IF target IS NULL OR NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = target AND indisvalid AND indisready AND indislive) THEN
    IF EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = source_rel)
       OR EXISTS (SELECT FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid()
         AND backend_type = 'client backend' AND (backend_xmin IS NOT NULL OR backend_xid IS NOT NULL)
         AND xact_start < now() - interval '90 seconds') THEN
      RAISE EXCEPTION 'Wait for the active index build or old database transaction before building the ZIP lookup';
    END IF;
  END IF;
END
$preflight$;

-- A timed-out concurrent build can leave an invalid index. On retry, remove only
-- this exact definition on this source, and only after its builder has exited.
SELECT 'DROP INDEX CONCURRENTLY public.idx_vlo_county_search_zip_vehicle'
WHERE EXISTS (SELECT FROM pg_index i
  WHERE i.indexrelid = to_regclass('public.idx_vlo_county_search_zip_vehicle')
    AND i.indrelid = 'public.vehicle_location_observations'::regclass AND NOT i.indisvalid
    AND md5(pg_get_indexdef(i.indexrelid)) = 'dabb835ed395689873b0abf7e96cad34')
  AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_location_observations'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vlo_county_search_zip_vehicle
  ON public.vehicle_location_observations (county_fips, (
    CASE
      WHEN source_type <> 'exif' AND btrim(postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN
        CASE WHEN nullif(btrim(zcta), '') IS NULL OR zcta = left(btrim(postal_code), 5)
             THEN left(btrim(postal_code), 5) END
      WHEN zcta ~ '^[0-9]{5}$' THEN zcta
    END
  ), vehicle_id)
  WHERE county_fips ~ '^[0-9]{5}$' AND confidence >= 0.5 AND source_type <> 'sighting'
    AND (postal_code IS NOT NULL OR zcta IS NOT NULL);

DO $verify$
DECLARE
  target oid := to_regclass('public.idx_vlo_county_search_zip_vehicle');
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = target
    AND indrelid = 'public.vehicle_location_observations'::regclass AND indisvalid AND indisready AND indislive
    AND md5(pg_get_indexdef(target)) = 'dabb835ed395689873b0abf7e96cad34') THEN
    RAISE EXCEPTION 'ZIP lookup index is missing, invalid or different from the reviewed definition';
  END IF;
END
$verify$;
