-- Undo of 20261225013000: drops the index. fold_short_serial_pairs goes back to finding its page by status alone; no
-- answer changes. Apply as a migration through CI, never by hand.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '10s';
DROP INDEX IF EXISTS public.idx_merge_proposals_short_serial_approved;
COMMIT;
