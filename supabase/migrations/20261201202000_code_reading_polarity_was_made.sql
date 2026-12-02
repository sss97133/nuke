-- code_reading_polarity_was_made (20261201202000): treat "was made / produced / built / used / catalogued"
-- after a code span as a reference fact about the type, not an assertion about this vehicle, and retire
-- already-stored non-asserted readings with a versioned, revertible producer.
--
-- WHY. The 20261124193900 catalogue / 'not a' / converted-from rules, plus the 20261201120000 lettering,
-- reference-casting, 'not a real' and 'does not establish' rows, already flip most catalogue mentions off
-- 'asserted'. A remaining pattern is a historical production sentence ('the M22 was made 1967-74'): that is
-- a fact about the type, not this unit, and was still landing as asserted. This migration adds that one rule
-- and does not copy the five 20261201120000 rows.
--
-- WHAT.
-- 1. rule_key reference_was_made (polarity reference, side after, priority 17).
-- 2. code_reading_non_asserted_retire_v1(p_dry_run default true, p_limit default 500, p_run_id):
--    for active readings whose polarity is not 'asserted', backs the row up, sets state='superseded'
--    and run_id, never DELETE. Revert-by-run restores state='active' unless a new active row already
--    occupies the unique key, in which case the backup stays and the receipt records the skip.
--
-- The migration does not apply the producer. The polarity-check constraint is restated so this file
-- applies cleanly on a database that only has the 20261124193900 check, and is a no-op after 20261201120000.
-- REVERT: supabase/sql/revert_20261201202000_code_reading_polarity_was_made.sql
--   (call code_reading_non_asserted_retire_revert_v1 for each applied run first).
-- Contract: supabase/sql/test_code_reading_polarity_was_made.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

ALTER TABLE public.vehicle_code_readings ADD COLUMN IF NOT EXISTS run_id text;

ALTER TABLE public.code_reading_polarity_rules DROP CONSTRAINT IF EXISTS code_reading_polarity_rules_polarity_check;
ALTER TABLE public.code_reading_polarity_rules ADD CONSTRAINT code_reading_polarity_rules_polarity_check
  CHECK (polarity IN ('negated', 'changed_from', 'candidates', 'lettering', 'reference', 'unestablished'));

INSERT INTO public.code_reading_polarity_rules (rule_key, polarity, side, pattern, priority, note) VALUES
  ('reference_was_made', 'reference', 'after',
   '^\W*(was|were)\W+(made|produced|built|used|catalogued|cataloged)\y', 17,
   'the M22 was made 1967-74: a catalogue fact about the type, not this unit (20261201202000)')
ON CONFLICT (rule_key) DO UPDATE SET polarity = excluded.polarity, side = excluded.side, pattern = excluded.pattern,
  priority = excluded.priority, note = excluded.note;

CREATE TABLE IF NOT EXISTS public.code_reading_retire_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);
ALTER TABLE public.code_reading_retire_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.code_reading_retire_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.code_reading_retire_runs TO service_role;
COMMENT ON TABLE public.code_reading_retire_runs IS
  'One run of code_reading_non_asserted_retire_v1. Revert with code_reading_non_asserted_retire_revert_v1(run_id). 20261201202000.';

CREATE TABLE IF NOT EXISTS public.code_reading_retire_backup (
  run_id text NOT NULL REFERENCES public.code_reading_retire_runs (run_id),
  reading_id uuid NOT NULL,
  old_state text NOT NULL,
  old_run_id text,
  backed_up_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, reading_id)
);
ALTER TABLE public.code_reading_retire_backup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.code_reading_retire_backup FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.code_reading_retire_backup TO service_role;

CREATE OR REPLACE FUNCTION public.code_reading_non_asserted_retire_v1(
  p_dry_run boolean DEFAULT true,
  p_limit integer DEFAULT 500,
  p_run_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_run text;
        v_n int := 0;
        v_eligible int;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    RAISE EXCEPTION 'code_reading_non_asserted_retire_v1: p_limit must be 1..500';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'code_reading_non_asserted_retire_v1');
  -- Do not count the whole active table: polarity_v1 is per-row and there are millions of
  -- active readings. Scan at most p_limit+1 matches and report whether the cap was hit.
  SELECT count(*) INTO v_eligible
    FROM (
      SELECT r.id
        FROM public.vehicle_code_readings r
       WHERE r.state = 'active'
         AND public.code_reading_polarity_v1(r.id) IS DISTINCT FROM 'asserted'
       ORDER BY r.id
       LIMIT p_limit + 1
    ) x;
  IF p_dry_run THEN
    INSERT INTO public.code_reading_retire_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run || ':dry:' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'), true, now(),
            jsonb_build_object('eligible', least(v_eligible, p_limit), 'capped', v_eligible > p_limit, 'limit', p_limit))
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'eligible', least(v_eligible, p_limit),
                              'capped', v_eligible > p_limit, 'limit', p_limit);
  END IF;
  INSERT INTO public.code_reading_retire_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE code_reading_retire_runs.reverted_at IS NOT NULL OR code_reading_retire_runs.dry_run;

  WITH picked AS (
    SELECT r.id, r.state, r.run_id AS old_run
      FROM public.vehicle_code_readings r
     WHERE r.state = 'active'
       AND public.code_reading_polarity_v1(r.id) IS DISTINCT FROM 'asserted'
     ORDER BY r.id
     LIMIT p_limit
     FOR UPDATE OF r
  ), backed AS (
    INSERT INTO public.code_reading_retire_backup (run_id, reading_id, old_state, old_run_id)
    SELECT v_run, p.id, p.state, p.old_run FROM picked p
    ON CONFLICT (run_id, reading_id) DO NOTHING
    RETURNING reading_id
  )
  UPDATE public.vehicle_code_readings r
     SET state = 'superseded', run_id = v_run
   WHERE r.id IN (SELECT reading_id FROM backed);
  GET DIAGNOSTICS v_n = ROW_COUNT;

  UPDATE public.code_reading_retire_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('retired', v_n, 'eligible_scanned', least(v_eligible, p_limit), 'capped', v_eligible > p_limit, 'limit', p_limit)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run, 'retired', v_n, 'eligible_scanned', least(v_eligible, p_limit), 'capped', v_eligible > p_limit);
END;
$fn$;
REVOKE ALL ON FUNCTION public.code_reading_non_asserted_retire_v1(boolean, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.code_reading_non_asserted_retire_v1(boolean, integer, text) TO service_role;
COMMENT ON FUNCTION public.code_reading_non_asserted_retire_v1(boolean, integer, text) IS
  'Set state=superseded on active vehicle_code_readings whose polarity is not asserted. Dry run by default. 20261201202000.';

CREATE OR REPLACE FUNCTION public.code_reading_non_asserted_retire_revert_v1(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_n int := 0;
        v_skip int := 0;
        r record;
        v_conflict boolean;
BEGIN
  IF p_run_id IS NULL THEN
    RAISE EXCEPTION 'code_reading_non_asserted_retire_revert_v1: run_id required';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.code_reading_retire_runs WHERE run_id = p_run_id AND dry_run = false AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'code_reading_non_asserted_retire_revert_v1: no applied run %', p_run_id;
  END IF;
  FOR r IN SELECT * FROM public.code_reading_retire_backup WHERE run_id = p_run_id LOOP
    SELECT EXISTS (
      SELECT 1
        FROM public.vehicle_code_readings a
        JOIN public.vehicle_code_readings b ON b.id = r.reading_id
       WHERE a.id <> b.id
         AND a.state = 'active'
         AND a.vehicle_id IS NOT DISTINCT FROM b.vehicle_id
         AND a.kind IS NOT DISTINCT FROM b.kind
         AND a.code IS NOT DISTINCT FROM b.code
         AND a.origin_table IS NOT DISTINCT FROM b.origin_table
         AND a.origin_id IS NOT DISTINCT FROM b.origin_id
         AND a.origin_column IS NOT DISTINCT FROM b.origin_column
    ) INTO v_conflict;
    IF v_conflict THEN
      v_skip := v_skip + 1;
      CONTINUE;
    END IF;
    UPDATE public.vehicle_code_readings
       SET state = r.old_state, run_id = r.old_run_id
     WHERE id = r.reading_id AND run_id = p_run_id AND state = 'superseded';
    IF FOUND THEN v_n := v_n + 1; END IF;
  END LOOP;
  UPDATE public.code_reading_retire_runs
     SET reverted_at = now(),
         receipt = coalesce(receipt, '{}'::jsonb) || jsonb_build_object('restored', v_n, 'skipped_conflict', v_skip)
   WHERE run_id = p_run_id;
  RETURN jsonb_build_object('ok', true, 'run_id', p_run_id, 'restored', v_n, 'skipped_conflict', v_skip);
END;
$fn$;
REVOKE ALL ON FUNCTION public.code_reading_non_asserted_retire_revert_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.code_reading_non_asserted_retire_revert_v1(text) TO service_role;
COMMENT ON FUNCTION public.code_reading_non_asserted_retire_revert_v1(text) IS
  'Restore vehicle_code_readings.state for one code_reading_non_asserted_retire_v1 run. 20261201202000.';

commit;
