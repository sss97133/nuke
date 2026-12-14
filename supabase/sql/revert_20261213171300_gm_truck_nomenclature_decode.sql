-- Revert of 20261213171300_gm_truck_nomenclature_decode.sql. Not run by CI; ship it as a migration if the fold must stop.
-- It stops the job and removes the functions. The derived rows (source 'gm_truck_decode_v1'), the added columns and the
-- truck_* rule rows are kept: they are read by nothing else and removing rows is a separate decision.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'gm-truck-nomenclature-decode';
DROP FUNCTION IF EXISTS public.gm_truck_nomenclature_tick_run_v1(integer, integer);  -- 20261213204100
DROP FUNCTION IF EXISTS public.gm_truck_tick_record_v1(jsonb);                       -- 20261213204100
DROP FUNCTION IF EXISTS public.gm_truck_nomenclature_tick_v1(integer, integer);
DROP FUNCTION IF EXISTS public.gm_truck_decode_v1(integer, text, text, text, text);
DROP FUNCTION IF EXISTS public.gm_truck_rules_version_v1();
-- to retire the rules without deleting them:
--   UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id WHERE rule_key LIKE 'truck\_%' AND superseded_at IS NULL;
COMMIT;
