-- Rollback for 20261209100000_jeep_wordmark_current_check.sql
-- (Jeep's live row goes back to unverified; the guard then blocks only future writes to it)
BEGIN;
DELETE FROM public.vehicle_mark_current_checks WHERE make = 'Jeep' AND file_path = '/stacks/makes/jeep-wordmark.svg' AND captured_on = DATE '2026-12-09';
COMMIT;
