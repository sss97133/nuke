-- Restore the exact #4810 body without touching measurement or replay receipts.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $restore$
DECLARE
  stage regprocedure := 'public.classified_asks_live_refold_stage(boolean)'::regprocedure;
  src text;
  reserved constant text := $new$-- Reserve :17/:37/:57 UTC for replay even after a failed measurement.
  -- Each ten-minute slot starts at :x7. Direct callers retain their policy.
  IF v_stale IS NOT NULL AND
     (p_inline OR extract(minute FROM statement_timestamp() AT TIME ZONE 'UTC')::int % 20 BETWEEN 7 AND 16) THEN$new$;
  original constant text := $old$IF v_stale IS NOT NULL THEN$old$;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid = stage;
  IF md5(src) = 'bddc299fb30124ba8f5ba8b4bb8c9150' THEN RETURN; END IF;
  IF md5(src) <> 'fbbcee36dc0f84385f8a479738c22e4e'
     OR md5(replace(src, reserved, original)) <> 'bddc299fb30124ba8f5ba8b4bb8c9150' THEN
    RAISE EXCEPTION 'Classified stage drifted before fair turn rollback';
  END IF;
  EXECUTE replace(pg_get_functiondef(stage), reserved, original);
END
$restore$;
COMMIT;
