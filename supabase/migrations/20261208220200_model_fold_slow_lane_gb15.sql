-- GB-15 round 3 (2026-12-08). model-fold-tick: per-vehicle weight, slow lane for heavy cars, one fold stage committed per slow-lane run.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- GB-15 r3 (748 model-fold-tick): per-vehicle weight and a slow lane on the work queue. Additive only.
SET lock_timeout = '5s';
ALTER TABLE public.model_fold_work
  ADD COLUMN IF NOT EXISTS fold_lane text NOT NULL DEFAULT 'normal',
  ADD COLUMN IF NOT EXISTS weight_ms integer,
  ADD COLUMN IF NOT EXISTS slow_stages text[],
  ADD COLUMN IF NOT EXISTS slow_inflight text,
  ADD COLUMN IF NOT EXISTS slow_stage_errors jsonb,
  ADD COLUMN IF NOT EXISTS slow_claim_dirty_at timestamptz;
DO $c$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'model_fold_work_fold_lane_check') THEN
    ALTER TABLE public.model_fold_work ADD CONSTRAINT model_fold_work_fold_lane_check CHECK (fold_lane IN ('normal', 'slow'));
  END IF;
END $c$;
COMMENT ON COLUMN public.model_fold_work.fold_lane IS 'normal: model_fold_tick (6 s budget, 10 s statement limit). slow: model_fold_slow_begin/run fold one stage per committed run with 50 s. A car moves to slow when its last fold took >= 3000 ms or a tick ended while folding it.';
COMMENT ON COLUMN public.model_fold_work.weight_ms IS 'Per-vehicle weight: the longest vehicle fold of the last 14 days (model_fold_tick_runs.ms), refreshed on each successful fold.';
COMMENT ON COLUMN public.model_fold_work.slow_stages IS 'Slow lane: stages still to fold for the current lease.';
COMMENT ON COLUMN public.model_fold_work.slow_inflight IS 'Slow lane: the stage the last run started; if still set at the next begin, that stage did not finish and is skipped with an error.';
-- GB-15 r3: seed weights from fold history and route heavy and dead cars to the slow lane.
SET lock_timeout = '5s';
UPDATE public.model_fold_work w SET weight_ms = s.mx
  FROM (SELECT vehicle_id, max(ms) mx FROM public.model_fold_tick_runs
         WHERE at > now() - interval '14 days' AND coalesce(fold_phase, 'vehicle') = 'vehicle' AND vehicle_id IS NOT NULL
         GROUP BY 1 HAVING max(ms) >= 1000) s
 WHERE w.vehicle_id = s.vehicle_id AND w.weight_ms IS DISTINCT FROM s.mx;
UPDATE public.model_fold_work SET fold_lane = 'slow' WHERE weight_ms >= 3000 AND fold_lane <> 'slow';
UPDATE public.model_fold_work SET fold_lane = 'slow', state = 'pending', attempts = 0, next_attempt_at = now(),
       last_error = last_error || ' (GB-15 r3: revived into the slow lane)', updated_at = now()
 WHERE state = 'dead';

-- r3_748_fold_one forward patch of public.model_fold_one(uuid,uuid,jsonb,uuid[]) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure;
  IF md5(src) = '0bb8294caa60860f7188a926c0fcc68c' THEN RAISE NOTICE 'r3_748_fold_one: already applied'; RETURN; END IF;
  IF md5(src) <> 'ff193df5674f41e4140ef23ccb0974a7' THEN RAISE EXCEPTION 'r3_748_fold_one: live body md5 % is not the expected ff193df5674f41e4140ef23ccb0974a7', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
$gbq$, ''))) / length($gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_fold_one: anchor found % times', n; END IF;
  d := replace(d, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
$gbq$, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  -- GB-15 r3 slow lane: model_fold_slow_run folds one stage per committed run (p_cfg.only_stages)
  if jsonb_typeof(p_cfg -> 'only_stages') = 'array' then
    v_stages := array(select s from unnest(v_stages) s
                       where s in (select jsonb_array_elements_text(p_cfg -> 'only_stages')));
  end if;
$gbq$);
  EXECUTE d;
END $gb15$;

-- r3_748_tick forward patch of public.model_fold_tick() (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_tick()'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_tick()'::regprocedure;
  IF md5(src) = '1301a4100d9f65c3b6e546fbdc52cc0f' THEN RAISE NOTICE 'r3_748_tick: already applied'; RETURN; END IF;
  IF md5(src) <> 'fd7d7a438db0f33ee63721ba67ed7ca7' THEN RAISE EXCEPTION 'r3_748_tick: live body md5 % is not the expected fd7d7a438db0f33ee63721ba67ed7ca7', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now()
$gbq$, ''))) / length($gbq$     where w.state = 'pending' and w.next_attempt_at <= now()
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now()
$gbq$, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now() and w.fold_lane = 'normal' /* GB-15 r3: heavy cars fold in model-fold-slow */
$gbq$);
  n := (length(d) - length(replace(d, $gbq$  update public.model_fold_work w set state=case when w.attempts>=v_maxatt then 'dead' else 'pending' end,
   next_attempt_at=now()+make_interval(secs=>least(3600,60*power(2,w.attempts)::int)),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel)',updated_at=now()
$gbq$, ''))) / length($gbq$  update public.model_fold_work w set state=case when w.attempts>=v_maxatt then 'dead' else 'pending' end,
   next_attempt_at=now()+make_interval(secs=>least(3600,60*power(2,w.attempts)::int)),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel)',updated_at=now()
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$  update public.model_fold_work w set state=case when w.attempts>=v_maxatt then 'dead' else 'pending' end,
   next_attempt_at=now()+make_interval(secs=>least(3600,60*power(2,w.attempts)::int)),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel)',updated_at=now()
$gbq$, $gbq$  -- GB-15 r3: a car whose fold outran the tick's statement limit moves to the slow lane (one stage per committed run)
  update public.model_fold_work w set state='pending',fold_lane='slow',fold_stage='normal',attempts=0,
   next_attempt_at=now(),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel); moved to slow lane',updated_at=now()
$gbq$);
  n := (length(d) - length(replace(d, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', updated_at = now()
$gbq$, ''))) / length($gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', updated_at = now()
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', updated_at = now()
$gbq$, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', fold_lane = 'slow', updated_at = now()
$gbq$);
  n := (length(d) - length(replace(d, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
$gbq$, ''))) / length($gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
$gbq$, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
             weight_ms = (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh),
             fold_lane = case when (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh) >= 3000
                              then 'slow' else 'normal' end,
$gbq$);
  EXECUTE d;
END $gb15$;

-- GB-15 r3 (748): slow lane for heavy cars. Each cron run is: begin() [commit] run(). begin() picks the next stage and
-- commits that choice; run() folds just that stage under a 50 s limit. A stage that times out rolls back only its own
-- run; the next begin() sees it still in flight, records the error and moves on, so one slow step never cancels the rest.
CREATE OR REPLACE FUNCTION public.model_fold_slow_begin() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'public' AS $f$
DECLARE
  cfg jsonb := public.model_fold_config();
  w public.model_fold_work;
  v_stages text[];
  v_settle interval := make_interval(secs => coalesce((cfg ->> 'settle_seconds')::int, 300));
  v_maxdelay interval := make_interval(secs => coalesce((cfg ->> 'max_delay_seconds')::int, 1800));
BEGIN
  IF NOT coalesce((cfg ->> 'enabled')::boolean, false) THEN RETURN jsonb_build_object('skipped', 'disabled'); END IF;
  IF public.auction_close_yield('model-fold-tick') THEN RETURN jsonb_build_object('skipped', 'auction_close_yield'); END IF;
  -- A car already leased to the slow lane continues with its next stage.
  SELECT * INTO w FROM public.model_fold_work
   WHERE state = 'leased' AND fold_lane = 'slow' AND slow_stages IS NOT NULL
   ORDER BY updated_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF FOUND THEN
    IF w.slow_inflight IS NOT NULL THEN
      -- The previous run did not finish this stage (statement limit or cancel): record it, skip it.
      w.slow_stage_errors := coalesce(w.slow_stage_errors, '{}'::jsonb)
        || jsonb_build_object(w.slow_inflight, 'did not finish within the slow-lane statement limit');
      w.slow_stages := array_remove(w.slow_stages, w.slow_inflight);
    END IF;
    UPDATE public.model_fold_work SET slow_stages = w.slow_stages, slow_stage_errors = w.slow_stage_errors,
           slow_inflight = w.slow_stages[1], leased_until = now() + interval '15 minutes', updated_at = now()
     WHERE vehicle_id = w.vehicle_id;
    RETURN jsonb_build_object('vehicle', w.vehicle_id, 'stage', w.slow_stages[1], 'left', cardinality(w.slow_stages));
  END IF;
  SELECT * INTO w FROM public.model_fold_work
   WHERE state = 'pending' AND fold_lane = 'slow' AND next_attempt_at <= now()
     AND (dirty_at <= now() - v_settle OR first_dirty_at <= now() - v_maxdelay)
   ORDER BY priority, dirty_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('idle', true); END IF;
  SELECT g.stages INTO v_stages FROM public.model_fold_stages_for(w.vehicle_id) g;
  v_stages := coalesce(v_stages, '{}');
  UPDATE public.model_fold_work SET state = 'leased', attempts = attempts + 1, lease_tick = gen_random_uuid(),
         leased_until = now() + interval '15 minutes', slow_stages = v_stages, slow_inflight = v_stages[1],
         slow_stage_errors = NULL, slow_claim_dirty_at = dirty_at, updated_at = now()
   WHERE vehicle_id = w.vehicle_id;
  RETURN jsonb_build_object('vehicle', w.vehicle_id, 'claimed', true, 'stage', v_stages[1], 'stages', v_stages);
END $f$;

CREATE OR REPLACE FUNCTION public.model_fold_slow_run() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'public' AS $f$
DECLARE
  cfg jsonb := public.model_fold_config();
  w public.model_fold_work;
  v_stage text; v_first boolean; r jsonb; v_err text; v_left text[]; v_key text; t0 timestamptz := clock_timestamp();
  v_errs jsonb;
BEGIN
  SELECT * INTO w FROM public.model_fold_work
   WHERE state = 'leased' AND fold_lane = 'slow' AND slow_stages IS NOT NULL
   ORDER BY updated_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('idle', true); END IF;
  v_stage := w.slow_inflight;
  v_errs := w.slow_stage_errors;
  IF v_stage IS NOT NULL THEN
    v_first := w.slow_stage_errors IS NULL AND v_stage = (SELECT g.stages[1] FROM public.model_fold_stages_for(w.vehicle_id) g);
    BEGIN
      r := public.model_fold_one(w.lease_tick, w.vehicle_id,
             cfg || jsonb_build_object('harness_phase_isolated', v_stage <> 'harness', 'only_stages', jsonb_build_array(v_stage)),
             CASE WHEN v_first THEN coalesce(w.edited_origins, '{}') ELSE '{}'::uuid[] END);
    EXCEPTION
      WHEN query_canceled THEN RAISE;   -- statement limit: roll back this run only; begin() records it next time
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err = message_text;
        v_errs := coalesce(v_errs, '{}'::jsonb) || jsonb_build_object(v_stage, left(v_err, 300));
    END;
  END IF;
  v_left := array_remove(w.slow_stages, v_stage);
  IF cardinality(v_left) > 0 THEN
    UPDATE public.model_fold_work SET slow_stages = v_left, slow_inflight = NULL, slow_stage_errors = v_errs,
           weight_ms = greatest(coalesce(weight_ms, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int),
           leased_until = now() + interval '15 minutes', updated_at = now()
     WHERE vehicle_id = w.vehicle_id;
    RETURN jsonb_build_object('vehicle', w.vehicle_id, 'stage', v_stage, 'ok', v_errs IS NULL OR NOT v_errs ? v_stage,
                              'left', cardinality(v_left), 'ms', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  END IF;
  -- All stages attempted. Clean: done (or pending if new evidence arrived). Any stage error: back off 1 h and keep the
  -- old folded_key so every stage runs again.
  v_key := public.model_fold_logic_key();
  UPDATE public.model_fold_work SET
         state = CASE WHEN v_errs IS NOT NULL OR dirty_at > coalesce(slow_claim_dirty_at, dirty_at) THEN 'pending' ELSE 'done' END,
         next_attempt_at = CASE WHEN v_errs IS NOT NULL THEN now() + interval '1 hour' ELSE next_attempt_at END,
         attempts = CASE WHEN v_errs IS NULL THEN 0 ELSE attempts END,
         last_error = CASE WHEN v_errs IS NULL THEN NULL ELSE left('slow lane stage errors: ' || v_errs::text, 500) END,
         folded_at = CASE WHEN v_errs IS NULL THEN now() ELSE folded_at END,
         folded_key = CASE WHEN v_errs IS NULL THEN v_key ELSE folded_key END,
         edited_origins = CASE WHEN v_errs IS NULL THEN '{}'::uuid[] ELSE edited_origins END,
         fold_stage = 'normal', priority = CASE WHEN v_errs IS NULL THEN 5 ELSE priority END,
         slow_stages = NULL, slow_inflight = NULL, slow_stage_errors = v_errs, leased_until = NULL, lease_tick = NULL,
         updated_at = now()
   WHERE vehicle_id = w.vehicle_id;
  RETURN jsonb_build_object('vehicle', w.vehicle_id, 'stage', v_stage, 'finished', true, 'errors', v_errs,
                            'ms', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
END $f$;
COMMENT ON FUNCTION public.model_fold_slow_begin() IS 'GB-15 r3: slow lane claim/advance for heavy cars (model_fold_work.fold_lane = slow). Run as: begin(); COMMIT; run().';
COMMENT ON FUNCTION public.model_fold_slow_run() IS 'GB-15 r3: folds the stage begin() chose, under the job''s 50 s limit.';

-- Up to four stages per run; each begin()/run() commits separately, pg_cron never overlaps a job with itself.
SELECT cron.schedule('model-fold-slow', '*/2 * * * *', $c$SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$);

-- Tick budget 6000 -> 4000 ms: a car that starts late keeps >= 6 s before the role's 10 s statement limit.
UPDATE public.platform_config SET config_value = config_value || '{"budget_ms": 4000}'::jsonb WHERE config_key = 'model_fold';
