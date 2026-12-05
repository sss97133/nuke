-- First model_fold_stage_rules row: reason labor_logic_key runs the labor stage only.
--
-- WHY. The reason has one writer, vehicle_labor_appraisal_enqueue, and it means one thing: the vehicle's
-- vehicle_labor_appraisal_state row is missing, errored, stale, on an old labor key, or cites a photo a visitor may
-- not see. Only vehicle_labor_appraisal_fold changes that row. model_fold_logic_key() does not include the labor key,
-- and model_fold_stages_for still returns every stage when the row carries any other reason (absorb merges reasons
-- while a row is pending) or was last folded under another model logic key.
--
-- MEASURED 2026-12-04. model_fold_work reasons absorbed in 24 h: labor_logic_key 1,297 of 1,544. First stage_ms rows
-- after 20261204221500 (3 folds, 23:32-23:34Z): membership avg 913 ms (max 2,097), facet 843 (1,815), decode 550
-- (1,646), labor 399 (1,132), grade 50, invalidate 33, harness 2. Proof vehicle 20d21fb0: 24 folds in 48 h at
-- 7.4-9.7 s, reason labor_logic_key at 23:12Z and 23:29Z, dead at 23:29Z on attempt 5 (statement timeout);
-- its labor compute alone reads 2,950 ms.
--
-- PROOF after deploy: model_fold_tick_runs rows with reasons = '{labor_logic_key}' carry stages = '{labor}';
--   20d21fb0's next fold under 5 s; model-fold-tick failed_24h falling in v_job_health.
-- REVERT: UPDATE model_fold_stage_rules SET retired_at = now() WHERE reason = 'labor_logic_key' (as a migration).
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $guard$ BEGIN
  IF to_regclass('public.model_fold_stage_rules') IS NULL
     OR position('model_fold_stage_rules_v1' IN pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'model_fold_stage_rules (20261204221500) is not live';
  END IF;
END $guard$;
INSERT INTO public.model_fold_stage_rules (reason, stage, ord, reasoning) VALUES
  ('labor_logic_key', 'labor', 0,
   'Written only by vehicle_labor_appraisal_enqueue for a missing, errored, stale or old-key vehicle_labor_appraisal_state row; only vehicle_labor_appraisal_fold changes that row. Decode, membership, grade, facet and harness read nothing the reason reports as changed; a change to their inputs sends its own reason, which has no rule row and so runs every stage.')
ON CONFLICT (reason, stage) DO NOTHING;
COMMIT;
