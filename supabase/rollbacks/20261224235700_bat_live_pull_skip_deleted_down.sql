-- Undo 20261224235700: puts back the body read from production on 2026-12-24. Refuses any other body.
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  a    constant text := $a$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          -- bat_live_pull_skip_deleted_v1: a lot that ended over 24 h ago on a deleted (merged) vehicle is not read again.
          -- Its result lands on another vehicle row, so the read never closes this monitor and it kept the closing slot.
          AND (SELECT gone.deleted_at FROM public.vehicles gone
               WHERE gone.id = m.vehicle_id AND m.auction_end_time <= v_now - interval '24 hours') IS NULL
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($a$;
  b    constant text := $b$        FROM monitored_auctions m
        WHERE m.source_id = v_src AND m.is_live
          AND NOT EXISTS (SELECT 1 FROM jsonb_each($b$;
BEGIN
  IF live = '6346be7e6371a3664ce0e4a552f8d83e' THEN RAISE NOTICE 'bat_live_pull_skip_deleted_down: already applied'; RETURN; END IF;
  IF live <> 'b94949e7f8dc4967b3719f1b7bfe514f' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: bat_live_pull_run md5 is %, expected b94949e7f8dc4967b3719f1b7bfe514f; rebase on the live body', live;
  END IF;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: the text to replace is not there exactly once';
  END IF;
  EXECUTE replace(d, a, b);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> '6346be7e6371a3664ce0e4a552f8d83e' THEN
    RAISE EXCEPTION 'bat_live_pull_skip_deleted_down: unexpected body after the patch';
  END IF;
END $mig$;
