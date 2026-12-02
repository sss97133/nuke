-- producer drain crons (20261201230000): pg_cron ticks for
-- code_reading_non_asserted_retire_v1 and spec_project_v1.
--
-- WHY. Both producers were being driven by hand. A reused run_id overwrites the receipt
-- (junk_classifier_rows_produce_v1:fir9-20261201 ended at retired=0 after a successful
-- fill). These drains mint a unique run_id per tick, skip while paused or while
-- auction_close_yield says so, and unschedule themselves when nothing remains.
--
-- WHAT.
-- 1. public.producer_drain_control (one row per job): paused, next_slice / slices_done
--    for spec_project, last tick, stopped_at. Pause:
--      UPDATE public.producer_drain_control SET paused = true
--       WHERE job_name = 'code-reading-retire-drain';
--      UPDATE public.producer_drain_control SET paused = true
--       WHERE job_name = 'spec-project-drain';
-- 2. A trigger on code_reading_retire_runs and spec_project_runs that refuses to
--    overwrite a finished, un-reverted stored receipt.
-- 3. code_reading_retire_drain_v1: stored retire with limit 100, unique run_id,
--    statement_timeout 600s on the cron command, every 12 minutes.
-- 4. spec_project_drain_v1: stored fill with limit 100, unique run_id, p_slice 0..255
--    skipping finished slices, statement_timeout 90s, every 5 minutes.
-- No producer data is applied by this file. No hard deletes.
-- REVERT: supabase/sql/revert_20261201230000_producer_drain_crons.sql
-- Contract: supabase/sql/test_producer_drain_crons.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.producer_drain_control (
  job_name text PRIMARY KEY,
  paused boolean NOT NULL DEFAULT false,
  next_slice integer NOT NULL DEFAULT 0 CHECK (next_slice BETWEEN 0 AND 255),
  slices_done bit(256) NOT NULL DEFAULT repeat('0', 256)::bit(256),
  last_result jsonb,
  last_tick_at timestamptz,
  stopped_at timestamptz,
  note text
);
ALTER TABLE public.producer_drain_control ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.producer_drain_control FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.producer_drain_control TO service_role;
COMMENT ON TABLE public.producer_drain_control IS
  'Pause and progress for the 20261201230000 producer drains. UPDATE paused=true WHERE job_name in (code-reading-retire-drain, spec-project-drain).';

INSERT INTO public.producer_drain_control (job_name, note) VALUES
  ('code-reading-retire-drain',
   'Pause: UPDATE public.producer_drain_control SET paused = true WHERE job_name = ''code-reading-retire-drain''; Resume: SET paused = false. Re-schedule after a self-stop with the command in 20261201230000.'),
  ('spec-project-drain',
   'Pause: UPDATE public.producer_drain_control SET paused = true WHERE job_name = ''spec-project-drain''; Resume: SET paused = false. Re-schedule after a self-stop with the command in 20261201230000.')
ON CONFLICT (job_name) DO NOTHING;

CREATE OR REPLACE FUNCTION public.producer_run_receipt_no_reuse()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF TG_OP = 'UPDATE'
     AND OLD.dry_run IS FALSE
     AND OLD.reverted_at IS NULL
     AND NEW.reverted_at IS NULL
     AND OLD.finished_at IS NOT NULL
     AND OLD.receipt IS NOT NULL
     AND OLD.receipt <> '{}'::jsonb THEN
    RAISE EXCEPTION '%: run_id % already has a stored receipt; pick a unique run_id',
                    TG_TABLE_NAME, NEW.run_id;
  END IF;
  RETURN NEW;
END;
$fn$;
REVOKE ALL ON FUNCTION public.producer_run_receipt_no_reuse() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.producer_run_receipt_no_reuse() IS
  'BEFORE UPDATE guard: a finished stored producer receipt cannot be overwritten unless the run is being reverted. 20261201230000.';

DO $tr$
BEGIN
  IF to_regclass('public.code_reading_retire_runs') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS code_reading_retire_runs_no_reuse ON public.code_reading_retire_runs;
    CREATE TRIGGER code_reading_retire_runs_no_reuse
      BEFORE UPDATE ON public.code_reading_retire_runs
      FOR EACH ROW EXECUTE FUNCTION public.producer_run_receipt_no_reuse();
  END IF;
  IF to_regclass('public.spec_project_runs') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS spec_project_runs_no_reuse ON public.spec_project_runs;
    CREATE TRIGGER spec_project_runs_no_reuse
      BEFORE UPDATE ON public.spec_project_runs
      FOR EACH ROW EXECUTE FUNCTION public.producer_run_receipt_no_reuse();
  END IF;
END
$tr$;

CREATE OR REPLACE FUNCTION public.code_reading_retire_drain_v1()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  ctl public.producer_drain_control%ROWTYPE;
  v_run text;
  r jsonb;
  v_done boolean;
  v_status text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('code_reading_retire_drain_v1')) THEN
    RETURN jsonb_build_object('ok', true, 'status', 'already_running');
  END IF;

  SELECT c.* INTO ctl FROM public.producer_drain_control c
   WHERE c.job_name = 'code-reading-retire-drain' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'code_reading_retire_drain_v1: missing producer_drain_control row';
  END IF;
  IF ctl.paused THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = jsonb_build_object('status', 'paused')
     WHERE job_name = 'code-reading-retire-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'paused');
  END IF;
  IF ctl.stopped_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'status', 'stopped');
  END IF;
  IF to_regprocedure('public.auction_close_yield(text)') IS NOT NULL
     AND public.auction_close_yield('code-reading-retire-drain') THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = jsonb_build_object('status', 'yielded')
     WHERE job_name = 'code-reading-retire-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'yielded');
  END IF;

  v_run := 'code_reading_non_asserted_retire_v1:drain:'
           || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
  r := public.code_reading_non_asserted_retire_v1(false, 100, v_run);
  v_done := coalesce((r->>'capped')::boolean, false) IS FALSE
            AND coalesce((r->>'retired')::int, 0) = 0
            AND coalesce((r->>'eligible_scanned')::int, 0) = 0;
  v_status := CASE WHEN v_done THEN 'drained' ELSE 'ticked' END;

  UPDATE public.producer_drain_control
     SET last_tick_at = clock_timestamp(),
         last_result = r || jsonb_build_object('status', v_status, 'run_id', v_run),
         stopped_at = CASE WHEN v_done THEN clock_timestamp() ELSE stopped_at END
   WHERE job_name = 'code-reading-retire-drain';

  IF v_done AND to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
  END IF;

  RETURN r || jsonb_build_object('ok', true, 'status', v_status, 'run_id', v_run);
END;
$fn$;
REVOKE ALL ON FUNCTION public.code_reading_retire_drain_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.code_reading_retire_drain_v1() TO service_role;
COMMENT ON FUNCTION public.code_reading_retire_drain_v1() IS
  'One stored tick of code_reading_non_asserted_retire_v1(limit 100) with a unique run_id. Skips when paused, already running, or auction_close_yield. Unschedules itself when nothing is eligible. 20261201230000.';

CREATE OR REPLACE FUNCTION public.spec_project_drain_v1()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  ctl public.producer_drain_control%ROWTYPE;
  v_run text;
  r jsonb;
  v_slice integer;
  v_i integer;
  v_done_slices bit(256);
  v_all_done boolean;
  v_slice_done boolean;
  v_status text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('spec_project_drain_v1')) THEN
    RETURN jsonb_build_object('ok', true, 'status', 'already_running');
  END IF;

  SELECT c.* INTO ctl FROM public.producer_drain_control c
   WHERE c.job_name = 'spec-project-drain' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'spec_project_drain_v1: missing producer_drain_control row';
  END IF;
  IF ctl.paused THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = jsonb_build_object('status', 'paused')
     WHERE job_name = 'spec-project-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'paused');
  END IF;
  IF ctl.stopped_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'status', 'stopped');
  END IF;
  IF to_regprocedure('public.auction_close_yield(text)') IS NOT NULL
     AND public.auction_close_yield('spec-project-drain') THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = jsonb_build_object('status', 'yielded')
     WHERE job_name = 'spec-project-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'yielded');
  END IF;

  v_done_slices := ctl.slices_done;
  v_slice := NULL;
  FOR v_i IN 0..255 LOOP
    IF get_bit(v_done_slices, (ctl.next_slice + v_i) % 256) = 0 THEN
      v_slice := (ctl.next_slice + v_i) % 256;
      EXIT;
    END IF;
  END LOOP;

  IF v_slice IS NULL THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = jsonb_build_object('status', 'drained'),
           stopped_at = coalesce(stopped_at, clock_timestamp())
     WHERE job_name = 'spec-project-drain';
    IF to_regnamespace('cron') IS NOT NULL THEN
      PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'spec-project-drain';
    END IF;
    RETURN jsonb_build_object('ok', true, 'status', 'drained');
  END IF;

  v_run := 'spec_project_v1:drain:s' || lpad(v_slice::text, 3, '0') || ':'
           || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
  r := public.spec_project_v1(false, 100, v_run, NULL, v_slice);
  v_slice_done := coalesce((r->>'eligible_before')::int, 0) = 0
                  OR (coalesce((r->>'filled')::int, 0) < 100
                      AND coalesce((r->>'filled')::int, 0)
                          >= coalesce((r->>'eligible_before')::int, 0));
  IF v_slice_done THEN
    v_done_slices := set_bit(v_done_slices, v_slice, 1);
  END IF;
  v_all_done := v_done_slices = repeat('1', 256)::bit(256);
  v_status := CASE WHEN v_all_done THEN 'drained'
                   WHEN v_slice_done THEN 'slice_done'
                   ELSE 'ticked' END;

  UPDATE public.producer_drain_control
     SET last_tick_at = clock_timestamp(),
         last_result = r || jsonb_build_object('status', v_status, 'run_id', v_run, 'slice', v_slice),
         slices_done = v_done_slices,
         next_slice = CASE WHEN v_slice_done THEN (v_slice + 1) % 256 ELSE v_slice END,
         stopped_at = CASE WHEN v_all_done THEN clock_timestamp() ELSE stopped_at END
   WHERE job_name = 'spec-project-drain';

  IF v_all_done AND to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'spec-project-drain';
  END IF;

  RETURN r || jsonb_build_object('ok', true, 'status', v_status, 'run_id', v_run, 'slice', v_slice);
END;
$fn$;
REVOKE ALL ON FUNCTION public.spec_project_drain_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.spec_project_drain_v1() TO service_role;
COMMENT ON FUNCTION public.spec_project_drain_v1() IS
  'One stored tick of spec_project_v1(limit 100, one p_slice). Unique run_id per tick. Skips finished slices, pauses, yield, and unschedules when every slice is done. 20261201230000.';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
    PERFORM cron.schedule(
      'code-reading-retire-drain',
      '7-59/12 * * * *',
      $cmd$SET statement_timeout = '600s'; SET lock_timeout = '5s'; SELECT public.code_reading_retire_drain_v1() WHERE NOT public.auction_close_yield('code-reading-retire-drain');$cmd$
    );
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'spec-project-drain';
    PERFORM cron.schedule(
      'spec-project-drain',
      '2-59/5 * * * *',
      $cmd$SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.spec_project_drain_v1() WHERE NOT public.auction_close_yield('spec-project-drain');$cmd$
    );
  END IF;
END
$cron$;

commit;
