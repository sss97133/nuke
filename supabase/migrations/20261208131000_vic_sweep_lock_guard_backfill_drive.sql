-- vic: lock guard for the landing sweep, and a committing backfill driver.
--
-- vic_sweep_v1 failed 6 of ~610 ticks (Dec 2-8) with "canceling statement due to statement
-- timeout ... while locking tuple in relation vehicles": the FK check on
-- vehicle_identity_candidates.vehicle_id takes KEY SHARE on the vehicle row and waited behind a
-- writer holding FOR UPDATE. The sweep now sets lock_timeout 2s and, on a lock wait, rolls back
-- that tick (run row included) and returns skipped; the watermark does not move, so the next tick
-- retries the same ids.
--
-- vic_backfill_drive(run_id, seconds, batch) calls vic_backfill_step(run_id, batch) repeatedly and
-- COMMITs after every step, so KEY SHARE locks are held for one batch only. A step that hits a lock
-- wait rolls back and is retried on the next call (its cursor did not move). When the run's pairs
-- are done it unschedules the 'vic-backfill' cron job if one exists. Not SECURITY DEFINER (a
-- procedure that commits cannot be); executable by postgres/service_role only.

CREATE OR REPLACE FUNCTION public.vic_sweep_v1(p_limit int DEFAULT 1000)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_wm timestamptz; v_ids uuid[]; v_max timestamptz; v_run text; v_res jsonb;
BEGIN
  SELECT max((scope->>'created_to')::timestamptz) INTO v_wm
    FROM vehicle_identity_candidate_runs WHERE mode = 'sweep' AND reverted_at IS NULL AND finished_at IS NOT NULL;
  v_wm := coalesce(v_wm, now() - interval '2 hours');
  SELECT array_agg(id ORDER BY created_at), max(created_at) INTO v_ids, v_max
    FROM (SELECT id, created_at FROM vehicles WHERE created_at > v_wm ORDER BY created_at LIMIT greatest(p_limit, 1)) s;
  IF v_ids IS NULL THEN RETURN jsonb_build_object('ids', 0, 'watermark', v_wm); END IF;
  BEGIN
    PERFORM set_config('lock_timeout', '2s', true);
    v_run := vic_start_run('sweep', jsonb_build_object('created_from', v_wm), 'migration:20261208131000');
    v_res := vic_produce_v1(v_ids, v_run);
    PERFORM vic_finish_run(v_run, v_res, jsonb_build_object('created_to', v_max, 'ids', cardinality(v_ids)));
  EXCEPTION WHEN lock_not_available THEN
    RETURN jsonb_build_object('skipped', 'lock_wait', 'ids', cardinality(v_ids), 'watermark', v_wm);
  END;
  RETURN v_res || jsonb_build_object('run_id', v_run);
END $$;

REVOKE ALL ON FUNCTION public.vic_sweep_v1(int) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE PROCEDURE public.vic_backfill_drive(p_run_id text, p_seconds int DEFAULT 45, p_batch int DEFAULT 50)
LANGUAGE plpgsql
AS $$
DECLARE v_until timestamptz := clock_timestamp() + make_interval(secs => greatest(least(p_seconds, 240), 1));
        v_res jsonb; v_done boolean := false; v_steps int := 0; v_skips int := 0;
BEGIN
  WHILE clock_timestamp() < v_until AND NOT v_done LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      v_res := public.vic_backfill_step(p_run_id, p_batch);
      v_done := coalesce((v_res->>'done')::boolean, false);
      v_steps := v_steps + 1;
    EXCEPTION WHEN lock_not_available THEN
      v_skips := v_skips + 1;
      IF v_skips >= 5 THEN EXIT; END IF;
    END;
    COMMIT;
  END LOOP;
  IF v_done AND EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vic-backfill') THEN
    PERFORM cron.unschedule('vic-backfill');
    COMMIT;
  END IF;
  RAISE NOTICE 'vic_backfill_drive % steps=% lock_skips=% done=%', p_run_id, v_steps, v_skips, v_done;
END $$;

REVOKE ALL ON PROCEDURE public.vic_backfill_drive(text, int, int) FROM PUBLIC, anon, authenticated;
