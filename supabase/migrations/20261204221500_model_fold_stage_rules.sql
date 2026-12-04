-- model_fold_one reads which stages to run from rule rows, and records per-stage time on every vehicle fold.
-- This migration seeds no rule row, so every fold still runs every stage: it changes what is measured, not what is folded.
--
-- MEASURED 2026-12-04 22:0xZ.
--   model_fold_ticks, 24 h: 1,043 ok (avg 1.5 s), 321 skipped, 55 stale (ended on a statement timeout).
--   model_fold_tick_runs, proof vehicle 20d21fb0, 48 h: 24 completed folds, 24 over 5 s, avg 8,709 ms, max 9,714 ms,
--   against the 10 s statement limit. The last five added no reading and applied 0-3 members and still took
--   8.5-9.5 s. It is the only model_fold_work row carrying last_error (attempts 4 of 5).
--   Read-only shares for that vehicle (EXPLAIN ANALYZE): vehicle_labor_appraisal_compute 2,950 ms,
--   data_set_candidates_v1 1,171 ms, vehicle_facet_items 596 ms. The rest of the 8.7 s is not attributed: the run row
--   holds one ms for the whole fold.
--
-- WHAT.
--   model_fold_stage_rules (reason, stage) -> a signal reason needs this stage. Stages are the six gated blocks of
--     model_fold_one: decode, membership, grade, facet, labor, harness. model_fold_invalidate_readings always runs.
--   model_fold_stages_for(vehicle): the stages for the vehicle's pending reasons. It returns ALL stages unless every
--     pending reason has at least one live rule row, the reasons array is non-empty, and the row was last folded under
--     the current logic key (the tick stamps folded_key on success, so a partial fold under a new key would hide the
--     vehicle from the sweep). A reason with no rule row therefore never under-folds.
--   model_fold_tick_runs gains reasons text[], stages text[], stage_ms jsonb (ms per stage, invalidate included).
--   model_fold_one (anchor patch on the live body, md5 e37f0506 before): each block runs when its stage is listed,
--     and the run row carries reasons, stages and stage_ms.
--
-- NOT IN THIS MIGRATION. Any rule row. A row that skips a stage is written after stage_ms shows where the time goes,
--   and only for a stage whose inputs the reason cannot change. Reading the function trees (3 levels):
--   auction_comments is read by invalidate, decode and membership, so a comment cannot skip those.
--
-- PROOF after deploy: new model_fold_tick_runs rows (fold_phase 'vehicle') carry stage_ms with the six stage keys;
--   count of rows whose stages lack any of the six = 0 while model_fold_stage_rules is empty; avg ms unchanged.
-- REVERT: supabase/sql/revert_20261204221500_model_fold_stage_rules.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- Guard (read-only): the live body must hold each anchor exactly once, or already be patched.
DO $guard$
DECLARE
  d text := pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure);
  a text;
  n integer;
BEGIN
  IF position('model_fold_stage_rules_v1' IN d) > 0 THEN RETURN; END IF;
  FOREACH a IN ARRAY ARRAY[
    $a$  r jsonb; p jsonb; a jsonb; v public.vehicles; v_exists boolean; n_add int := 0; v_decoder text;$a$,
    $a$  v_inv := public.model_fold_invalidate_readings(p_vehicle, p_edited);
  if v_exists and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) in$a$,
    $a$  if not v_exists then$a$,
    $a$  p := public.data_set_membership_plan_v1(v_mem, 'vehicle', p_vehicle);
  a := public.data_set_membership_apply_v1(v_mem, 500, 200, false);
  perform public.data_set_grade_vehicle(p_vehicle);$a$,
    $a$  if public.vehicle_facet_grades_in_scope(p_vehicle) then$a$,
    $a$  -- facet_grades_fold_v1_end$a$,
    $a$    if public.vehicle_labor_appraisal_in_scope(p_vehicle) then$a$,
    $a$  -- labor_fold_v1_end$a$,
    $a$  if public.harness_model_in_scope(p_vehicle)
     and not coalesce((p_cfg->>'harness_phase_isolated')::boolean,false) then$a$,
    $a$  -- harness_model_loop_v1_end$a$,
    $a$                                           readings_added, members_applied, members_superseded, ms)
  values (p_tick, p_vehicle, v_dec, v_mem, v_inv, n_add, coalesce((a ->> 'applied')::int, 0),
          coalesce((p ->> 'planned_supersede')::int, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int);$a$
  ] LOOP
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    IF n <> 1 THEN RAISE EXCEPTION 'model_fold_stage_rules: anchor drifted (% matches): %', n, left(a, 60); END IF;
  END LOOP;
END $guard$;

CREATE TABLE IF NOT EXISTS public.model_fold_stage_rules (
  reason      text NOT NULL,
  stage       text NOT NULL CHECK (stage IN ('decode', 'membership', 'grade', 'facet', 'labor', 'harness')),
  ord         smallint NOT NULL DEFAULT 0,
  reasoning   text NOT NULL CHECK (btrim(reasoning) <> ''),
  retired_at  timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (reason, stage)
);
COMMENT ON TABLE public.model_fold_stage_rules IS
  'Which model_fold_one stages a model_fold_work reason needs. One row = this reason needs this stage. A reason with no live row runs every stage (model_fold_stages_for). reasoning says why the stages left out cannot be changed by that reason. Written by migrations only. 20261204221500.';
ALTER TABLE public.model_fold_stage_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.model_fold_stage_rules FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.model_fold_stage_rules TO service_role;

ALTER TABLE public.model_fold_tick_runs
  ADD COLUMN IF NOT EXISTS reasons text[],
  ADD COLUMN IF NOT EXISTS stages text[],
  ADD COLUMN IF NOT EXISTS stage_ms jsonb;
COMMENT ON COLUMN public.model_fold_tick_runs.stage_ms IS
  'ms per model_fold_one stage in this fold (invalidate, decode, membership, grade, facet, labor, harness); a stage not run has no key. 20261204221500.';

CREATE OR REPLACE FUNCTION public.model_fold_stages_for(p_vehicle uuid)
RETURNS TABLE (stages text[], reasons text[], basis text)
LANGUAGE plpgsql
STABLE
SET search_path TO 'public'
AS $fn$
DECLARE
  c_all CONSTANT text[] := ARRAY['decode', 'membership', 'grade', 'facet', 'labor', 'harness'];
  v_reasons text[];
  v_key text;
  v_found boolean;
  v_stages text[];
BEGIN
  SELECT w.reasons, w.folded_key INTO v_reasons, v_key FROM public.model_fold_work w WHERE w.vehicle_id = p_vehicle;
  v_found := FOUND;
  IF NOT v_found THEN
    RETURN QUERY SELECT c_all, NULL::text[], 'all: no work row'::text; RETURN;
  END IF;
  IF v_reasons IS NULL OR cardinality(v_reasons) = 0 THEN
    RETURN QUERY SELECT c_all, v_reasons, 'all: no reason'::text; RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.model_fold_stage_rules r WHERE r.retired_at IS NULL) THEN
    RETURN QUERY SELECT c_all, v_reasons, 'all: no rule rows'::text; RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(v_reasons) x(reason)
              WHERE x.reason IS NULL
                 OR NOT EXISTS (SELECT 1 FROM public.model_fold_stage_rules r
                                 WHERE r.reason = x.reason AND r.retired_at IS NULL)) THEN
    RETURN QUERY SELECT c_all, v_reasons, 'all: a reason has no rule row'::text; RETURN;
  END IF;
  IF v_key IS DISTINCT FROM public.model_fold_logic_key() THEN
    RETURN QUERY SELECT c_all, v_reasons, 'all: logic key changed since the last fold'::text; RETURN;
  END IF;
  SELECT array_agg(s.stage ORDER BY array_position(c_all, s.stage)) INTO v_stages
    FROM (SELECT DISTINCT r.stage FROM public.model_fold_stage_rules r
           WHERE r.reason = ANY (v_reasons) AND r.retired_at IS NULL) s;
  RETURN QUERY SELECT v_stages, v_reasons, 'rules'::text;
END $fn$;
COMMENT ON FUNCTION public.model_fold_stages_for(uuid) IS
  'Stages model_fold_one runs for a vehicle: every stage unless each pending reason has a live model_fold_stage_rules row and the row was last folded under the current logic key. 20261204221500.';
REVOKE ALL ON FUNCTION public.model_fold_stages_for(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.model_fold_stages_for(uuid) TO service_role;

DO $patch$
DECLARE
  d text := pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure);
  anchors text[];
  repls text[];
  n integer;
  i integer;
BEGIN
  IF position('model_fold_stage_rules_v1' IN d) > 0 THEN RETURN; END IF;
  anchors := ARRAY[
    $a$  r jsonb; p jsonb; a jsonb; v public.vehicles; v_exists boolean; n_add int := 0; v_decoder text;$a$,
    $a$  v_inv := public.model_fold_invalidate_readings(p_vehicle, p_edited);
  if v_exists and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) in$a$,
    $a$  if not v_exists then$a$,
    $a$  p := public.data_set_membership_plan_v1(v_mem, 'vehicle', p_vehicle);
  a := public.data_set_membership_apply_v1(v_mem, 500, 200, false);
  perform public.data_set_grade_vehicle(p_vehicle);$a$,
    $a$  if public.vehicle_facet_grades_in_scope(p_vehicle) then$a$,
    $a$  -- facet_grades_fold_v1_end$a$,
    $a$    if public.vehicle_labor_appraisal_in_scope(p_vehicle) then$a$,
    $a$  -- labor_fold_v1_end$a$,
    $a$  if public.harness_model_in_scope(p_vehicle)
     and not coalesce((p_cfg->>'harness_phase_isolated')::boolean,false) then$a$,
    $a$  -- harness_model_loop_v1_end$a$,
    $a$                                           readings_added, members_applied, members_superseded, ms)
  values (p_tick, p_vehicle, v_dec, v_mem, v_inv, n_add, coalesce((a ->> 'applied')::int, 0),
          coalesce((p ->> 'planned_supersede')::int, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int);$a$
  ];
  repls := ARRAY[
    $r$  r jsonb; p jsonb; a jsonb; v public.vehicles; v_exists boolean; n_add int := 0; v_decoder text;
  v_stages text[]; v_reasons text[]; v_stage_ms jsonb := '{}'::jsonb; t1 timestamptz; /* model_fold_stage_rules_v1 */$r$,
    $r$  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  t1 := clock_timestamp();
  v_inv := public.model_fold_invalidate_readings(p_vehicle, p_edited);
  v_stage_ms := v_stage_ms || jsonb_build_object('invalidate', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  t1 := clock_timestamp();
  if 'decode' = any (v_stages) and v_exists and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) in$r$,
    $r$  if 'decode' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('decode', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  if not v_exists then$r$,
    $r$  if 'membership' = any (v_stages) then
    t1 := clock_timestamp();
    p := public.data_set_membership_plan_v1(v_mem, 'vehicle', p_vehicle);
    a := public.data_set_membership_apply_v1(v_mem, 500, 200, false);
    v_stage_ms := v_stage_ms || jsonb_build_object('membership', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  else
    v_mem := null;
  end if;
  if 'grade' = any (v_stages) then
    t1 := clock_timestamp();
    perform public.data_set_grade_vehicle(p_vehicle);
    v_stage_ms := v_stage_ms || jsonb_build_object('grade', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  t1 := clock_timestamp();$r$,
    $r$  if 'facet' = any (v_stages) and public.vehicle_facet_grades_in_scope(p_vehicle) then$r$,
    $r$  if 'facet' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('facet', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  t1 := clock_timestamp();
  -- facet_grades_fold_v1_end$r$,
    $r$    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle) then$r$,
    $r$  if 'labor' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('labor', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  t1 := clock_timestamp();
  -- labor_fold_v1_end$r$,
    $r$  if 'harness' = any (v_stages) and public.harness_model_in_scope(p_vehicle)
     and not coalesce((p_cfg->>'harness_phase_isolated')::boolean,false) then$r$,
    $r$  if 'harness' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('harness', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  -- harness_model_loop_v1_end$r$,
    $r$                                           readings_added, members_applied, members_superseded, ms,
                                           reasons, stages, stage_ms)
  values (p_tick, p_vehicle, v_dec, v_mem, v_inv, n_add, coalesce((a ->> 'applied')::int, 0),
          coalesce((p ->> 'planned_supersede')::int, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int,
          v_reasons, v_stages, v_stage_ms);$r$
  ];
  FOR i IN 1 .. array_length(anchors, 1) LOOP
    n := (length(d) - length(replace(d, anchors[i], ''))) / length(anchors[i]);
    IF n <> 1 THEN RAISE EXCEPTION 'model_fold_stage_rules: anchor % drifted (% matches)', i, n; END IF;
    d := replace(d, anchors[i], repls[i]);
  END LOOP;
  EXECUTE d;
END $patch$;
COMMIT;
