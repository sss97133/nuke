-- fold_held_vin_pairs leaves a live auction board's own record alone while its lot runs, and extract-bat-core can ask whether it does.
--
-- Why: sync-live-auctions writes one vehicles row per lot URL, so a car that comes back to Bring a Trailer gets a second row
--   for the new lot. extract-bat-core reads the lot's page, finds the VIN on the car's first row and writes the lot there.
--   No merge pair was filed for the two: on 2026-12-30, 82 of 524 watched lots had two rows. extract-bat-core now files the
--   VIN on the board's row, and that files the pair for the held-VIN reader.
-- A merge sets deleted_at on the board's row. While the lot runs, market_pulse_live_build and the watcher find the lot by that
--   row, and the next board pass would insert a new one, because its unique listing_url counts only rows that are not deleted.
-- What: (1) one condition in the fold, before its existing ones: an approved pair waits while the listed row reads auction_live
--   or is still watched, and for 24 hours after the watcher's end time. Bidding can run past the stated end, and for those 24
--   hours bat_live_pull_run may put a watcher that the clock retired back on the schedule. The verdict, the 0.90 gate and the pick are untouched and the pair stays approved, so a later lap takes it.
--   (2) board_record_pair_ready() says whether a pair filed now is safe: that condition is in the installed fold, and the close
--   header reads a merged record (merged_tracker_v1 in vehicle_profile_read, 20261231005310). extract-bat-core files nothing
--   until it says true, so the function, this file and that one may go live in any order, and undoing either stops the filing.
-- No row changes in this file.
-- Contract: supabase/sql/test_held_vin_fold_board_record.sql
-- Undo of this file: supabase/rollbacks/20261231005300_held_vin_fold_waits_for_board_record_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure);
  v_at constant text := E'                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed\n';
  v_add constant text := $add$                  -- running_lot_waits_v1: a merge deletes the row the live board and the watcher find the lot by
                  WHEN EXISTS (SELECT 1 FROM vehicles b WHERE b.id = q.listed AND b.sale_status = 'auction_live')
                    OR EXISTS (SELECT 1 FROM monitored_auctions w WHERE w.vehicle_id = q.listed
                         AND (w.is_live OR w.auction_end_time > now() - interval '24 hours')) THEN 'lot still running'
$add$;
BEGIN
  IF strpos(v_def, 'running_lot_waits_v1') > 0 THEN RETURN; END IF;
  IF length(v_def) - length(replace(v_def, v_at, '')) <> length(v_at) THEN
    RAISE EXCEPTION 'fold_held_vin_pairs changed since this was written; rebuild on the live body';
  END IF;
  EXECUTE replace(v_def, v_at, v_add || v_at);
END $mig$;

CREATE OR REPLACE FUNCTION public.board_record_pair_ready()
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $f$
  SELECT coalesce((SELECT strpos(p.prosrc, 'running_lot_waits_v1') > 0 FROM pg_catalog.pg_proc p
                    WHERE p.oid = to_regprocedure('public.fold_held_vin_pairs(boolean,integer,uuid)')), false)
     AND coalesce((SELECT strpos(p.prosrc, 'merged_tracker_v1') > 0 FROM pg_catalog.pg_proc p
                    WHERE p.oid = to_regprocedure('public.vehicle_profile_read(uuid)')), false)
$f$;
COMMENT ON FUNCTION public.board_record_pair_ready() IS
  'True when a merge pair may be filed for a relisted lot''s board record: the installed fold_held_vin_pairs waits for running lots, and the installed vehicle_profile_read reads a merged watcher record. Asked by extract-bat-core before it files. Migration 20261231005300.';
REVOKE ALL ON FUNCTION public.board_record_pair_ready() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.board_record_pair_ready() TO service_role;

COMMIT;
