-- A check that measured zero yesterday and failed today used to report
-- done, with yesterday's zero dated today. An incoming worker could walk
-- past an unverified outcome. Give that case its own state. The recorder
-- already keeps anything except done open and rings only on stuck or
-- not_counted. Keep that grace and the existing job, policies and grants.
-- Contract: supabase/sql/test_done_check_evidence.sql
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '500ms';
SET LOCAL search_path = pg_catalog, public;
DO $patch$
DECLARE
  target regclass := 'public.v_done_checks'::regclass;
  def text := pg_get_viewdef(target, false);
  original constant text := '756c2e0626e2d83c11f56443390b7680'; -- gitleaks:allow (reviewed view)
  revised constant text := 'e1d986cce3020de0c3d20874ef6c262a'; -- gitleaks:allow (reviewed view)
  r record;
BEGIN
  IF md5(def) = revised THEN RETURN; END IF;
  IF md5(def) IS DISTINCT FROM original THEN
    RAISE EXCEPTION 'Review changed v_done_checks before applying';
  END IF;
  def := replace(def, 'max(d.measured_at) AS counted_at,',
                      '(array_agg(d.measured_at ORDER BY d.run_day DESC) FILTER (WHERE (d.left_n IS NOT NULL)))[1] AS counted_at,');
  def := replace(def, 'WHEN (k.left_n = 0) THEN ''done''::text',
                      'WHEN ((k.left_n = 0) AND (k.error IS NOT NULL)) THEN ''unverified''::text WHEN (k.left_n = 0) THEN ''done''::text');
  EXECUTE 'CREATE OR REPLACE VIEW public.v_done_checks WITH (security_invoker = true) AS ' || def;
  IF md5(pg_get_viewdef(target, false)) IS DISTINCT FROM revised THEN
    RAISE EXCEPTION 'Unexpected v_done_checks definition';
  END IF;
  IF obj_description(target, 'pg_class') = 'What was said to be done and what is left of it today: done (nothing left), moving, stuck (left and not moving), not_counted, new, closed. first_left_n is the oldest count of the last 90 days.' THEN
    COMMENT ON VIEW public.v_done_checks IS 'One check per expectation. A successful zero is done. One failed count after a recent zero is unverified until the next count. Repeated failures or stale checks are not_counted. Moving and stuck track remaining work. New awaits a first count. Closed has a reason. The last valid values, denominator and counted_at travel together. See done_check_runs for each attempted reading.';
  END IF;
  FOR r IN SELECT * FROM (VALUES
    ('done_checks', 'count_sql', 'Reviewed SELECT for one expectation. Run by done_checks_record. Return left_n and of_n for the same population. Never a source of authority to repair individual records.'),
    ('done_checks', 'added_at', 'Time the expectation was registered. A new check with no reading after a day needs investigation.'),
    ('done_checks', 'closed_at', 'When counting was retired with a reason. Closing a check cannot prove the work succeeded.'),
    ('done_check_runs', 'key', 'Expectation measured, referencing done_checks.key. Pair with run_day to identify one attempt.'),
    ('done_check_runs', 'run_day', 'Counting day in America/Los_Angeles. At most one attempt per check on this day, including failures.'),
    ('done_check_runs', 'left_n', 'How many cases still fail the expectation. Zero is a measured result. Null means the attempt failed.'),
    ('done_check_runs', 'of_n', 'Population reported by this count. A missing population does not establish zero coverage.'),
    ('done_check_runs', 'error', 'Failure of this attempt, paired with a null left_n. A failed count cannot reaffirm a previous zero.'),
    ('done_check_runs', 'ms', 'Elapsed milliseconds for this count attempt, measured by done_checks_record.'),
    ('done_check_runs', 'measured_at', 'When this attempt was recorded, including errors. v_done_checks.counted_at belongs to the last valid result.')
  ) AS notes(rel, field, note) LOOP
    IF (SELECT col_description(attrelid, attnum) FROM pg_attribute
         WHERE attrelid = format('public.%I',r.rel)::regclass AND attname = r.field AND NOT attisdropped) IS NULL THEN
      EXECUTE format('COMMENT ON COLUMN public.%I.%I IS %L', r.rel, r.field, r.note);
    END IF;
  END LOOP;
END $patch$;
COMMIT;
