-- Revert 20261201204000_code_reading_state_superseded.
-- Call code_reading_non_asserted_retire_revert_v1(run_id) for every applied run first,
-- so no live row still has state='superseded'.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.vehicle_code_readings DROP CONSTRAINT IF EXISTS vehicle_code_readings_state_check;
ALTER TABLE public.vehicle_code_readings
  ADD CONSTRAINT vehicle_code_readings_state_check
  CHECK (state = ANY (ARRAY['active'::text, 'reverted'::text]));

COMMIT;
