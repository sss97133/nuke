-- vehicles: index on (created_at, id) for keyset walks in creation order.
--
-- WHY. Cron 962 gm-truck-nomenclature-decode (gm_truck_nomenclature_tick_v1) walks vehicles with
-- (created_at, id) > cursor ORDER BY created_at, id, but vehicles only had idx_vehicles_created_at (created_at).
-- The Feb 6 2026 bulk import left dozens of ~9k-row created_at tie groups (e.g. 16:52:05.594855 = 8,824 rows), so
-- each tick heap-read and sorted a whole tie group: 11 rows walked per tick, 25 s timeouts, and 962 was paused at
-- 11:26 AST on 2026-12-17. Cron 820 card-numbers uses the same walk shape.
-- WHAT. btree (created_at, id), so the walk reads in cursor order and stops at its LIMIT.
-- CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts, never 0. Two passes over vehicles (309k blocks
-- each). A failed build leaves an invalid index; a re-run drops it first. IF NOT EXISTS alone would keep an
-- invalid leftover, so the drop comes before the build. The drop is skipped while another build runs on vehicles.
-- Revert: supabase/rollbacks/20261217140000_vehicles_created_at_id_idx_down.sql.
SET statement_timeout = '10min';
SET lock_timeout = '30s';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_vehicles_created_at_id') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicles'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_created_at_id ON public.vehicles (created_at, id);

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_created_at_id')
                 AND indisvalid AND indisready) THEN
    RAISE EXCEPTION 'idx_vehicles_created_at_id is not valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.idx_vehicles_created_at_id IS
  'vehicles by (created_at, id): keyset walks in creation order across created_at tie groups (gm_truck_nomenclature_tick_v1, card_numbers_run). Built CONCURRENTLY by 20261217140000.';

RESET lock_timeout;
RESET statement_timeout;
