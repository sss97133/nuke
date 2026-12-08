-- Rollback of 20261208121535: remove the junk-VIN guard trigger and its function. Rows it rejected stay rejected
-- (their prior state is in /workspace/cron-audit/backup_vin_guard_v1_20261208.json on the ops box).
DROP TRIGGER IF EXISTS field_evidence_vin_guard ON public.field_evidence;
DROP FUNCTION IF EXISTS public.field_evidence_vin_guard();
