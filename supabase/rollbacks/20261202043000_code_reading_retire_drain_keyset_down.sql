-- Rollback for 20261202043000_code_reading_retire_drain_keyset.sql.
-- Restores the 20261201230000 drain body and its 12-minute / 600 s cron, pauses the drain (the old body
-- timed out on every tick from 2026-12-02 02:31 UTC; un-pause deliberately), and drops the new helper.
-- Readings retired by the keyset drain are NOT un-retired here; revert those by run_id from
-- public.code_reading_retire_backup (run_id LIKE 'code_reading_non_asserted_retire_v1:drain:%') if needed.
begin;
set local lock_timeout = '5s';

UPDATE public.producer_drain_control SET paused = true WHERE job_name = 'code-reading-retire-drain';

CREATE OR REPLACE FUNCTION public.code_reading_retire_drain_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
$function$;
REVOKE ALL ON FUNCTION public.code_reading_retire_drain_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.code_reading_retire_drain_v1() TO service_role;

DO $cr$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
    PERFORM cron.schedule(
      'code-reading-retire-drain',
      '7-59/12 * * * *',
      $cmd$SET statement_timeout = '600s'; SET lock_timeout = '5s'; SELECT public.code_reading_retire_drain_v1() WHERE NOT public.auction_close_yield('code-reading-retire-drain');$cmd$
    );
  END IF;
END
$cr$;

DROP FUNCTION IF EXISTS public.code_reading_non_asserted_retire_after_v1(uuid, integer, text);
commit;
