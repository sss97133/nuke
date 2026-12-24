-- bat_live_pull_run: stop re-reading lots that ended over 24 h ago on a deleted vehicle.
--
-- Why: at most one ended or closing lot is read per run (live_pull.closing_slots). On 2026-12-24 19:33Z, 36 monitors were
-- is_live with an auction already over; 29 of them, ended 2026-11-12 to 2026-11-17, point at a vehicle deleted by a merge.
-- The read files its result on another vehicle row, so the monitor never closes and is due again. The queue is ordered by
-- last read, so a lot that ends now waits behind them.
-- Change: one condition in the due list. No row is changed. A lot still running, or ended under 24 h ago, is still read
-- even if its vehicle is deleted, because that read can still bring in bids.
-- Skipped monitors stay is_live = true, to be counted by bat_live_pull_check().
--
-- Base: the live body, md5 6346be7e6371a3664ce0e4a552f8d83e, not main's 20261210040000 (89cfed77...). Production also has
-- 20261221221934, 20261222134012 and 20261222184717, applied outside the repository.
-- Copy of the base: supabase/sql/fixtures/bat_live_pull_run_live_20261224.sql.
-- Undo: supabase/rollbacks/20261224235700_bat_live_pull_skip_deleted_down.sql
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  a    constant text := $a$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($a$;
  b    constant text := $b$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          -- bat_live_pull_skip_deleted_v1: a lot that ended over 24 h ago on a deleted (merged) vehicle is not read again.
          -- Its result lands on another vehicle row, so the read never closes this monitor and it kept the closing slot.
          AND (SELECT gone.deleted_at FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours') IS NULL
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($b$;
BEGIN
  IF live = 'b94949e7f8dc4967b3719f1b7bfe514f' THEN RAISE NOTICE 'bat_live_pull_skip_deleted: already applied'; RETURN; END IF;
  IF live <> '6346be7e6371a3664ce0e4a552f8d83e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted: bat_live_pull_run md5 is %, expected 6346be7e6371a3664ce0e4a552f8d83e; rebase on the live body', live;
  END IF;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted: the text to replace is not there exactly once';
  END IF;
  EXECUTE replace(d, a, b);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> 'b94949e7f8dc4967b3719f1b7bfe514f' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted: unexpected body after the patch';
  END IF;
END $mig$;
