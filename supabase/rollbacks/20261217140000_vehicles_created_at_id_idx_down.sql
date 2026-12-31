-- Reverts 20261217140000_vehicles_created_at_id_idx. CONCURRENTLY, no BEGIN.
-- Cron 962 gm-truck-nomenclature-decode should be paused first (cron.alter_job(962, active := false)), or its walk
-- goes back to sorting whole created_at tie groups and timing out.
SET statement_timeout = '10min';
SET lock_timeout = '30s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_created_at_id;
RESET lock_timeout;
RESET statement_timeout;
