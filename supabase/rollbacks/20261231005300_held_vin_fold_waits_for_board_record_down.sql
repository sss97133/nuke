-- Undo of supabase/migrations/20261231005300_held_vin_fold_waits_for_board_record.sql.
-- Revert fileBoardRecord in extract-bat-core first, or a pair filed for a running lot can merge while it runs.
BEGIN;
SET LOCAL lock_timeout = '3s';
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure);
  v_from integer := strpos(v_def, '                  -- board_record_in_use_v1');
  v_end constant text := E'THEN ''close header reads the board record''\n';
  v_to integer := strpos(v_def, v_end);
BEGIN
  IF v_from = 0 OR v_to < v_from THEN RAISE EXCEPTION 'fold_held_vin_pairs is not the body this undo was built on'; END IF;
  EXECUTE left(v_def, v_from - 1) || substr(v_def, v_to + length(v_end));
END $mig$;
COMMIT;
