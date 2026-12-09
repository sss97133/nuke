-- Rollback for 20261208220200_model_fold_slow_lane_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
-- GB-15 r3 748 undo (objects I added). Run AFTER r3_748_tick_undo.sql and r3_748_fold_one_undo.sql.
SELECT cron.alter_job(jobid, active := false) FROM cron.job WHERE jobname = 'model-fold-slow';
SELECT cron.unschedule('model-fold-slow');   -- my own job, created this round
-- Slow-lane rows go back to the normal lane (no data loss; columns stay, they are additive and harmless):
UPDATE public.model_fold_work SET fold_lane = 'normal', slow_stages = NULL, slow_inflight = NULL,
       state = CASE WHEN state = 'leased' AND lease_tick IS NOT NULL AND slow_claim_dirty_at IS NOT NULL THEN 'pending' ELSE state END
 WHERE fold_lane = 'slow';
DROP FUNCTION IF EXISTS public.model_fold_slow_run();
DROP FUNCTION IF EXISTS public.model_fold_slow_begin();
-- Optional, only if wanted later: ALTER TABLE public.model_fold_work DROP COLUMN fold_lane, DROP COLUMN weight_ms, ...;

UPDATE public.platform_config SET config_value = config_value || '{"budget_ms": 6000}'::jsonb WHERE config_key = 'model_fold';

-- r3_748_tick UNDO: inverse replace restores the exact previous body (md5 fd7d7a438db0f33ee63721ba67ed7ca7)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_tick()'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_tick()'::regprocedure;
  IF md5(src) = 'fd7d7a438db0f33ee63721ba67ed7ca7' THEN RAISE NOTICE 'r3_748_tick_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '1301a4100d9f65c3b6e546fbdc52cc0f' THEN RAISE EXCEPTION 'r3_748_tick_undo: live body md5 % is not the expected 1301a4100d9f65c3b6e546fbdc52cc0f', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
             weight_ms = (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh),
             fold_lane = case when (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh) >= 3000
                              then 'slow' else 'normal' end,
$gbq$, ''))) / length($gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
             weight_ms = (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh),
             fold_lane = case when (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh) >= 3000
                              then 'slow' else 'normal' end,
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
             weight_ms = (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh),
             fold_lane = case when (select max(tr.ms) from public.model_fold_tick_runs tr where tr.tick_id = v_tick and tr.vehicle_id = v_veh) >= 3000
                              then 'slow' else 'normal' end,
$gbq$, $gbq$             attempts = 0, leased_until = null, lease_tick = null, last_error = null, folded_at = now(), folded_key = v_key,
$gbq$);
  n := (length(d) - length(replace(d, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', fold_lane = 'slow', updated_at = now()
$gbq$, ''))) / length($gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', fold_lane = 'slow', updated_at = now()
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', fold_lane = 'slow', updated_at = now()
$gbq$, $gbq$leased_until = null, lease_tick = null, last_error = 'tick cancelled while folding this vehicle', updated_at = now()
$gbq$);
  n := (length(d) - length(replace(d, $gbq$  -- GB-15 r3: a car whose fold outran the tick's statement limit moves to the slow lane (one stage per committed run)
  update public.model_fold_work w set state='pending',fold_lane='slow',fold_stage='normal',attempts=0,
   next_attempt_at=now(),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel); moved to slow lane',updated_at=now()
$gbq$, ''))) / length($gbq$  -- GB-15 r3: a car whose fold outran the tick's statement limit moves to the slow lane (one stage per committed run)
  update public.model_fold_work w set state='pending',fold_lane='slow',fold_stage='normal',attempts=0,
   next_attempt_at=now(),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel); moved to slow lane',updated_at=now()
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$  -- GB-15 r3: a car whose fold outran the tick's statement limit moves to the slow lane (one stage per committed run)
  update public.model_fold_work w set state='pending',fold_lane='slow',fold_stage='normal',attempts=0,
   next_attempt_at=now(),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel); moved to slow lane',updated_at=now()
$gbq$, $gbq$  update public.model_fold_work w set state=case when w.attempts>=v_maxatt then 'dead' else 'pending' end,
   next_attempt_at=now()+make_interval(secs=>least(3600,60*power(2,w.attempts)::int)),leased_until=NULL,lease_tick=NULL,
   last_error='tick ended while folding this vehicle (timeout or cancel)',updated_at=now()
$gbq$);
  n := (length(d) - length(replace(d, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now() and w.fold_lane = 'normal' /* GB-15 r3: heavy cars fold in model-fold-slow */
$gbq$, ''))) / length($gbq$     where w.state = 'pending' and w.next_attempt_at <= now() and w.fold_lane = 'normal' /* GB-15 r3: heavy cars fold in model-fold-slow */
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now() and w.fold_lane = 'normal' /* GB-15 r3: heavy cars fold in model-fold-slow */
$gbq$, $gbq$     where w.state = 'pending' and w.next_attempt_at <= now()
$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'fd7d7a438db0f33ee63721ba67ed7ca7' FROM pg_proc WHERE oid = 'public.model_fold_tick()'::regprocedure;

-- r3_748_fold_one UNDO: inverse replace restores the exact previous body (md5 ff193df5674f41e4140ef23ccb0974a7)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure;
  IF md5(src) = 'ff193df5674f41e4140ef23ccb0974a7' THEN RAISE NOTICE 'r3_748_fold_one_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '0bb8294caa60860f7188a926c0fcc68c' THEN RAISE EXCEPTION 'r3_748_fold_one_undo: live body md5 % is not the expected 0bb8294caa60860f7188a926c0fcc68c', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  -- GB-15 r3 slow lane: model_fold_slow_run folds one stage per committed run (p_cfg.only_stages)
  if jsonb_typeof(p_cfg -> 'only_stages') = 'array' then
    v_stages := array(select s from unnest(v_stages) s
                       where s in (select jsonb_array_elements_text(p_cfg -> 'only_stages')));
  end if;
$gbq$, ''))) / length($gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  -- GB-15 r3 slow lane: model_fold_slow_run folds one stage per committed run (p_cfg.only_stages)
  if jsonb_typeof(p_cfg -> 'only_stages') = 'array' then
    v_stages := array(select s from unnest(v_stages) s
                       where s in (select jsonb_array_elements_text(p_cfg -> 'only_stages')));
  end if;
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_748_fold_one_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  -- GB-15 r3 slow lane: model_fold_slow_run folds one stage per committed run (p_cfg.only_stages)
  if jsonb_typeof(p_cfg -> 'only_stages') = 'array' then
    v_stages := array(select s from unnest(v_stages) s
                       where s in (select jsonb_array_elements_text(p_cfg -> 'only_stages')));
  end if;
$gbq$, $gbq$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'ff193df5674f41e4140ef23ccb0974a7' FROM pg_proc WHERE oid = 'public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure;
