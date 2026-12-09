-- model_fold_one: the 10 s tick skips the labor stage for cars in the slow lane; model-fold-slow (only_stages) still runs it.
--
-- WHY. model-fold-tick failed at 10:36 and 10:54 AST on 2026-12-09 inside the labor stage (receipt_work_lines, and the
-- vehicle_labor_appraisal_logic_key guard). A few cars take 4-23 s in that stage (a90c008a, e08bf694, 20d21fb0), over the tick's
-- 10 s limit. Those cars are already fold_lane = 'slow', which model-fold-slow folds one stage per run under a 40 s limit.
-- Rollback: supabase/rollbacks/20261210030000_model_fold_slow_lane_skip_labor_down.sql
CREATE OR REPLACE FUNCTION public.model_fold_one(p_tick uuid, p_vehicle uuid, p_cfg jsonb, p_edited uuid[] DEFAULT '{}'::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  t0 timestamptz := clock_timestamp(); v_inv uuid[]; v_dec uuid; v_mem uuid := gen_random_uuid();
  r jsonb; p jsonb; a jsonb; v public.vehicles; v_exists boolean; n_add int := 0; v_decoder text;
  v_stages text[]; v_reasons text[]; v_stage_ms jsonb := '{}'::jsonb; t1 timestamptz; /* model_fold_stage_rules_v1 */
begin
  if p_vehicle::text like '9cf5b7a4%' then return jsonb_build_object('skipped', 'excluded'); end if;
  select * into v from public.vehicles where id = p_vehicle;
  v_exists := found;
  select g.stages, g.reasons into v_stages, v_reasons from public.model_fold_stages_for(p_vehicle) g;
  -- GB-15 r3 slow lane: model_fold_slow_run folds one stage per committed run (p_cfg.only_stages)
  if jsonb_typeof(p_cfg -> 'only_stages') = 'array' then
    v_stages := array(select s from unnest(v_stages) s
                       where s in (select jsonb_array_elements_text(p_cfg -> 'only_stages')));
  end if;
  t1 := clock_timestamp();
  v_inv := public.model_fold_invalidate_readings(p_vehicle, p_edited);
  v_stage_ms := v_stage_ms || jsonb_build_object('invalidate', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  t1 := clock_timestamp();
  if 'decode' = any (v_stages) and v_exists and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) in
       (select fs.scope from public.model_fold_scopes fs where fs.decode) /* model_fold_scope_rows_v1 */ then
    v_dec := gen_random_uuid();
    v_decoder := coalesce(p_cfg ->> 'decoder', 'text_code_decode_v2');
    if v_decoder !~ '^text_code_decode_v[0-9]+$'
       or to_regprocedure(format('public.%s(uuid,text,uuid,integer,integer,integer)', v_decoder)) is null then
      raise exception 'model_fold: decoder % is not an existing text_code_decode_vN(uuid,text,uuid,int,int,int)', v_decoder;
    end if;
    execute format('select public.%I($1, $2, $3, $4, $5, $6)', v_decoder)
      into r using v_dec, 'vehicle'::text, p_vehicle, 50, 1, null::int;
    n_add := coalesce((r ->> 'inserted_this_slice')::int, 0);
  elsif cardinality(v_inv) > 0 then
    perform public.text_code_rescore_v1(array[p_vehicle]);
  end if;
  if 'decode' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('decode', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  if not v_exists then
    -- Vehicle row gone: nothing to plan from; any members it had stay for the membership producer's own scopes.
    insert into public.model_fold_tick_runs (tick_id, vehicle_id, decode_run_id, membership_run_id, invalidated_reading_ids, ms)
    values (p_tick, p_vehicle, null, null, v_inv, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
    return jsonb_build_object('vehicle_missing', true, 'invalidated', cardinality(v_inv));
  end if;
  if 'membership' = any (v_stages) then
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
  t1 := clock_timestamp();
  -- facet_grades_fold_v1: the viewer-independent facet grades of a car in scope (a failure lands in its folds row)
  if 'facet' = any (v_stages) and public.vehicle_facet_grades_in_scope(p_vehicle) then
    perform public.vehicle_facet_grades_fold(p_vehicle);
  end if;
  if 'facet' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('facet', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  t1 := clock_timestamp();
  -- facet_grades_fold_v1_end
  -- labor_fold_v1: the stored labor appraisal of a car in scope (a failure lands in its state row)
  begin
    -- GB-15 r4 incremental labor: a stored appraisal made under today's labor logic with no evidence change since is
    -- current, so a heavy car is not recomputed by a fold that was forced for another reason (logic key, other stages)
    if 'labor' = any (v_stages) and public.vehicle_labor_appraisal_in_scope(p_vehicle)
       -- slow_lane_labor_gate: a car in the slow lane runs its labor stage only from model-fold-slow (40 s limit, one stage
       -- per run, p_cfg.only_stages). The 10 s tick skips it, so a heavy labor appraisal cannot time the tick out.
       and (coalesce(jsonb_typeof(p_cfg -> 'only_stages') = 'array', false)
            or not exists (select 1 from public.model_fold_work w where w.vehicle_id = p_vehicle and w.fold_lane = 'slow'))
       and not exists (select 1 from public.vehicle_labor_appraisal_state s
                        where s.vehicle_id = p_vehicle and s.error is null and s.read_hash is not null
                          and s.folded_key = public.vehicle_labor_appraisal_logic_key()
                          and s.folded_at >= coalesce(s.evidence_changed_at, '-infinity'::timestamptz)) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;
  exception when others then
    raise warning 'labor fold skipped: %', sqlerrm;
  end;
  if 'labor' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('labor', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  t1 := clock_timestamp();
  -- labor_fold_v1_end
  -- harness_model_loop_v1
  if 'harness' = any (v_stages) and public.harness_model_in_scope(p_vehicle)
     and not coalesce((p_cfg->>'harness_phase_isolated')::boolean,false) then
    perform public.harness_model_fold(p_vehicle);
  end if;
  if 'harness' = any (v_stages) then
    v_stage_ms := v_stage_ms || jsonb_build_object('harness', (extract(epoch from clock_timestamp() - t1) * 1000)::int);
  end if;
  -- harness_model_loop_v1_end
  insert into public.model_fold_tick_runs (tick_id, vehicle_id, decode_run_id, membership_run_id, invalidated_reading_ids,
                                           readings_added, members_applied, members_superseded, ms,
                                           reasons, stages, stage_ms)
  values (p_tick, p_vehicle, v_dec, v_mem, v_inv, n_add, coalesce((a ->> 'applied')::int, 0),
          coalesce((p ->> 'planned_supersede')::int, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int,
          v_reasons, v_stages, v_stage_ms);
  return jsonb_build_object('decode_run', v_dec, 'membership_run', v_mem, 'invalidated', cardinality(v_inv),
                            'readings_added', n_add, 'applied', coalesce((a ->> 'applied')::int, 0),
                            'superseded', coalesce((p ->> 'planned_supersede')::int, 0));
end $function$;
