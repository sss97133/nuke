-- #4810's scheduled stage only. Apply after #4831 (its preflight pins
-- the original stage). Revert with supabase/rollbacks/20261213071715_classified_fold_fair_turns_down.sql
-- before replaying either earlier migration. No cron or state edits.
-- Test with python3 scripts/ci/test-classified-fold-receipts.py
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $fair$
DECLARE
  stage regprocedure := 'public.classified_asks_live_refold_stage(boolean)'::regprocedure;
  src text;
  previous constant text := $old$IF v_stale IS NOT NULL THEN$old$;
  replacement constant text := $new$-- Reserve :17/:37/:57 UTC for replay even after a failed measurement.
  -- Each ten-minute slot starts at :x7. Direct callers retain their policy.
  IF v_stale IS NOT NULL AND
     (p_inline OR extract(minute FROM statement_timestamp() AT TIME ZONE 'UTC')::int % 20 BETWEEN 7 AND 16) THEN$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM cron.job WHERE jobname = 'classified-asks-live-fold'
                 AND schedule = '7-59/10 * * * *' AND username = 'postgres'
                 AND md5(command) = 'c4ce208c08b58170a0640cc1018ce16e')
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid = 'public.classified_ask_sources_measure(text)'::regprocedure
                    AND md5(prosrc) = 'ec895c4183448bd40a7a51badadc42d8') THEN
    RAISE EXCEPTION 'Check classified phase, job and lifetime owner before reserving replay turns';
  END IF;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid = stage AND NOT prosecdef
    AND provolatile = 'v' AND proconfig = ARRAY['search_path=public, pg_temp']
    AND pg_get_userbyid(proowner) = 'postgres';
  IF md5(src) = 'fbbcee36dc0f84385f8a479738c22e4e' THEN RETURN; END IF;
  IF md5(src) <> 'bddc299fb30124ba8f5ba8b4bb8c9150'
     OR md5(replace(src, previous, replacement)) <> 'fbbcee36dc0f84385f8a479738c22e4e' THEN
    RAISE EXCEPTION 'Classified stage drifted before reserving replay turns';
  END IF;
  EXECUTE replace(pg_get_functiondef(stage), previous, replacement);
END
$fair$;
COMMIT;
