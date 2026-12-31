-- The job health check of fold-held-vin-pairs: it fails while extract-bat-core may not file a board record's pair.
--
-- WHY. extract-bat-core asks board_record_pair_ready() (20261231005300) before it files the record that watched a lot beside the car
-- the lot page names, and files nothing on false. The answer turns false when a later migration rebuilds fold_held_vin_pairs()
-- without the wait for a running lot, or vehicle_profile_read() without the close header of a merged record. Nothing else would
-- show it: the read still succeeds, the fold still runs, and second records pile up again.
--
-- WHAT.
--   assay_board_record_filing()   passed, or failed with the reason: pair_not_ready, or function_missing.
--   refresh_job_health()          stores it (patched by anchor; it stops if an anchor is gone). Not in the fold: a rebuilt fold would
--                                 lose the check together with the wait.
--   job_assay_readings            one row, read every 20 minutes. The trigger there opens and closes the episode.
--   job_health_alarm_rules        one row: reported after one hour. Without it the '*' rule waits 24.
-- Needs 20261231005300 and 20261230012100.
--
-- UNDO. supabase/rollbacks/20261231005320_board_record_filing_check_down.sql
-- Contract: supabase/sql/test_board_record_filing_check.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.assay_board_record_filing()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public
AS $f$
DECLARE v_ready boolean := false; v_there boolean := to_regprocedure('public.board_record_pair_ready()') IS NOT NULL;
BEGIN
  IF v_there THEN v_ready := public.board_record_pair_ready() IS TRUE; END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('status', CASE WHEN v_ready THEN 'passed' ELSE 'failed' END,
    'reason', CASE WHEN NOT v_there THEN 'function_missing' WHEN NOT v_ready THEN 'pair_not_ready' END, 'checked_at', now()));
END
$f$;
REVOKE ALL ON FUNCTION public.assay_board_record_filing() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assay_board_record_filing() TO service_role;
COMMENT ON FUNCTION public.assay_board_record_filing() IS
  'Output check of fold-held-vin-pairs, stored by refresh_job_health(): failed while board_record_pair_ready() is not true, when extract-bat-core files no pair for the record that watched a lot. Reported after one hour (job_health_alarm_rules).';

DO $patch$
DECLARE
  d text := pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure);
  v_name constant text := '''drain-sale-residual-fold'')';
  v_arm  constant text := 'v_reading := public.assay_sale_residual_fold();';
BEGIN
  IF position('assay_board_record_filing' IN d) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(d, v_name)) <> 2 OR cardinality(string_to_array(d, v_arm)) <> 2 THEN
    RAISE EXCEPTION 'board_record_filing_check: refresh_job_health() is not the 20261230012100 definition';
  END IF;
  d := replace(d, v_name, '''drain-sale-residual-fold'', ''fold-held-vin-pairs'')');
  d := replace(d, v_arm, v_arm || '
        ELSIF v_job = ''fold-held-vin-pairs'' THEN
          v_reading := public.assay_board_record_filing();');
  EXECUTE d;
END
$patch$;

INSERT INTO public.job_assay_readings (jobname, refresh_every, fresh_for)
VALUES ('fold-held-vin-pairs', interval '20 minutes', interval '45 minutes')
ON CONFLICT (jobname) DO NOTHING;

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('fold-held-vin-pairs', interval '1 hour', '{}',
   'While board_record_pair_ready() is not true, extract-bat-core files no pair for a board record and nothing else shows it. An hour spans a deploy that rebuilds one of the two functions.')
ON CONFLICT (jobname) DO UPDATE SET alarm_after = EXCLUDED.alarm_after, report_keys = EXCLUDED.report_keys, basis = EXCLUDED.basis;
COMMIT;
