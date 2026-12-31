-- Undo of 20261225011700_profile_read_direct_close_plans_fast.sql: the direct-close condition goes back to a bare OR.
-- Runs only on the body that file set; the earlier body is left alone.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_edit record;
BEGIN
  IF v_md5 = 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN RETURN; END IF;
  IF v_md5 <> '79805aee7d6266ddd0d691e68ab92873' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body this file edits (md5 %)', v_md5;
  END IF;
  FOR v_edit IN SELECT * FROM (VALUES
    ($t$        -- outcome_opaque_to_planner_v1. As a bare OR, planning it took 1.3 s; inside CASE it keeps the same rows.
        AND CASE WHEN ((a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
$t$,
     $t$        AND ((a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
$t$),
    ($t$AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at)))) THEN true ELSE false END
        AND o.source_url=e.source_url AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
$t$,
     $t$AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at))))
        AND o.source_url=e.source_url AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
$t$)) e(was, now_is)
  LOOP
    IF array_length(string_to_array(v_def, v_edit.was), 1) <> 2 THEN
      RAISE EXCEPTION 'vehicle_profile_read: an edited line is not there exactly once';
    END IF;
    v_def := replace(v_def, v_edit.was, v_edit.now_is);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the earlier body';
  END IF;
END
$undo$;

COMMIT;
