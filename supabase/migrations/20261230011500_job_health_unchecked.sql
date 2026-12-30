-- v_job_health: 'passed' now means something checked the job's output. A job that only ran reads 'unchecked'.
--
-- WHY. health_status read 'passed' for any job whose last run did not raise. On 2026-12-30 00:28Z that was 250 of 261 active
-- jobs; 9 of them had a fresh passing check of what they produced and 241 had none. A job that runs every minute and writes
-- nothing looked the same as one that works. A check that stopped reporting made its job read 'passed' too, because a reading
-- older than its fresh_for is not read.
--
-- WHAT. One CASE arm, the last one, for jobs without a rule of their own in the view:
--   last run succeeded, a fresh job_assay_readings row says passed        -> passed
--   last run succeeded, a fresh row says anything else (partial, idle)    -> unknown   ('failed' already reads failed, 20261126114500)
--   last run succeeded, no fresh row, or a row with no status             -> unchecked
--   last run succeeded, and the newest attempt to check it raised an error -> unchecked, whatever the reading kept from before says
-- The seven jobs with their own arms, paused jobs and failed runs keep their rules. Every other column is unchanged.
-- Readers: db-stats and the admin intake page show the word and test only for 'failed'; v_residual reads assay_status.
-- Patched from the live definition by anchor, as 20261126114500 did; it stops if the anchor drifted and re-applying changes nothing.
--
-- UNDO. Replace the arm with: WHEN (lr.last_status = 'succeeded'::text) THEN 'passed'::text
-- Contract: supabase/sql/test_job_health_unchecked.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $view$
DECLARE
  d text := pg_get_viewdef('public.v_job_health'::regclass);
  anchor text := 'WHEN \(lr\.last_status = ''succeeded''::text\) THEN ''passed''::text\s+ELSE ''unknown''::text\s+END AS health_status';
  n int;
BEGIN
  IF d ~ 'own_check\.assayed_at' THEN RETURN; END IF;
  n := (SELECT count(*) FROM regexp_matches(d, anchor, 'g'));
  IF n <> 1 THEN RAISE EXCEPTION 'v_job_health health_status anchor drifted: % matches', n; END IF;
  d := regexp_replace(d, anchor,
    'WHEN (lr.last_status = ''succeeded''::text) THEN COALESCE((SELECT CASE WHEN own_check.reading ->> ''status'' = ''passed'' THEN ''passed''::text '
    || 'WHEN own_check.reading ->> ''status'' IS NOT NULL THEN ''unknown''::text END FROM job_assay_readings own_check '
    || 'WHERE own_check.jobname = j.jobname AND own_check.attempt_error IS NULL '
    || 'AND own_check.assayed_at > statement_timestamp() - own_check.fresh_for), ''unchecked''::text) '
    || 'ELSE ''unknown''::text END AS health_status');
  EXECUTE 'CREATE OR REPLACE VIEW public.v_job_health AS ' || d;
  EXECUTE format('COMMENT ON VIEW public.v_job_health IS %L',
    coalesce(obj_description('public.v_job_health'::regclass, 'pg_class') || ' ', '')
    || 'health_status: ''passed'' means a fresh check of the job''s output passed; ''unchecked'' means the last run raised no error and nothing fresh has checked what it produced (20261230011500).');
END
$view$;

DO $chk$
BEGIN
  IF pg_get_viewdef('public.v_job_health'::regclass) !~ 'own_check\.assayed_at' THEN
    RAISE EXCEPTION 'v_job_health: unchecked arm not applied';
  END IF;
END
$chk$;

COMMIT;
