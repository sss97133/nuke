-- GB-15 round 3 (2026-12-08). code-reading-retire-drain precomputes candidates (time-boxed) and retires set-based.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- GB-15 r3 (2026-12-08): code-reading-retire-drain precomputes its candidates. v1 judged a fixed 2,000 readings
-- (one TOAST text fetch + rule regex each, ~4 ms warm, up to 30 ms cold) in one statement and timed out at 60 s
-- under IO pressure, rolling back the whole batch. v2 judges readings one at a time against a clock (budget),
-- stores the non-asserted ones in code_reading_retire_candidates, advances the cursor only past judged rows, and
-- retires from the precomputed set in one set-based step with the same backup and run receipts as v1.
CREATE TABLE IF NOT EXISTS public.code_reading_retire_candidates (
  reading_id uuid PRIMARY KEY,
  polarity text NOT NULL,
  judged_at timestamptz NOT NULL DEFAULT now(),
  judged_run text,
  retired_run text
);
COMMENT ON TABLE public.code_reading_retire_candidates IS
  'GB-15 r3: readings judged non-asserted by code_reading_polarity_v1, precomputed by code_reading_retire_drain_v2 and retired from here (retired_run set). Asserted readings are not stored.';
CREATE INDEX IF NOT EXISTS code_reading_retire_candidates_open_idx
  ON public.code_reading_retire_candidates (reading_id) WHERE retired_run IS NULL;

CREATE OR REPLACE FUNCTION public.code_reading_retire_drain_v2(p_budget_ms integer DEFAULT 8000, p_scan integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  ctl public.producer_drain_control%ROWTYPE;
  t0 timestamptz := clock_timestamp();
  v_budget interval := make_interval(secs => least(greatest(coalesce(p_budget_ms, 8000), 500), 40000) / 1000.0);
  v_scan integer := least(greatest(coalesce(p_scan, 5000), 1), 20000);
  v_prev jsonb;
  v_after uuid;
  v_cursor uuid;
  v_run text;
  v_pol text;
  v_fetched integer := 0;
  v_judged integer := 0;
  v_flagged integer := 0;
  v_retired integer := 0;
  v_out_of_time boolean := false;
  v_done boolean;
  v_status text;
  r record;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('code_reading_retire_drain_v1')) THEN
    RETURN jsonb_build_object('ok', true, 'status', 'already_running');
  END IF;
  SELECT c.* INTO ctl FROM public.producer_drain_control c
   WHERE c.job_name = 'code-reading-retire-drain' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'code_reading_retire_drain_v2: missing producer_drain_control row';
  END IF;
  v_prev := coalesce(ctl.last_result, '{}'::jsonb);
  IF ctl.paused THEN
    UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(),
           last_result = v_prev || jsonb_build_object('status', 'paused')
     WHERE job_name = 'code-reading-retire-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'paused');
  END IF;
  IF ctl.stopped_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'status', 'stopped');
  END IF;
  IF public.auction_close_yield('code-reading-retire-drain') THEN
    UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(),
           last_result = v_prev || jsonb_build_object('status', 'yielded')
     WHERE job_name = 'code-reading-retire-drain';
    RETURN jsonb_build_object('ok', true, 'status', 'yielded');
  END IF;

  IF v_prev ? 'cursor' THEN
    v_after := nullif(v_prev->>'cursor', '')::uuid;
  ELSE
    SELECT b.reading_id INTO v_after FROM public.code_reading_retire_backup b
     WHERE b.run_id LIKE 'code_reading_non_asserted_retire_v1%'
     ORDER BY b.reading_id DESC LIMIT 1;
  END IF;
  v_cursor := v_after;
  v_run := 'code_reading_non_asserted_retire_v1:drain2:' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');

  -- 1. Precompute: judge readings past the cursor until the clock runs out.
  FOR r IN
    SELECT x.id FROM public.vehicle_code_readings x
     WHERE x.state = 'active' AND (v_after IS NULL OR x.id > v_after)
     ORDER BY x.id LIMIT v_scan
  LOOP
    v_fetched := v_fetched + 1;
    IF clock_timestamp() - t0 > v_budget THEN
      v_out_of_time := true;
      EXIT;
    END IF;
    v_pol := public.code_reading_polarity_v1(r.id);
    IF v_pol IS DISTINCT FROM 'asserted' THEN
      INSERT INTO public.code_reading_retire_candidates (reading_id, polarity, judged_run)
      VALUES (r.id, coalesce(v_pol, 'unknown'), v_run)
      ON CONFLICT (reading_id) DO UPDATE SET polarity = EXCLUDED.polarity, judged_at = now(), judged_run = EXCLUDED.judged_run
        WHERE code_reading_retire_candidates.retired_run IS NULL;
      v_flagged := v_flagged + 1;
    END IF;
    v_judged := v_judged + 1;
    v_cursor := r.id;
  END LOOP;
  v_done := NOT v_out_of_time AND v_fetched < v_scan;

  -- 2. Retire from the precomputed set (same backup + receipt shape as v1, so the v1 revert path still applies).
  INSERT INTO public.code_reading_retire_runs (run_id, dry_run) VALUES (v_run, false)
  ON CONFLICT (run_id) DO NOTHING;
  WITH picked AS (
    SELECT x.id, x.state, x.run_id AS old_run
      FROM public.code_reading_retire_candidates k
      JOIN public.vehicle_code_readings x ON x.id = k.reading_id
     WHERE k.retired_run IS NULL AND x.state = 'active'
     LIMIT 5000
       FOR UPDATE OF x SKIP LOCKED
  ), backed AS (
    INSERT INTO public.code_reading_retire_backup (run_id, reading_id, old_state, old_run_id)
    SELECT v_run, p.id, p.state, p.old_run FROM picked p
    ON CONFLICT (run_id, reading_id) DO NOTHING
    RETURNING reading_id
  ), upd AS (
    UPDATE public.vehicle_code_readings x
       SET state = 'reverted', reverted_at = now(), run_id = v_run
     WHERE x.id IN (SELECT reading_id FROM backed)
    RETURNING x.id
  )
  UPDATE public.code_reading_retire_candidates k SET retired_run = v_run
   WHERE k.reading_id IN (SELECT id FROM upd);
  GET DIAGNOSTICS v_retired = ROW_COUNT;

  UPDATE public.code_reading_retire_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('retired', v_retired, 'scanned', v_judged, 'non_asserted', v_flagged,
                                      'after', v_after, 'cursor', v_cursor, 'scan', v_scan, 'end', v_done,
                                      'precomputed', true)
   WHERE run_id = v_run;

  v_status := CASE WHEN v_done THEN 'drained' ELSE 'ticked' END;
  UPDATE public.producer_drain_control
     SET last_tick_at = clock_timestamp(),
         last_result = jsonb_build_object('ok', true, 'status', v_status, 'run_id', v_run, 'cursor', v_cursor,
                                          'seeded_from', v_after, 'scanned', v_judged, 'non_asserted', v_flagged,
                                          'retired', v_retired, 'end', v_done, 'version', 2,
                                          'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000)),
         stopped_at = CASE WHEN v_done THEN clock_timestamp() ELSE stopped_at END
   WHERE job_name = 'code-reading-retire-drain';

  IF v_done THEN
    -- Disable (never delete) the job once drained.
    PERFORM cron.alter_job(j.jobid, active := false) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
  END IF;

  RETURN jsonb_build_object('ok', true, 'status', v_status, 'run_id', v_run, 'scanned', v_judged,
                            'non_asserted', v_flagged, 'retired', v_retired, 'cursor', v_cursor, 'end', v_done,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END;
$function$;
COMMENT ON FUNCTION public.code_reading_retire_drain_v2(integer, integer) IS
  'GB-15 r3: time-boxed precompute of non-asserted code readings into code_reading_retire_candidates, then set-based retire. Replaces v1 in job code-reading-retire-drain; v1 is kept.';
REVOKE ALL ON FUNCTION public.code_reading_retire_drain_v2(integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.code_reading_retire_candidates FROM anon, authenticated;
ALTER TABLE public.code_reading_retire_candidates ENABLE ROW LEVEL SECURITY;

SELECT cron.alter_job(j.jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.code_reading_retire_drain_v2(8000) WHERE NOT public.auction_close_yield('code-reading-retire-drain');$c$) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
