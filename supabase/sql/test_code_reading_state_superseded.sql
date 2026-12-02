-- Contract for 20261201204000_code_reading_state_superseded (empty disposable PG17).
-- The pre-fix check allows only active|reverted; after the migration, superseded is accepted
-- and a fourth state is still rejected. Revert restores the narrower check only after no
-- superseded row remains (applied producer runs must be reverted first).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_code_readings (
  id uuid PRIMARY KEY,
  vehicle_id uuid REFERENCES public.vehicles(id),
  kind text,
  code text,
  state text NOT NULL,
  CONSTRAINT vehicle_code_readings_state_check
    CHECK (state = ANY (ARRAY['active'::text, 'reverted'::text]))
);
INSERT INTO public.vehicles (id) VALUES ('10000000-0000-0000-0000-000000000001');
INSERT INTO public.vehicle_code_readings (id, vehicle_id, kind, code, state)
VALUES ('c0000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'trans_model', 'M22', 'active');

DO $$ BEGIN
  UPDATE public.vehicle_code_readings SET state = 'superseded'
   WHERE id = 'c0000000-0000-0000-0000-000000000001';
  RAISE EXCEPTION 'pre-fix check should reject superseded';
EXCEPTION WHEN check_violation THEN
  NULL;
END $$;

\ir ../migrations/20261201204000_code_reading_state_superseded.sql
\ir ../migrations/20261201204000_code_reading_state_superseded.sql

UPDATE public.vehicle_code_readings SET state = 'superseded'
 WHERE id = 'c0000000-0000-0000-0000-000000000001';
DO $$ BEGIN
  ASSERT (SELECT state FROM public.vehicle_code_readings
           WHERE id = 'c0000000-0000-0000-0000-000000000001') = 'superseded',
    'superseded is allowed after the migration';
END $$;

DO $$ BEGIN
  UPDATE public.vehicle_code_readings SET state = 'retired'
   WHERE id = 'c0000000-0000-0000-0000-000000000001';
  RAISE EXCEPTION 'retired should still be rejected';
EXCEPTION WHEN check_violation THEN
  NULL;
END $$;

-- Narrowing the check while a superseded row is live must fail, which is why
-- applied producer runs have to be reverted first.
-- A PL/pgSQL exception rolls back the whole DO block, including the DROP, so
-- the ADD has to run in an inner subtransaction; otherwise the handler tries
-- to re-add a constraint that is still there.
DO $$ BEGIN
  ALTER TABLE public.vehicle_code_readings DROP CONSTRAINT IF EXISTS vehicle_code_readings_state_check;
  BEGIN
    ALTER TABLE public.vehicle_code_readings
      ADD CONSTRAINT vehicle_code_readings_state_check
      CHECK (state = ANY (ARRAY['active'::text, 'reverted'::text]));
    RAISE EXCEPTION 'narrow check should fail while a superseded row remains';
  EXCEPTION WHEN check_violation THEN
    -- Only the inner ADD rolled back; the DROP remains. Put the wide check back.
    ALTER TABLE public.vehicle_code_readings
      ADD CONSTRAINT vehicle_code_readings_state_check
      CHECK (state = ANY (ARRAY['active'::text, 'reverted'::text, 'superseded'::text]));
  END;
END $$;

UPDATE public.vehicle_code_readings SET state = 'active'
 WHERE id = 'c0000000-0000-0000-0000-000000000001';
\ir revert_20261201204000_code_reading_state_superseded.sql

DO $$ BEGIN
  UPDATE public.vehicle_code_readings SET state = 'superseded'
   WHERE id = 'c0000000-0000-0000-0000-000000000001';
  RAISE EXCEPTION 'superseded should be rejected after revert';
EXCEPTION WHEN check_violation THEN
  NULL;
END $$;
