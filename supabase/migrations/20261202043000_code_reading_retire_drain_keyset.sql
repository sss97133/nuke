-- code-reading-retire-drain: keyset cursor, one polarity pass, bounded ticks (20261202043000).
--
-- WHY. The drain from 20261201230000 called code_reading_non_asserted_retire_v1(false, 100), which scans
-- vehicle_code_readings (4.8M rows, 2.4 GB) from the FIRST uuid and runs code_reading_polarity_v1 on every
-- active row until it finds 100 non-asserted ones, and does that twice (count, then pick). The asserted rows
-- it skips are never retired, so the prefix it re-reads grows every tick: 135,128 active rows below the last
-- retired id by 2026-12-02. Ticks went 8:56 -> 9:26 -> 10:00 timeout; all 8 ticks from 02:31 to 04:19 UTC
-- were cancelled at 600 s and rolled back (zero rows retired) while running 10 of every 12 minutes.
-- That IO evicted the cache the app reads from: at 04:16:37-04:16:44 UTC classified_ask_board,
-- get_user_profile_photos, popup_vehicle_intel, get_make_model_terminal and the auction_events listing read
-- all hit the 15 s anon/authenticated timeout together. classified_ask_board with Skylar's params
-- (72 h, 36.07,-114.82, 100 mi, newest, 40) ran 7,439 ms cold (10,830 blocks read) vs 481 ms warm.
--
-- WHAT.
-- 1. code_reading_non_asserted_retire_after_v1(p_after, p_scan, p_run_id): reads the next p_scan active
--    readings after p_after in id order, evaluates polarity ONCE per row, retires the non-asserted ones with
--    the same backup + receipt as v1, and returns the cursor (last id scanned). Measured: 2,000 rows ~4-6 s
--    cold, ~1.4% non-asserted.
-- 2. code_reading_retire_drain_v1 keeps its pause / stop / auction_close_yield gates and run_id receipts,
--    but advances the cursor stored in producer_drain_control.last_result->>'cursor' (seeded from the highest
--    reading already retired). Every tick does bounded work; it stops when the cursor reaches the end.
--    Paused / yielded ticks keep the cursor.
-- 3. Cron: every 3 minutes with statement_timeout 60 s (was every 12 minutes with 600 s).
-- 4. Un-pauses the drain (paused at 2026-12-02 00:28 AST while this was diagnosed).
-- No table or column changes. No deletes. Readings retired stay reversible by run_id via code_reading_retire_backup.
-- REVERT: supabase/rollbacks/20261202043000_code_reading_retire_drain_keyset_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.code_reading_non_asserted_retire_after_v1(
  p_after uuid DEFAULT NULL, p_scan integer DEFAULT 2000, p_run_id text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_run text;
  v_scanned int;
  v_flagged int;
  v_cursor uuid;
  v_n int := 0;
BEGIN
  IF p_scan IS NULL OR p_scan < 1 OR p_scan > 20000 THEN
    RAISE EXCEPTION 'code_reading_non_asserted_retire_after_v1: p_scan must be 1..20000';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'code_reading_non_asserted_retire_v1:after:'
                    || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'));

  CREATE TEMP TABLE IF NOT EXISTS _crr_scan (id uuid PRIMARY KEY, non_asserted boolean) ON COMMIT DROP;
  TRUNCATE _crr_scan;
  INSERT INTO _crr_scan (id, non_asserted)
  SELECT s.id, public.code_reading_polarity_v1(s.id) IS DISTINCT FROM 'asserted'
    FROM (SELECT r.id FROM public.vehicle_code_readings r
           WHERE r.state = 'active' AND (p_after IS NULL OR r.id > p_after)
           ORDER BY r.id LIMIT p_scan) s;
  SELECT count(*), count(*) FILTER (WHERE non_asserted) INTO v_scanned, v_flagged FROM _crr_scan;
  SELECT id INTO v_cursor FROM _crr_scan ORDER BY id DESC LIMIT 1;

  INSERT INTO public.code_reading_retire_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE code_reading_retire_runs.reverted_at IS NOT NULL OR code_reading_retire_runs.dry_run;

  IF v_flagged > 0 THEN
    WITH picked AS (
      SELECT r.id, r.state, r.run_id AS old_run
        FROM public.vehicle_code_readings r
        JOIN _crr_scan s ON s.id = r.id AND s.non_asserted
       WHERE r.state = 'active'
       FOR UPDATE OF r SKIP LOCKED
    ), backed AS (
      INSERT INTO public.code_reading_retire_backup (run_id, reading_id, old_state, old_run_id)
      SELECT v_run, p.id, p.state, p.old_run FROM picked p
      ON CONFLICT (run_id, reading_id) DO NOTHING
      RETURNING reading_id
    )
    UPDATE public.vehicle_code_readings r
       SET state = 'reverted', reverted_at = now(), run_id = v_run
     WHERE r.id IN (SELECT reading_id FROM backed);
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;

  UPDATE public.code_reading_retire_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('retired', v_n, 'scanned', v_scanned, 'non_asserted', v_flagged,
                                      'after', p_after, 'cursor', v_cursor, 'scan', p_scan,
                                      'end', v_scanned < p_scan)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('ok', true, 'run_id', v_run, 'retired', v_n, 'scanned', v_scanned,
                            'non_asserted', v_flagged, 'cursor', coalesce(v_cursor, p_after),
                            'end', v_scanned < p_scan);
END;
$fn$;
REVOKE ALL ON FUNCTION public.code_reading_non_asserted_retire_after_v1(uuid, integer, text) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.code_reading_non_asserted_retire_after_v1(uuid, integer, text) IS
  'Retire non-asserted active code readings in the next p_scan ids after p_after; one polarity pass; returns cursor. 20261202043000.';

CREATE OR REPLACE FUNCTION public.code_reading_retire_drain_v1()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  ctl public.producer_drain_control%ROWTYPE;
  v_prev jsonb;
  v_after uuid;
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
  v_prev := coalesce(ctl.last_result, '{}'::jsonb);
  IF ctl.paused THEN
    UPDATE public.producer_drain_control
       SET last_tick_at = clock_timestamp(),
           last_result = v_prev || jsonb_build_object('status', 'paused')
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
           last_result = v_prev || jsonb_build_object('status', 'yielded')
     WHERE job_name = 'code-reading-retire-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'yielded');
  END IF;

  IF v_prev ? 'cursor' THEN
    v_after := nullif(v_prev->>'cursor', '')::uuid;
  ELSE
    -- Seed: v1 retired in id order, so everything active below the highest retired id was already judged.
    SELECT b.reading_id INTO v_after FROM public.code_reading_retire_backup b
     WHERE b.run_id LIKE 'code_reading_non_asserted_retire_v1%'
     ORDER BY b.reading_id DESC LIMIT 1;
  END IF;

  v_run := 'code_reading_non_asserted_retire_v1:drain:'
           || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
  r := public.code_reading_non_asserted_retire_after_v1(v_after, 2000, v_run);
  v_done := coalesce((r->>'end')::boolean, false);
  v_status := CASE WHEN v_done THEN 'drained' ELSE 'ticked' END;

  UPDATE public.producer_drain_control
     SET last_tick_at = clock_timestamp(),
         last_result = r || jsonb_build_object('status', v_status, 'run_id', v_run,
                                               'cursor', r->>'cursor', 'seeded_from', v_after),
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

DO $cr$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL
     AND EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'code-reading-retire-drain') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
    PERFORM cron.schedule(
      'code-reading-retire-drain',
      '1-59/3 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.code_reading_retire_drain_v1() WHERE NOT public.auction_close_yield('code-reading-retire-drain');$cmd$
    );
  END IF;
END
$cr$;

UPDATE public.producer_drain_control
   SET paused = false
 WHERE job_name = 'code-reading-retire-drain' AND paused;

commit;
