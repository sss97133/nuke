-- Rollback for 20261209110000_browser_current_mark_checks.sql
BEGIN;
DELETE FROM public.vehicle_mark_current_checks
WHERE make IN ('Honda','Porsche','Jaguar') AND captured_on = DATE '2026-12-09' AND method LIKE '%headless Chrome%';
COMMIT;
