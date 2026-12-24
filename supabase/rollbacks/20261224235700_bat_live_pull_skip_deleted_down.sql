-- Undo 20261224235700: puts back the body read from production on 2026-12-24. Refuses any other body.
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  p    text[];
  -- Each pair is the text to replace, then its replacement.
  pairs constant text[] := ARRAY[
    ARRAY[$t$round(v_p50), 'skipped', v_skip, 'skipped_deleted', v_gone);$t$,
          $t$round(v_p50), 'skipped', v_skip);$t$],
    ARRAY[$t$          'skipped', v_skip, 'skipped_deleted', v_gone, 'paused_since'$t$,
          $t$          'skipped', v_skip, 'paused_since'$t$],
    ARRAY[$t$  -- bat_live_pull_skip_deleted_v1: how many live monitors the due list leaves out, by the same condition.
  SELECT count(*) INTO v_gone FROM monitored_auctions m
  WHERE m.source_id = v_src AND m.is_live
          AND (SELECT gone.deleted_at IS NOT NULL OR gone.merged_into_vehicle_id IS NOT NULL FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours');

  -- This run's wall time so far, transaction start to here, is the sample the next runs' pause rule reads; the write-back
$t$,
          $t$  -- This run's wall time so far, transaction start to here, is the sample the next runs' pause rule reads; the write-back
$t$],
    ARRAY[$t$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          -- bat_live_pull_skip_deleted_v1: a lot that ended over 24 h ago on a deleted or merged vehicle is not read again.
          -- Its result lands on another vehicle row, so the read never closes this monitor and it kept the closing slot.
          AND (SELECT gone.deleted_at IS NOT NULL OR gone.merged_into_vehicle_id IS NOT NULL FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours') IS NOT TRUE
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($t$,
          $t$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($t$],
    ARRAY[$t$  v_first    integer := 0;
  v_gone     integer := 0;   -- bat_live_pull_skip_deleted_v1
$t$,
          $t$  v_first    integer := 0;
$t$]];
BEGIN
  IF live = '6346be7e6371a3664ce0e4a552f8d83e' THEN RAISE NOTICE 'bat_live_pull_skip_deleted_down: already applied'; RETURN; END IF;
  IF live <> '835a913d75d23e8aad5cac33dcf1df5e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: bat_live_pull_run md5 is %, expected 835a913d75d23e8aad5cac33dcf1df5e; rebase on the live body', live;
  END IF;
  FOREACH p SLICE 1 IN ARRAY pairs LOOP
    IF (length(d) - length(replace(d, p[1], ''))) / length(p[1]) <> 1 THEN
      RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: a text to replace is not there exactly once: %', left(p[1], 80);
    END IF;
    d := replace(d, p[1], p[2]);
  END LOOP;
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> '6346be7e6371a3664ce0e4a552f8d83e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: unexpected body after the patch';
  END IF;
END $mig$;
