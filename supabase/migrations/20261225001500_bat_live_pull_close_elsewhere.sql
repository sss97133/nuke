-- bat_live_pull_run: close a monitor whose lot ended over 24 h ago and whose result was filed on another vehicle row.
--
-- BASE: md5 835a913d75d23e8aad5cac33dcf1df5e, the body 20261224235700_bat_live_pull_skip_deleted.sql leaves. Apply that first;
-- any other body is refused.
--
-- Why: the retire step looks for the result on the monitor's own vehicle, so these monitors stay is_live for good. On
-- 2026-12-24 19:40Z, 35 lots that ended 2026-11-12 to 2026-11-20 were still is_live; each has one final result on another
-- vehicle, same listing and end time, and as many bids held as counted.
-- Change: one UPDATE after the retire step, in the same job. It sets is_live = false and nothing else. The number closed is
-- closed_elsewhere in the returned object and in live_pull.last_run.
-- Left open: two results for the listing, another end time, a result on a deleted or merged vehicle, fewer bids held than
-- counted, no count.
-- Cost, read-only on production: 1,396 buffers (cached), 10 ms with the 35 open.
-- Undo: supabase/rollbacks/20261225001500_bat_live_pull_close_elsewhere_down.sql (restores the function; it does not reopen monitors).
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  p    text[];
  -- Each pair is the text to replace, then its replacement.
  pairs constant text[] := ARRAY[
    ARRAY[$t$  v_gone     integer := 0;   -- bat_live_pull_skip_deleted_v1
$t$,
          $t$  v_gone     integer := 0;   -- bat_live_pull_skip_deleted_v1
  v_closed   integer := 0;   -- bat_live_pull_close_elsewhere_v1
$t$],
    ARRAY[$t$    ORDER BY m2.id FOR UPDATE OF m2 SKIP LOCKED);

  IF v_skip IS NULL AND (p_force_sync$t$,
          $t$    ORDER BY m2.id FOR UPDATE OF m2 SKIP LOCKED);

  -- bat_live_pull_close_elsewhere_v1: the result was filed on another vehicle row, so neither the read nor the step above
  -- ever closes this monitor. Close it when the listing has exactly one final result, that result ended at the monitor's
  -- own end time on a vehicle that is not deleted or merged, and the bids held for the listing reach the known count.
  -- The count is the larger of the monitor's and the result's (the monitor's can be a stale 0); unknown or 0 stays open.
  -- Only after 24 h: before that the relive step below would reopen it.
  UPDATE monitored_auctions m SET is_live = false
  WHERE m.id IN (
    SELECT m2.id FROM monitored_auctions m2
    JOIN LATERAL (
      SELECT max(a.total_bids) AS total_bids
      FROM auction_events a JOIN vehicles k ON k.id = a.vehicle_id
      WHERE a.source_url IN (rtrim(m2.external_auction_url,'/'), rtrim(m2.external_auction_url,'/')||'/')
        AND a.duplicate_of IS NULL AND a.outcome IN ('sold','reserve_not_met','cancelled')
      HAVING count(*) = 1 AND bool_and(a.auction_end_date = m2.auction_end_time
                                       AND k.deleted_at IS NULL AND k.merged_into_vehicle_id IS NULL)) f ON true
    WHERE m2.source_id = v_src AND m2.is_live AND m2.auction_end_time <= v_now - interval '24 hours'
      AND greatest(m2.bid_count, f.total_bids) > 0
      AND (SELECT count(DISTINCT (b.bidder_username, b.bid_amount))
           FROM auction_events e JOIN external_auction_bids b ON b.auction_event_id = e.id AND b.superseded_by IS NULL
           WHERE e.source_url IN (rtrim(m2.external_auction_url,'/'), rtrim(m2.external_auction_url,'/')||'/'))
          >= greatest(m2.bid_count, f.total_bids)
    ORDER BY m2.id FOR UPDATE OF m2 SKIP LOCKED);
  GET DIAGNOSTICS v_closed = ROW_COUNT;

  IF v_skip IS NULL AND (p_force_sync$t$],
    ARRAY[$t$'skipped_deleted', v_gone, 'paused_since'$t$,
          $t$'skipped_deleted', v_gone, 'closed_elsewhere', v_closed, 'paused_since'$t$],
    ARRAY[$t$'skipped_deleted', v_gone);$t$,
          $t$'skipped_deleted', v_gone, 'closed_elsewhere', v_closed);$t$]];
BEGIN
  IF live = '5c9aa8c24816f2560b96f372c204521e' THEN RAISE NOTICE 'bat_live_pull_close_elsewhere: already applied'; RETURN; END IF;
  IF live <> '835a913d75d23e8aad5cac33dcf1df5e' THEN
    RAISE EXCEPTION 'bat_live_pull_close_elsewhere: bat_live_pull_run md5 is %, expected 835a913d75d23e8aad5cac33dcf1df5e; rebase on the live body', live;
  END IF;
  FOREACH p SLICE 1 IN ARRAY pairs LOOP
    IF (length(d) - length(replace(d, p[1], ''))) / length(p[1]) <> 1 THEN
      RAISE EXCEPTION 'bat_live_pull_close_elsewhere: a text to replace is not there exactly once: %', left(p[1], 80);
    END IF;
    d := replace(d, p[1], p[2]);
  END LOOP;
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> '5c9aa8c24816f2560b96f372c204521e' THEN
    RAISE EXCEPTION 'bat_live_pull_close_elsewhere: unexpected body after the patch';
  END IF;
END $mig$;
