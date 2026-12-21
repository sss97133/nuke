-- Advance retained projection work between short scheduled ticks. The 2026-12-16 09:13 UTC
-- window still held 20 ungraded rows after its first 100 were re-written on Dec 21. Cars
-- waited behind both that window and a sweep last completed on Dec 6. One exhausted car
-- read past 14,318 non-matches just to find 50 keys. Keep the existing clock, matcher,
-- auction/watch pauses, v1/v2 verification, transaction boundaries and closing read.
-- Contract: supabase/sql/test_retained_projection_tick_progress.sql
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';
SELECT pg_advisory_xact_lock(hashtextextended('retained_projection_grade_tick', 0));

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.retained_projection_grade_tick()'::regprocedure)
      NOT IN ('1b5b6b66f55025e904c774fe08055695', '8d7621404059524b82654d1ccfd6c4a1')
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.retained_projection_grade_ids(uuid[],text)'::regprocedure)
        <> '5d1a958552e8f1d8282a93b756b242e2' THEN
    RAISE EXCEPTION 'Retained projection grader changed since review';
  END IF;
END
$guard$;

ALTER TABLE public.retained_projection_grading_state
  ADD COLUMN IF NOT EXISTS next_stage text NOT NULL DEFAULT 'tail'
  CHECK (next_stage IN ('tail', 'sweep', 'inventory'));
COMMENT ON COLUMN public.retained_projection_grading_state.next_stage IS
  'First stage on the next unpaused call. Rotates before work so a timeout cannot starve the other stages.';

ALTER TABLE public.retained_projection_backfill_cars
  ADD COLUMN IF NOT EXISTS scan_observed_at timestamptz,
  ADD COLUMN IF NOT EXISTS scan_before_id uuid;
COMMENT ON COLUMN public.retained_projection_backfill_cars.scan_observed_at IS
  'Exclusive descending observation-time cursor for a completely processed page. NULL starts at the newest.';
COMMENT ON COLUMN public.retained_projection_backfill_cars.scan_before_id IS
  'Sort tie-breaker for scan_observed_at. The boundary survives removal of the row.';

-- Retry just the two measured exhausted picks once, with the smaller page. Replaying
-- this migration after either times out again must not grant another attempt.
DO $retry$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.retained_projection_grade_tick()'::regprocedure)
      = '1b5b6b66f55025e904c774fe08055695'
     AND EXISTS (SELECT 1 FROM public.retained_projection_grading_state WHERE id AND census_done AND NOT backfill_done)
     AND EXISTS (SELECT 1 FROM public.platform_config WHERE config_key='retained_projection_verdicts'
                 AND config_value->>'max_car_attempts'='3' AND config_value->>'enabled'='true') THEN
    UPDATE public.retained_projection_backfill_cars b
       SET attempts = 2
      FROM public.vehicles v
     WHERE (b.vehicle_id, b.projections) IN
           (('b442883b-24e2-4e5f-8896-bf96b9651958'::uuid, 3819),
            ('09d6a793-378d-47c8-8c66-9c6652371ec7'::uuid, 3245))
       AND v.id = b.vehicle_id AND v.is_public AND v.deleted_at IS NULL
       AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
       AND b.public_readable AND b.attempts = 3 AND b.graded_at IS NULL
       AND b.scan_observed_at IS NULL AND b.scan_before_id IS NULL;
  END IF;
END
$retry$;

CREATE OR REPLACE PROCEDURE public.retained_projection_grade_tick()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
  cfg jsonb := coalesce((SELECT c.config_value FROM public.platform_config c WHERE c.config_key = 'retained_projection_verdicts'), '{}');
  budget_ms int := least(greatest(CASE WHEN cfg->>'budget_ms' ~ '^\d{1,5}$' THEN (cfg->>'budget_ms')::int END, 3000), 5000);   -- under 2.5 s nothing would start
  chunk int := least(greatest(CASE WHEN cfg->>'chunk' ~ '^\d{1,4}$' THEN (cfg->>'chunk')::int END, 10), 500);
  sweep_min int := least(greatest(CASE WHEN cfg->>'sweep_rows_min' ~ '^\d{1,6}$' THEN (cfg->>'sweep_rows_min')::int END, 0), 100000);
  sweep_max int := least(greatest(CASE WHEN cfg->>'sweep_rows_max' ~ '^\d{1,6}$' THEN (cfg->>'sweep_rows_max')::int END, 0), 200000);
  target numeric := least(greatest(CASE WHEN cfg->>'target_miss_share' ~ '^0?\.\d{1,6}$' THEN (cfg->>'target_miss_share')::numeric END, 0.0001), 0.5);
  sweep_rows int;
  pause_min int := least(greatest(CASE WHEN cfg->>'pause_close_minutes' ~ '^\d{1,3}$' THEN (cfg->>'pause_close_minutes')::int END, 0), 240);
  -- watch rows: {"job": <cron jobname>, "max_run_seconds": n, "pause_on_failed_run": bool}; the signals are the job's
  -- own runs (a failed last run, a run longer than max_run_seconds or one still running past it), never its assay
  watch jsonb := CASE WHEN jsonb_typeof(cfg->'watch') = 'array' THEN cfg->'watch' ELSE '[]'::jsonb END;
  t0 timestamptz := clock_timestamp();
  until timestamptz;
  st public.retained_projection_grading_state;
  fns oid[];
  key text;
  ids uuid[];
  batch uuid[];
  i int;
  wm_hi timestamptz;
  last_si text; last_id uuid;
  n_tail int := 0; n_backfill int := 0; n_census int := 0; n_cars int := 0; n_swept int := 0; n_stale int := 0; pause text;
  -- census_adaptive_v1 (20261126111500): census_rows is the ceiling of the persisted page size census_step, census_rows_min
  -- its floor; census_grow_below_ms / census_shrink_above_ms move it; max_census_attempts kills at the floor skip a page.
  census_rows int := least(greatest(coalesce(CASE WHEN cfg->>'census_rows' ~ '^\d{1,5}$' THEN (cfg->>'census_rows')::int END, 1000), 1), 10000);
  census_min int := least(greatest(coalesce(CASE WHEN cfg->>'census_rows_min' ~ '^\d{1,5}$' THEN (cfg->>'census_rows_min')::int END, 100), 1), 10000);
  census_grow_ms int := least(coalesce(CASE WHEN cfg->>'census_grow_below_ms' ~ '^\d{1,5}$' THEN (cfg->>'census_grow_below_ms')::int END, 700), 7500);
  census_shrink_ms int := least(coalesce(CASE WHEN cfg->>'census_shrink_above_ms' ~ '^\d{1,5}$' THEN (cfg->>'census_shrink_above_ms')::int END, 2000), 7500);
  census_max_attempts int := least(greatest(coalesce(CASE WHEN cfg->>'max_census_attempts' ~ '^\d{1,3}$' THEN (cfg->>'max_census_attempts')::int END, 3), 1), 100);
  cpage int; cpage_t timestamptz; cpage_ms int; cskip boolean;
  yielding boolean;   -- auction_close_yield_v1
  first_stage text; stages text[]; stage text;
  before_time timestamptz; before_id uuid; page_time timestamptz; page_id uuid; page_rows int;
  vids uuid[]; car uuid; n int;
  max_attempts int := least(greatest(CASE WHEN cfg->>'max_car_attempts' ~ '^\d{1,3}$' THEN (cfg->>'max_car_attempts')::int END, 1), 100);
BEGIN
  -- The role's 10 s statement_timeout covers the whole CALL (a COMMIT inside does not re-arm it). Work starts only
  -- inside a 5 s budget, and a step (a fingerprint batch, 0.85-1.4 s per 500 live; a chunk, 50 x 28 ms cold) starts
  -- only with 2.5 s of budget left, so the last one ends by about 7.5 s.
  IF budget_ms IS NULL THEN budget_ms := 5000; END IF;
  IF chunk IS NULL THEN chunk := 50; END IF;
  IF sweep_min IS NULL THEN sweep_min := 1000; END IF;
  IF sweep_max IS NULL OR sweep_max < sweep_min THEN sweep_max := greatest(sweep_min, 50000); END IF;
  IF target IS NULL THEN target := 0.01; END IF;
  IF pause_min IS NULL THEN pause_min := 15; END IF;
  until := t0 + make_interval(secs => budget_ms / 1000.0) - interval '2.5 seconds';   -- the last moment a step may start
  IF NOT pg_try_advisory_lock(hashtextextended('retained_projection_grade_tick', 0)) THEN RETURN; END IF;
  PERFORM set_config('lock_timeout', '2s', false);

  -- (each optional relation is tested in its own IF: plpgsql plans a whole condition, so a guard in the same
  --  expression would not stop a missing relation from failing the plan)
  IF coalesce(cfg->>'enabled', 'true') <> 'true' THEN
    pause := 'disabled';
  END IF;
  IF pause IS NULL AND pause_min > 0 AND to_regclass('public.monitored_auctions') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.monitored_auctions m
                WHERE m.is_live AND m.auction_end_time BETWEEN now() AND now() + make_interval(mins => pause_min)) THEN
      pause := format('lots closing within %s min', pause_min);
    END IF;
  END IF;
  -- auction_close_yield_v1 (20261126111500): the shared yield rule also pauses this job. public.auction_close_yield(job)
  -- reads platform_config 'auction_close_yield' (the jobs that yield; lots ending inside minutes_before_end, ended under
  -- minutes_after_end ago, or in soft close). Until that function and its rule row exist the pause_close_minutes test above
  -- stands alone; the call is dynamic so the tick plans without them.
  IF pause IS NULL AND to_regprocedure('public.auction_close_yield(text)') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.platform_config c WHERE c.config_key = 'auction_close_yield'
                AND jsonb_typeof(c.config_value->'jobs') = 'array') THEN
      EXECUTE 'SELECT public.auction_close_yield($1)' INTO yielding USING 'retained-projection-grade';
      IF yielding THEN pause := 'auction_close_yield'; END IF;
    END IF;
  END IF;
  IF pause IS NULL THEN
    SELECT format('%s: %s', w->>'job', CASE WHEN r.status = 'failed' THEN 'last run failed' ELSE 'run over max_run_seconds' END)
      INTO pause
      FROM jsonb_array_elements(watch) w
      JOIN cron.job j ON j.jobname = w->>'job'
      CROSS JOIN LATERAL (SELECT d.status, d.start_time, d.end_time FROM cron.job_run_details d
                           WHERE d.jobid = j.jobid ORDER BY d.runid DESC LIMIT 1) r
     WHERE (coalesce((w->>'pause_on_failed_run')::boolean, true) AND r.status = 'failed')
        OR (w->>'max_run_seconds' ~ '^\d{1,5}$'
            AND extract(epoch FROM coalesce(r.end_time, clock_timestamp()) - r.start_time) > (w->>'max_run_seconds')::int)
     LIMIT 1;
  END IF;
  IF pause IS NOT NULL THEN
    UPDATE public.retained_projection_grading_state
       SET last_run_at = t0, last_run = jsonb_build_object('paused', pause, 'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000)),
           paused_since = coalesce(paused_since, t0)
     WHERE id;
    PERFORM public.retained_projection_record_assay(t0);
    COMMIT;
    PERFORM pg_advisory_unlock(hashtextextended('retained_projection_grade_tick', 0));
    RETURN;
  END IF;

  fns := public.retained_projection_closure();
  key := public.retained_projection_body_key(fns);
  -- Turn before the first pick so a killed run cannot monopolize the next call.
  SELECT next_stage INTO first_stage FROM public.retained_projection_grading_state WHERE id;
  stages := CASE first_stage WHEN 'sweep' THEN ARRAY['sweep', 'tail', 'inventory']
                             WHEN 'inventory' THEN ARRAY['inventory', 'tail', 'sweep']
                             ELSE ARRAY['tail', 'sweep', 'inventory'] END;
  UPDATE public.retained_projection_grading_state SET closure = fns,
         tail_watermark = coalesce(tail_watermark, now() - interval '10 minutes'), paused_since = NULL,
         next_stage = CASE first_stage WHEN 'tail' THEN 'sweep' WHEN 'sweep' THEN 'inventory' ELSE 'tail' END
   WHERE id;
  COMMIT;

  FOREACH stage IN ARRAY stages LOOP
    IF stage = 'tail' THEN
      -- 1. tail: new projections, 10 minutes settled (a writer's open transaction commits rows with an earlier ingested_at),
      --    a 5-minute window at a time, graded a chunk per commit
      LOOP
        EXIT WHEN clock_timestamp() >= until;
        SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
        wm_hi := least(now() - interval '10 minutes', st.tail_watermark + interval '5 minutes');
        EXIT WHEN wm_hi <= st.tail_watermark + interval '30 seconds';   -- caught up (now() moves at each COMMIT)
        SELECT array_agg(o.id ORDER BY o.id) INTO batch FROM public.vehicle_observations o
         WHERE o.ingested_at > st.tail_watermark AND o.ingested_at <= wm_hi
           AND o.extraction_method = 'retained_listing_property_projection_v1'
           -- A current matcher version checkpoints both admissions and refusals. Readers verify
           -- input/body fingerprints and the sweep still regrades stale verdicts.
           AND NOT EXISTS (SELECT 1 FROM public.retained_projection_verdicts d WHERE d.projection_id = o.id AND d.body_key = key);
        i := 1;
        WHILE i <= coalesce(cardinality(batch), 0) AND clock_timestamp() < until LOOP
          n_tail := n_tail + public.retained_projection_grade_ids(batch[i:i + chunk - 1], key);
          COMMIT;
          i := i + chunk;
        END LOOP;
        EXIT WHEN i <= coalesce(cardinality(batch), 0);   -- out of budget inside the window: resume its remaining keys
        UPDATE public.retained_projection_grading_state SET tail_watermark = wm_hi WHERE id;
        COMMIT;
      END LOOP;
    ELSIF stage = 'sweep' THEN
      -- 2. sweep: re-fingerprint stored verdicts in projection_id order; regrade the ones that no longer count. A read never
      --    serves a stale verdict (verdicts_for recomputes input_fp), so the sweep only keeps the hit rate up. It is sized by
      --    the measured miss rate: with s verdicts going stale a minute and a pass of P minutes, about s*P/2 of them wait
      --    stale; holding that under target_miss_share of the V verdicts takes V/P = s/(2*target) rows a minute.
      SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
      sweep_rows := least(greatest(sweep_min,
                      CASE WHEN st.last_pass_minutes > 0 AND st.last_pass_stale IS NOT NULL
                           THEN ceil(st.last_pass_stale / st.last_pass_minutes / (2 * target))::int END), sweep_max);
      IF st.sweep_pass_started_at IS NULL THEN
        UPDATE public.retained_projection_grading_state SET sweep_pass_started_at = clock_timestamp() WHERE id;
        COMMIT;
      END IF;
      WHILE n_swept < sweep_rows AND clock_timestamp() < until LOOP
        SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
        SELECT array_agg(x.projection_id ORDER BY x.projection_id) INTO batch FROM (
          SELECT d.projection_id FROM public.retained_projection_verdicts d
           WHERE st.sweep_cursor IS NULL OR d.projection_id > st.sweep_cursor
           ORDER BY d.projection_id LIMIT chunk * 4) x;   -- GB-15 r3: 200-row sweep batches (a cold 500-row fingerprint batch ran 1.2 s+ and hit the 10 s limit under IO stalls)
        IF batch IS NULL THEN
          UPDATE public.retained_projection_grading_state
             SET sweep_cursor = NULL, sweep_passes = sweep_passes + 1, last_pass_stale = sweep_stale_this_pass,
                 last_pass_rows = sweep_rows_this_pass,
                 last_pass_minutes = round(extract(epoch FROM clock_timestamp() - coalesce(sweep_pass_started_at, clock_timestamp())) / 60, 3),
                 sweep_stale_this_pass = 0, sweep_rows_this_pass = 0, sweep_pass_started_at = clock_timestamp(),
                 last_pass_completed_at = clock_timestamp() WHERE id;
          COMMIT;
          EXIT;
        END IF;
        n_swept := n_swept + cardinality(batch);
        -- a verdict whose projection is gone is removed (the reader never counts it: it joins the live row)
        DELETE FROM public.retained_projection_verdicts d WHERE d.projection_id = ANY (batch)
           AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.id = d.projection_id);
        SELECT array_agg(d.projection_id) INTO ids
          FROM public.retained_projection_verdicts d
          LEFT JOIN public.retained_projection_input_fps_v(batch) f ON f.projection_id = d.projection_id   -- GB-15 r3: v1 verdicts compare as v1 (no mass regrade)
         WHERE d.projection_id = ANY (batch)
           AND (d.body_key IS DISTINCT FROM key OR f.input_fp IS DISTINCT FROM d.input_fp
                OR (f.p_time IS NOT NULL AND f.p_time > d.graded_at));
        i := 1;
        WHILE i <= coalesce(cardinality(ids), 0) AND clock_timestamp() < until LOOP
          PERFORM public.retained_projection_grade_ids(ids[i:i + chunk - 1], key);
          COMMIT;
          i := i + chunk;
        END LOOP;
        n_stale := n_stale + coalesce(cardinality(ids), 0);
        EXIT WHEN i <= coalesce(cardinality(ids), 0);   -- out of budget: the cursor stays, the next run re-reads this batch
        UPDATE public.retained_projection_grading_state
           SET sweep_cursor = batch[cardinality(batch)],
               sweep_stale_this_pass = sweep_stale_this_pass + coalesce(cardinality(ids), 0),
               sweep_rows_this_pass = sweep_rows_this_pass + cardinality(batch)
         WHERE id;
        COMMIT;
      END LOOP;
    ELSE
      -- 3a. census: count each car's projections once, by source_identifier keyset ('retained' .. 'retainee' bounds the
      --     prefix under the database collation; the LIKE and the method decide).
      --     census_adaptive_v1 (20261126111500): the page size is the persisted census_step, within census_rows_min ..
      --     census_rows. Each pick commits census_attempts + 1 before its select, so a run the 10 s timeout kills mid-page
      --     counts as an attempt (as a car's pick does). The next pick halves the page when the last one was killed, and
      --     counts kills afresh at the new size; at the floor, a page killed max_census_attempts times is skipped: the cursor
      --     moves past it, its rows add to census_skipped (red in v_retained_projection_backfill), its cars fall back to the
      --     gated matcher. A page that commits halves the size when it ran past census_shrink_above_ms and doubles it when it
      --     ran under census_grow_below_ms. Live 2026-11-26: a cold 2,000-row page (about 1,490 cars, each a key-share lock
      --     written to a vehicles row) ran past 7.5 s.
      IF census_min > census_rows THEN census_min := census_rows; END IF;
      LOOP
        EXIT WHEN clock_timestamp() >= until;
        SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
        EXIT WHEN st.census_done;
        cpage := least(greatest(coalesce(st.census_step, census_rows), census_min), census_rows);
        cskip := false;
        IF st.census_attempts > 0 AND cpage > census_min THEN
          cpage := greatest(census_min, cpage / 2);   -- the last pick was killed before its page committed
          st.census_attempts := 0;
        ELSIF st.census_attempts >= census_max_attempts THEN
          cskip := true;                              -- killed max_census_attempts times at the floor
        END IF;
        UPDATE public.retained_projection_grading_state
           SET census_step = cpage, census_attempts = st.census_attempts + 1 WHERE id;
        COMMIT;
        cpage_t := clock_timestamp();
        SELECT array_agg(x.vehicle_id), (array_agg(x.si ORDER BY x.si DESC, x.id DESC))[1], (array_agg(x.id ORDER BY x.si DESC, x.id DESC))[1], count(*)
          INTO vids, last_si, last_id, n
          FROM (SELECT o.id, o.source_identifier AS si, o.vehicle_id FROM public.vehicle_observations o
                 WHERE o.source_identifier >= coalesce(st.census_si, 'retained') AND o.source_identifier < 'retainee'
                   AND (st.census_si IS NULL OR (o.source_identifier, o.id) > (st.census_si, st.census_id))
                   AND o.source_identifier LIKE 'retained\_listing\_%'
                   AND o.extraction_method = 'retained_listing_property_projection_v1'
                 ORDER BY o.source_identifier, o.id LIMIT cpage) x;
        IF n = 0 THEN
          UPDATE public.retained_projection_grading_state
             SET census_done = true, census_attempts = 0, backfill_progress_at = clock_timestamp() WHERE id;
          COMMIT;
          EXIT;
        END IF;
        IF NOT cskip THEN
          INSERT INTO public.retained_projection_backfill_cars AS b (vehicle_id, projections, public_readable, censused_at)
          SELECT u.v, count(*), bool_or(v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'),
                 clock_timestamp()
            FROM unnest(vids) u(v) JOIN public.vehicles v ON v.id = u.v
           GROUP BY u.v
          ON CONFLICT (vehicle_id) DO UPDATE SET projections = b.projections + EXCLUDED.projections, censused_at = EXCLUDED.censused_at;
          n_census := n_census + n;
        END IF;
        cpage_ms := round(extract(epoch FROM clock_timestamp() - cpage_t) * 1000);
        UPDATE public.retained_projection_grading_state
           SET census_si = last_si, census_id = last_id, census_attempts = 0, census_step_ms = cpage_ms,
               census_skipped = census_skipped + CASE WHEN cskip THEN n ELSE 0 END,
               census_step = CASE WHEN cskip THEN cpage
                                  WHEN cpage_ms > census_shrink_ms THEN greatest(census_min, cpage / 2)
                                  WHEN cpage_ms < census_grow_ms THEN least(census_rows, cpage * 2)
                                  ELSE cpage END,
               backfill_progress_at = clock_timestamp() WHERE id;
        COMMIT;
      END LOOP;

      -- 3b. backfill: after the census, car by car in key order (publicly readable first, most projections first), a chunk
      --     of the car's ungraded projections per commit, superseded ones included (unmerge_vehicle can un-supersede a
      --     projection with its old ingested_at, which the tail never sees; its verdict, with o.is_superseded in input_fp,
      --     goes stale and the sweep regrades it); a car with none left is marked graded.
      LOOP
        EXIT WHEN clock_timestamp() >= until;
        SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
        EXIT WHEN NOT st.census_done OR st.backfill_done;
        IF max_attempts IS NULL THEN max_attempts := 3; END IF;
        SELECT b.vehicle_id, b.scan_observed_at, b.scan_before_id INTO car, before_time, before_id
          FROM public.retained_projection_backfill_cars b
         WHERE b.graded_at IS NULL AND b.attempts < max_attempts
         ORDER BY b.public_readable DESC, b.projections DESC, b.vehicle_id LIMIT 1;
        IF car IS NULL THEN   -- every car graded, or skipped after max_car_attempts (the progress view counts those red)
          UPDATE public.retained_projection_grading_state SET backfill_done = true, backfill_progress_at = clock_timestamp() WHERE id;
          COMMIT;
          EXIT;
        END IF;
        -- The pick is counted before the select and committed. It is cleared only when a chunk commits or the step ends
        -- normally, so a run the 10 s timeout kills before either leaves it counted, and a car that cannot finish is skipped
        -- after max_car_attempts instead of being picked every tick.
        UPDATE public.retained_projection_backfill_cars SET attempts = attempts + 1 WHERE vehicle_id = car;
        COMMIT;
        -- Page all of the car's rows using idx_observations_vehicle_time. Apply the
        -- method and verdict filters *after* the bound. Include superseded rows.
        WITH page AS MATERIALIZED (
          SELECT o.id, o.observed_at, o.extraction_method
            FROM public.vehicle_observations o
           WHERE o.vehicle_id = car
             AND o.observed_at <= coalesce(before_time, 'infinity'::timestamptz)
             AND (before_time IS NULL OR (o.observed_at, o.id) < (before_time, before_id))
           ORDER BY o.observed_at DESC, o.id DESC
           LIMIT chunk * 4
        )
        SELECT count(*), min(p.observed_at), (array_agg(p.id ORDER BY p.observed_at, p.id))[1],
               array_agg(p.id ORDER BY p.observed_at DESC, p.id DESC) FILTER (
                 WHERE p.extraction_method = 'retained_listing_property_projection_v1'
                   AND NOT EXISTS (SELECT 1 FROM public.retained_projection_verdicts d WHERE d.projection_id = p.id AND d.body_key = key))
          INTO page_rows, page_time, page_id, ids FROM page p;

        i := 1; n := NULL;
        WHILE i <= coalesce(cardinality(ids), 0) AND clock_timestamp() < until LOOP
          batch := ids[i:i + chunk - 1];
          n := public.retained_projection_grade_ids(batch, key);
          n_backfill := n_backfill + n;
          -- A missing input must never move the cursor past an ungraded row. Count the
          -- pick if it could grade nothing. Other committed verdicts survive a retry.
          IF n <> cardinality(batch) THEN
            IF n > 0 THEN
              UPDATE public.retained_projection_grading_state SET backfill_progress_at = clock_timestamp() WHERE id;
            END IF;
            COMMIT;
            EXIT;
          END IF;
          UPDATE public.retained_projection_backfill_cars SET attempts = 0 WHERE vehicle_id = car;
          UPDATE public.retained_projection_grading_state SET backfill_progress_at = clock_timestamp() WHERE id;
          COMMIT;
          i := i + chunk;
        END LOOP;
        IF i <= coalesce(cardinality(ids), 0) THEN
          -- Only the page read fit at the end of the budget. Undo the pick, without
          -- recording progress. A hard timeout still leaves its committed attempt.
          IF i = 1 AND n IS NULL THEN
            UPDATE public.retained_projection_backfill_cars SET attempts = attempts - 1 WHERE vehicle_id = car;
            COMMIT;
          END IF;
          EXIT;
        END IF;
        UPDATE public.retained_projection_backfill_cars
           SET attempts = 0,
               graded_at = CASE WHEN page_rows < chunk * 4 THEN clock_timestamp() END,
               scan_observed_at = CASE WHEN page_rows = chunk * 4 THEN page_time END,
               scan_before_id = CASE WHEN page_rows = chunk * 4 THEN page_id END
         WHERE vehicle_id = car;
        IF page_rows < chunk * 4 THEN n_cars := n_cars + 1; END IF;
        UPDATE public.retained_projection_grading_state SET backfill_progress_at = clock_timestamp() WHERE id;
        COMMIT;
      END LOOP;
    END IF;
  END LOOP;

  UPDATE public.retained_projection_grading_state
     SET last_run_at = t0,
         last_run = jsonb_build_object('first_stage', first_stage, 'tail', n_tail, 'swept', n_swept, 'sweep_rows', sweep_rows, 'stale', n_stale,
                                       'census', n_census, 'backfill', n_backfill, 'cars_graded', n_cars,
                                       'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000))
   WHERE id;
  COMMIT;   -- closing_read_v1 (20261126164000): the run's record lands before the closing read, which is bounded by
            -- assay_reserve_ms inside retained_projection_record_assay()
  PERFORM public.retained_projection_record_assay(t0);
  COMMIT;
  PERFORM pg_advisory_unlock(hashtextextended('retained_projection_grade_tick', 0));
END $procedure$;

COMMIT;
