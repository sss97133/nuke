-- Undo of supabase/migrations/20261231005300_held_vin_fold_waits_for_board_record.sql.
-- extract-bat-core stops filing by itself: board_record_pair_ready is gone. Pairs it filed before keep their proposals, and one
-- whose lot still runs can then merge while it runs. Pause cron fold-held-vin-pairs first if any are approved.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.board_record_pair_ready();
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure);
  v_from integer := strpos(v_def, '                  -- running_lot_waits_v1');
  v_end constant text := E'THEN ''lot still running''\n';
  v_to integer := strpos(v_def, v_end);
BEGIN
  IF v_from = 0 OR v_to < v_from THEN RAISE EXCEPTION 'fold_held_vin_pairs is not the body this undo was built on'; END IF;
  EXECUTE left(v_def, v_from - 1) || substr(v_def, v_to + length(v_end));
END $mig$;
COMMIT;
