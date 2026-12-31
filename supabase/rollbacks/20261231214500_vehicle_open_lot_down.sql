-- Undo of 20261231214500_vehicle_open_lot.sql. The page of a car reads its auction line from vehicle_events alone again.
SET lock_timeout = '2s';
SET statement_timeout = '30s';
BEGIN;
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone together with the reader it compared with the board' WHERE key = 'open-lot-same-on-page-and-board' AND closed_at IS NULL;
DROP FUNCTION IF EXISTS public.vehicle_open_lot(uuid);
COMMIT;
