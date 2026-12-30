-- fold_held_vin_pairs leaves a live auction board's own record alone while something still reads it.
--
-- Why: sync-live-auctions writes one vehicles row per lot URL, so a car that comes back to Bring a Trailer gets a second row
--   for the new lot. extract-bat-core reads the lot's page, finds the VIN on the car's first row and writes the lot there.
--   Nothing tied the two rows: on 2026-12-30, 82 of 524 watched lots had two. extract-bat-core now files the VIN on the
--   board's row, and that files the pair for the held-VIN reader.
-- A merge sets deleted_at on the board's row. Done too early it breaks two things, so an approved pair waits:
--   * while the lot runs: market_pulse_live_build and the watcher find the lot by this row, and the next board pass would
--     insert a new one, because its unique listing_url counts only rows that are not deleted;
--   * while the car's native close names this row as its watcher: the close header in vehicle_profile_read joins it and asks
--     for a row neither deleted nor merged. This wait ends when that reader accepts a row merged into the same car.
-- What: two conditions in the fold, before its existing ones. The verdict, the 0.90 gate and the pick are untouched, and the
--   pair stays approved, so a later lap takes it. No row changes in this file.
-- Contract: supabase/sql/test_held_vin_fold_board_record.sql
-- Undo of this file: supabase/rollbacks/20261231005300_held_vin_fold_waits_for_board_record_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure);
  v_at constant text := E'                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed\n';
  v_add constant text := $add$                  -- board_record_in_use_v1: a merge deletes the row the live board, the watcher and the close header read
                  WHEN EXISTS (SELECT 1 FROM vehicles b WHERE b.id = q.listed AND b.sale_status = 'auction_live')
                    OR EXISTS (SELECT 1 FROM monitored_auctions w WHERE w.vehicle_id = q.listed AND w.is_live) THEN 'lot still running'
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations c WHERE c.vehicle_id = q.holder AND c.kind = 'sale_result'
                    AND c.extraction_method = 'bat_public_live_v1' AND c.is_superseded IS NOT TRUE
                    AND c.vehicle_match_signals ->> 'monitor_vehicle_id' = q.listed::text) THEN 'close header reads the board record'
$add$;
BEGIN
  IF strpos(v_def, 'board_record_in_use_v1') > 0 THEN RETURN; END IF;
  IF length(v_def) - length(replace(v_def, v_at, '')) <> length(v_at) THEN
    RAISE EXCEPTION 'fold_held_vin_pairs changed since this was written; rebuild on the live body';
  END IF;
  EXECUTE replace(v_def, v_at, v_add || v_at);
END $mig$;

COMMIT;
