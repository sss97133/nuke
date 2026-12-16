-- Rollback of 20261215170300_listing_identity_history.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DROP TRIGGER IF EXISTS trg_zz_listing_identity_history ON public.vehicles;
DROP FUNCTION IF EXISTS public.trg_vehicle_listing_identity_history();
COMMIT;
