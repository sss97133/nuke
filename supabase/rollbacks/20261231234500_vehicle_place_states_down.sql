-- Undo of 20261231234500_vehicle_place_states: the reader goes, and the rule it added.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.vehicle_place_states(uuid);
DELETE FROM public.part_installation_rules WHERE rule = 'floor_pan';
COMMIT;
