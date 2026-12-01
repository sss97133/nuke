-- Accept the source identity established by the unique canonical event/URL
-- reader, while retaining the existing event, URL, close and outcome checks.
-- This changes no prediction rows and does not run or schedule the grader.
BEGIN;
SET LOCAL lock_timeout='2s';
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
  OR current_setting('statement_timeout')::interval > interval '10 seconds' THEN '10s'
  ELSE current_setting('statement_timeout') END, true);
DO $repair$
DECLARE
  body text := pg_get_functiondef('public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure);
  body_hash text := md5((SELECT prosrc FROM pg_proc WHERE oid='public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure));
  old_check text := $old$c.source_receipt->>'source_identity_basis' IN ('retained_native_current_episode','canonical_native_fold')$old$;
  new_check text := $new$c.source_receipt->>'source_identity_basis' IN ('retained_native_current_episode','canonical_native_fold','canonical_event_url_match')$new$;
BEGIN
  IF body_hash='f2b6984c5e435ae6534ed7915f1d41f6' THEN RETURN; END IF;
  IF body_hash IS DISTINCT FROM '4c56d3944ea92eac4c60b886b0385ce5'
    OR (length(body)-length(replace(body,old_check,'')))/length(old_check)<>1 THEN
    RAISE EXCEPTION 'Prediction grader changed; review the source receipt guard before modifying it';
  END IF;
  EXECUTE replace(body,old_check,new_check);
  IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure))
    IS DISTINCT FROM 'f2b6984c5e435ae6534ed7915f1d41f6' THEN
    RAISE EXCEPTION 'Unexpected grader definition after source receipt update';
  END IF;
END
$repair$;
COMMIT;
