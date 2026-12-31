-- Undo of 20261224040000_vehicle_description_column_grant.sql: anon and authenticated may select vehicles.description again.
-- Run through a reviewed migration. Readers of vehicle_descriptions_read keep working either way.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
GRANT SELECT (description) ON public.vehicles TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
