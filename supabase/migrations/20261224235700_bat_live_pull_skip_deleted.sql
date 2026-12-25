-- bat_live_pull_run: stop re-reading lots that ended over 24 h ago on a deleted or merged vehicle.
--
-- BASE: the live body, md5 6346be7e6371a3664ce0e4a552f8d83e. Do not rebuild this function from main's last full definition,
-- 20261210040000_bat_due_price_gate.sql (md5 89cfed772278da941b6869ef77adee99): production also has 20261221221934,
-- 20261222134012 and 20261222184717, applied outside the repository, and a rebuild would drop them.
-- The live body is committed as supabase/sql/fixtures/bat_live_pull_run_live_20261224.sql. Any other body is refused.
--
-- Why: at most one ended or closing lot is read per run (live_pull.closing_slots). On 2026-12-24 19:33Z, 36 monitors were
-- is_live with an auction already over; 29 of them, ended 2026-11-12 to 2026-11-17, point at a vehicle deleted by a merge.
-- The read files its result on another vehicle row, so the monitor never closes and is due again. The queue is ordered by
-- last read, so a lot that ends now waits behind them.
-- Change: one condition in the due list. A lot still running, or ended under 24 h ago, is still read even if its vehicle
-- is gone, because that read can still bring in bids. Merged is tested apart from deleted: a merge can leave deleted_at empty.
-- Skipped monitors stay is_live = true and are counted every run as skipped_deleted, in the returned object and in
-- live_auction_sources.scraping_config.live_pull.last_run ('skipped' there is already the pause reason).
-- Undo: supabase/rollbacks/20261224235700_bat_live_pull_skip_deleted_down.sql
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  p    text[];
  -- Each pair is the text to replace, then its replacement.
  pairs constant text[] := ARRAY[
    ARRAY[$t$  v_first    integer := 0;
$t$,
          $t$  v_first    integer := 0;
  v_gone     integer := 0;   -- bat_live_pull_skip_deleted_v1
$t$],
    ARRAY[$t$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($t$,
          $t$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          -- bat_live_pull_skip_deleted_v1: a lot that ended over 24 h ago on a deleted or merged vehicle is not read again.
          -- Its result lands on another vehicle row, so the read never closes this monitor and it kept the closing slot.
          AND (SELECT gone.deleted_at IS NOT NULL OR gone.merged_into_vehicle_id IS NOT NULL FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours') IS NOT TRUE
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($t$],
    ARRAY[$t$  -- This run's wall time so far, transaction start to here, is the sample the next runs' pause rule reads; the write-back
$t$,
          $t$  -- bat_live_pull_skip_deleted_v1: how many live monitors the due list leaves out, by the same condition.
  SELECT count(*) INTO v_gone FROM monitored_auctions m
  WHERE m.source_id = v_src AND m.is_live
          AND (SELECT gone.deleted_at IS NOT NULL OR gone.merged_into_vehicle_id IS NOT NULL FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours');

  -- This run's wall time so far, transaction start to here, is the sample the next runs' pause rule reads; the write-back
$t$],
    ARRAY[$t$          'skipped', v_skip, 'paused_since'$t$,
          $t$          'skipped', v_skip, 'skipped_deleted', v_gone, 'paused_since'$t$],
    ARRAY[$t$round(v_p50), 'skipped', v_skip);$t$,
          $t$round(v_p50), 'skipped', v_skip, 'skipped_deleted', v_gone);$t$]];
BEGIN
  IF live = '835a913d75d23e8aad5cac33dcf1df5e' THEN RAISE NOTICE 'bat_live_pull_skip_deleted: already applied'; RETURN; END IF;
  IF live <> '6346be7e6371a3664ce0e4a552f8d83e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted: bat_live_pull_run md5 is %, expected 6346be7e6371a3664ce0e4a552f8d83e; rebase on the live body', live;
  END IF;
  FOREACH p SLICE 1 IN ARRAY pairs LOOP
    IF (length(d) - length(replace(d, p[1], ''))) / length(p[1]) <> 1 THEN
      RAISE EXCEPTION 'bat_live_pull_skip_deleted: a text to replace is not there exactly once: %', left(p[1], 80);
    END IF;
    d := replace(d, p[1], p[2]);
  END LOOP;
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> '835a913d75d23e8aad5cac33dcf1df5e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted: unexpected body after the patch';
  END IF;
END $mig$;
