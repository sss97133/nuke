-- Revert of 20261204221500_model_fold_stage_rules: puts back the model_fold_one body that was live before it
-- (read from production 2026-12-04, md5 e37f0506797b0709582b399548458aef), only when the patched body is live.
-- Ship it as a migration, never by hand. The table, the three model_fold_tick_runs columns and
-- model_fold_stages_for are additive and stay. If a later migration patched model_fold_one again, rebuild this
-- from the then-live body instead: this file would put an older body back.
SET lock_timeout = '5s';
DO $revert$
BEGIN
  IF position('model_fold_stage_rules_v1' IN pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure)) = 0 THEN
    RAISE NOTICE 'model_fold_one is not the stage-rules body; nothing to revert';
    RETURN;
  END IF;
  EXECUTE $revert_body$
CREATE OR REPLACE FUNCTION public.model_fold_one(p_tick uuid, p_vehicle uuid, p_cfg jsonb, p_edited uuid[] DEFAULT '{}'::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  t0 timestamptz := clock_timestamp(); v_inv uuid[]; v_dec uuid; v_mem uuid := gen_random_uuid();
  r jsonb; p jsonb; a jsonb; v public.vehicles; v_exists boolean; n_add int := 0; v_decoder text;
begin
  if p_vehicle::text like '9cf5b7a4%' then return jsonb_build_object('skipped', 'excluded'); end if;
  select * into v from public.vehicles where id = p_vehicle;
  v_exists := found;
  v_inv := public.model_fold_invalidate_readings(p_vehicle, p_edited);
  if v_exists and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) in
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
  if not v_exists then
    -- Vehicle row gone: nothing to plan from; any members it had stay for the membership producer's own scopes.
    insert into public.model_fold_tick_runs (tick_id, vehicle_id, decode_run_id, membership_run_id, invalidated_reading_ids, ms)
    values (p_tick, p_vehicle, null, null, v_inv, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
    return jsonb_build_object('vehicle_missing', true, 'invalidated', cardinality(v_inv));
  end if;
  p := public.data_set_membership_plan_v1(v_mem, 'vehicle', p_vehicle);
  a := public.data_set_membership_apply_v1(v_mem, 500, 200, false);
  perform public.data_set_grade_vehicle(p_vehicle);
  -- facet_grades_fold_v1: the viewer-independent facet grades of a car in scope (a failure lands in its folds row)
  if public.vehicle_facet_grades_in_scope(p_vehicle) then
    perform public.vehicle_facet_grades_fold(p_vehicle);
  end if;
  -- facet_grades_fold_v1_end
  -- labor_fold_v1: the stored labor appraisal of a car in scope (a failure lands in its state row)
  begin
    if public.vehicle_labor_appraisal_in_scope(p_vehicle) then
      perform public.vehicle_labor_appraisal_fold(p_vehicle);
    end if;
  exception when others then
    raise warning 'labor fold skipped: %', sqlerrm;
  end;
  -- labor_fold_v1_end
  -- harness_model_loop_v1
  if public.harness_model_in_scope(p_vehicle)
     and not coalesce((p_cfg->>'harness_phase_isolated')::boolean,false) then
    perform public.harness_model_fold(p_vehicle);
  end if;
  -- harness_model_loop_v1_end
  insert into public.model_fold_tick_runs (tick_id, vehicle_id, decode_run_id, membership_run_id, invalidated_reading_ids,
                                           readings_added, members_applied, members_superseded, ms)
  values (p_tick, p_vehicle, v_dec, v_mem, v_inv, n_add, coalesce((a ->> 'applied')::int, 0),
          coalesce((p ->> 'planned_supersede')::int, 0), (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  return jsonb_build_object('decode_run', v_dec, 'membership_run', v_mem, 'invalidated', cardinality(v_inv),
                            'readings_added', n_add, 'applied', coalesce((a ->> 'applied')::int, 0),
                            'superseded', coalesce((p ->> 'planned_supersede')::int, 0));
end $function$
$revert_body$;
END $revert$;
