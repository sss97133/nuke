-- Rollback for 20261221174700_vehicle_saved_searches_read_policy.sql: drops the public read
-- policy, restoring the #5203 state (RLS enabled, SELECT granted, no policy — non-bypassing
-- roles see zero rows). The table and its seed row are untouched.
BEGIN;
SET LOCAL lock_timeout = '5s';

DROP POLICY IF EXISTS vehicle_saved_searches_read ON public.vehicle_saved_searches;

COMMIT;
