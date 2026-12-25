-- vehicle_location_observations: a county's ZIP-stamped rows in vehicle order.
--
-- Why: map_zip_counts (the iPhone map's ZIP colors, one county a call) read every row of the county from the table and
-- threw most away. Maricopa on a cold disk: 67,371 rows and 29,671 disk pages read to keep 20,943 rows; the call took
-- 17.1 s, past the 15 s limit for signed-out visitors, and 0.36 s when repeated (EXPLAIN ANALYZE, 2026-12-25).
--
-- What: partial on the reader's own row rule, so only rows it counts are stored; the ZIP text travels in the index. Rows
-- are in vehicle_id order inside a county, so the vehicle lookups that follow walk their index forward instead of at
-- random. The rule must stay the same expressions as in map_zip_counts or the index stops applying; the contract checks.
--
-- Build: CONCURRENTLY, on a table of about 1.49M rows; reads and writes continue. If it is interrupted, the check below
-- names the INVALID index; drop it CONCURRENTLY and re-run.
-- Contract: supabase/sql/test_map_zip_counts_covering_indexes.sql
-- Undo: supabase/rollbacks/20261225100000_vlo_county_zip_counts_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vlo_county_vehicle_zip_cov
  ON public.vehicle_location_observations (county_fips, vehicle_id)
  INCLUDE (postal_code)
  WHERE county_fips IS NOT NULL AND confidence >= 0.5 AND source_type <> 'sighting'
    AND btrim(postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$';

-- An interrupted concurrent build leaves an INVALID index that IF NOT EXISTS would then skip.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vlo_county_vehicle_zip_cov'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vlo_county_vehicle_zip_cov; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vlo_county_vehicle_zip_cov IS
  'A county''s observations with a usable postal code, in vehicle order, carrying the code. Serves map_zip_counts without reading the table.';

RESET lock_timeout;
RESET statement_timeout;
