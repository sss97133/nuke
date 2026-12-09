-- rollback of 20261209270000_synthetic_specs_v1.sql (drops only the objects it created; nothing else reads them)
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP TABLE IF EXISTS public.vehicle_synthetic_specs;
DROP FUNCTION IF EXISTS public.vehicle_synthetic_specs_gate();
DROP TABLE IF EXISTS public.engine_spec_reference;
DROP TABLE IF EXISTS public.synthetic_spec_accuracy;
DROP TABLE IF EXISTS public.synthetic_spec_models;
COMMIT;
