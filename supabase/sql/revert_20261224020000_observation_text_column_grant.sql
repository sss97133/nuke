-- Undo of 20261224020000_observation_text_column_grant.sql: anon and authenticated get the table-wide SELECT back.
-- Run through a reviewed migration. Readers of vehicle_observations_read keep working either way.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
REVOKE SELECT ON public.vehicle_observations FROM anon, authenticated;
GRANT SELECT ON public.vehicle_observations TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
