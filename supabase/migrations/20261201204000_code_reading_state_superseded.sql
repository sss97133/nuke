-- code_reading_state_superseded (20261201204000): allow state='superseded' on vehicle_code_readings.
--
-- WHY. 20261201202000's code_reading_non_asserted_retire_v1 soft-retires non-asserted readings by
-- setting state='superseded' (never DELETE). Production's vehicle_code_readings_state_check only
-- allows 'active' and 'reverted', so the first stored producer batch failed with 23514 and rolled
-- back. The contract stub had no check, so the existing test did not catch this.
--
-- WHAT. Restate the check as active | reverted | superseded. No producer run.
-- REVERT: supabase/sql/revert_20261201204000_code_reading_state_superseded.sql
-- Contract: supabase/sql/test_code_reading_state_superseded.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';

ALTER TABLE public.vehicle_code_readings DROP CONSTRAINT IF EXISTS vehicle_code_readings_state_check;
ALTER TABLE public.vehicle_code_readings
  ADD CONSTRAINT vehicle_code_readings_state_check
  CHECK (state = ANY (ARRAY['active'::text, 'reverted'::text, 'superseded'::text]));

COMMIT;
