-- Revert 20261126105000_vehicle_observation_private_shapes.sql: drop the RESTRICTIVE policy and its rule table; deep
-- reading copies are again readable directly wherever vo_authenticated_read admits them.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
DROP POLICY IF EXISTS vo_private_shape_read ON public.vehicle_observations;
DROP TABLE IF EXISTS public.vehicle_observation_private_shapes;
DROP FUNCTION IF EXISTS public.vehicle_observation_private_shapes_reader_check();
COMMIT;
