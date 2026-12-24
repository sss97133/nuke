-- fold_short_serial_pairs: its page of approved pairs comes from an index of those pairs, as fold_held_vin_pairs' does.
--
-- FAULT. The page is found through idx_merge_proposals_status, which holds every approved row of every lane. The
-- held-VIN lane has an index of its own approved pairs (idx_merge_proposals_held_vin_approved); this lane has none.
-- MEASURED, production, read-only, 2026-12-24 22:04Z to 22:15Z, the SELECT alone, never the fold:
--   the page        1,736 blocks and 5,986 rows of other lanes discarded, for 0 pairs; 448 ms cold, 6.6 ms warm
--   the whole call  42 calls, mean 6,689 ms, about 137,000 blocks touched and 6,540 read each (pg_stat_statements)
-- SIZE. The page is about 1% of the blocks a call touches. The rest is the merges themselves (merge_into_primary and the
-- triggers it fires), which this file does not change. Do not expect the call's mean time to move much.
--
-- FIX. One partial index with the page's own conditions. The function, its checks and its order are unchanged; the guard
-- stops this file if the live body is not the one those conditions were read from. The build reads merge_proposals once
-- (about 313,000 rows, 24,900 blocks) and holds off writes to it meanwhile.
-- Undo: supabase/sql/revert_20261225013000_short_serial_approved_index.sql
-- Contract: supabase/sql/test_short_serial_approved_index.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE v_md5 text;
BEGIN
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = 'public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure;
  IF v_md5 IS DISTINCT FROM '25ba61d3be04571355d922cbaf7808ed' THEN
    RAISE EXCEPTION 'fold_short_serial_pairs is not the body this index was made for (md5 %)', v_md5;
  END IF;
END
$guard$;

CREATE INDEX IF NOT EXISTS idx_merge_proposals_short_serial_approved ON public.merge_proposals (id)
  WHERE status = 'approved' AND detection_source = 'short_serial_v1' AND ai_decision = 'MERGE' AND ai_verified;

COMMIT;
