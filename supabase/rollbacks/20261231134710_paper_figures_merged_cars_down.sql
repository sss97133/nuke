-- Undo of 20261231134710_paper_figures_merged_cars.sql: the writer leaves a merged car alone again. What it took off one stays in superseded_rows.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $undo$
DECLARE
  c_old constant text := 'IF v_car.is_public IS NOT TRUE OR v_car.deleted_at IS NOT NULL THEN';
  c_new constant text := 'IF NOT public.vehicle_publicly_readable(v_car.is_public, v_car.deleted_at, v_car.merged_into_vehicle_id) THEN';
  v_oid oid := to_regprocedure('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)');
BEGIN
  IF v_oid IS NOT NULL AND position(c_new IN pg_get_functiondef(v_oid)) > 0 THEN EXECUTE replace(pg_get_functiondef(v_oid), c_new, c_old); END IF;
END $undo$;
