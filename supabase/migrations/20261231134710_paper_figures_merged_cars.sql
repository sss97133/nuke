-- retire_paper_figures also takes a car that was merged into another one.
--
-- WHY. The writer of 20261231064500 leaves a car alone that a stranger does not read, and asked that as "public and not deleted". A car merged into another one is marked
--   deleted and still answers a stranger: vehicle_publicly_readable, the function the read rule of vehicles asks, says so. The writer now asks the same function.
-- One line of the live text changes; it is looked for first, and nothing changes when it is not there exactly once. No car changes when this is applied.
-- UNDO: supabase/rollbacks/20261231134710_paper_figures_merged_cars_down.sql.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  c_old constant text := 'IF v_car.is_public IS NOT TRUE OR v_car.deleted_at IS NOT NULL THEN';
  c_new constant text := 'IF NOT public.vehicle_publicly_readable(v_car.is_public, v_car.deleted_at, v_car.merged_into_vehicle_id) THEN';
  v_def text := pg_get_functiondef('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)'::regprocedure);
BEGIN
  IF position(c_new IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) <> length(c_old) THEN RAISE EXCEPTION 'retire_paper_figures: the line that asks whether a stranger reads the car is not there once'; END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;
