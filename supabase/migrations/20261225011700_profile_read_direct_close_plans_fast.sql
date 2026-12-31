-- vehicle_profile_read: the Bring a Trailer direct-close branch plans in about 0.07 s, not 1.3 s.
--
-- WHY. The branch runs in about 2 to 45 ms, but a connection plans it on first use. One WHERE condition, the
-- "(reserve not met AND ...) OR (sold AND ...)" test, was nearly all of that: 1,342 ms with it, 60 to 82 ms without it.
-- The planner takes the OR apart; the tables it names have many partial indexes to test it against.
-- FIX. The same condition inside CASE WHEN (...) THEN true ELSE false END. WHERE drops false and unknown alike, so the
-- rows are the same. The row is still found by the vehicle's id. Settings, volatility and grants stay as they are.
-- Undo: supabase/sql/revert_20261225011700_profile_read_direct_close_plans_fast.sql
-- The cost: the old plan could use parts of the OR to drop a lot at its first table. A lot this branch turns down can
-- now read up to 120 more buffers (about 10 ms, 2 of 6 lots measured).
-- Contracts: supabase/sql/test_profile_read_direct_close_plans_fast.sql (same profiles), test_replay_reader_gaps.sql (body, undo)
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $profile$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_edit record;
BEGIN
  IF v_md5 = '79805aee7d6266ddd0d691e68ab92873' THEN RETURN; END IF;
  IF v_md5 <> 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body this file edits (md5 %)', v_md5;
  END IF;
  FOR v_edit IN SELECT * FROM (VALUES
    ($t$        AND ((a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
$t$,
     $t$        -- outcome_opaque_to_planner_v1. As a bare OR, planning it took 1.3 s; inside CASE it keeps the same rows.
        AND CASE WHEN ((a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
$t$),
    ($t$AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at))))
        AND o.source_url=e.source_url AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
$t$,
     $t$AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at)))) THEN true ELSE false END
        AND o.source_url=e.source_url AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
$t$)) e(was, now_is)
  LOOP
    IF array_length(string_to_array(v_def, v_edit.was), 1) <> 2 THEN
      RAISE EXCEPTION 'vehicle_profile_read: an edited line is not there exactly once';
    END IF;
    v_def := replace(v_def, v_edit.was, v_edit.now_is);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '79805aee7d6266ddd0d691e68ab92873' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not become the expected body';
  END IF;
END
$profile$;

COMMIT;
