-- Contract for 20261204221500_model_fold_stage_rules (empty disposable PG17). The live model_fold_one body is loaded
-- verbatim (read from production 2026-12-04, md5 e37f0506797b0709582b399548458aef) over stub stage functions that log
-- their call. Asserts: with no rule row every stage runs and the run row carries reasons, six stages and seven
-- stage_ms keys; with rule rows for one reason only the ruled stages run; a second reason with no rule row, a retired
-- rule row, an empty reasons array, a missing work row and a changed logic key each run every stage; a skipped
-- membership stage leaves membership_run_id null; anon cannot read the rules; the migration is idempotent.
-- Run: psql -X -v ON_ERROR_STOP=1 -d <empty db> -f supabase/sql/test_model_fold_stage_rules.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.model_fold_work') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, vin text, year int, make text, model text);
CREATE TABLE public.model_fold_work (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), state text NOT NULL DEFAULT 'pending',
  reasons text[] NOT NULL DEFAULT '{}', folded_key text);
CREATE TABLE public.model_fold_scopes (scope text PRIMARY KEY, decode boolean NOT NULL DEFAULT false);
INSERT INTO public.model_fold_scopes VALUES ('pontiac_f_body', true);
CREATE TABLE public.model_fold_tick_runs (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, tick_id uuid, vehicle_id uuid REFERENCES public.vehicles (id),
  decode_run_id uuid, membership_run_id uuid, invalidated_reading_ids uuid[], readings_added int, members_applied int,
  members_superseded int, ms int, at timestamptz DEFAULT now());
CREATE TABLE public.stage_log (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, stage text);
CREATE FUNCTION public.model_fold_logic_key() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'key-1'::text $$;
CREATE FUNCTION public.model_fold_invalidate_readings(uuid, uuid[]) RETURNS uuid[] LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('invalidate'); RETURN '{}'::uuid[]; END $$;
CREATE FUNCTION public.model_fold_scope_of(text, text, text, int) RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'pontiac_f_body'::text $$;
CREATE FUNCTION public.text_code_decode_v2(uuid, text, uuid, int, int, int) RETURNS jsonb LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('decode'); RETURN '{"inserted_this_slice": 2}'::jsonb; END $$;
CREATE FUNCTION public.text_code_rescore_v1(uuid[]) RETURNS void LANGUAGE sql AS $$ SELECT $$;
CREATE FUNCTION public.data_set_membership_plan_v1(uuid, text, uuid) RETURNS jsonb LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('membership'); RETURN '{"planned_supersede": 1}'::jsonb; END $$;
CREATE FUNCTION public.data_set_membership_apply_v1(uuid, int, int, boolean) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"applied": 3}'::jsonb $$;
CREATE FUNCTION public.data_set_grade_vehicle(uuid) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('grade'); END $$;
CREATE FUNCTION public.vehicle_facet_grades_in_scope(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.vehicle_facet_grades_fold(uuid) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('facet'); END $$;
CREATE FUNCTION public.vehicle_labor_appraisal_in_scope(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.vehicle_labor_appraisal_fold(uuid) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('labor'); END $$;
CREATE FUNCTION public.harness_model_in_scope(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.harness_model_fold(uuid) RETURNS jsonb LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.stage_log (stage) VALUES ('harness'); RETURN '{}'::jsonb; END $$;

-- The live body, verbatim.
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
end $function$;


-- A helper for the assertions: fold one vehicle, return the stages its stubs logged, in order.
CREATE FUNCTION public.t_fold(p_vehicle uuid) RETURNS text LANGUAGE plpgsql AS $$
DECLARE s text;
BEGIN
  TRUNCATE public.stage_log;
  PERFORM public.model_fold_one(gen_random_uuid(), p_vehicle, '{}'::jsonb, '{}'::uuid[]);
  SELECT string_agg(l.stage, ',' ORDER BY l.id) INTO s FROM public.stage_log l;
  RETURN s;
END $$;

INSERT INTO public.vehicles (id, make, model, year) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Pontiac', 'Firebird', 1973),
  ('00000000-0000-0000-0000-000000000002', 'Pontiac', 'Firebird', 1974),
  ('00000000-0000-0000-0000-000000000003', 'Pontiac', 'Firebird', 1975);
INSERT INTO public.model_fold_work (vehicle_id, reasons, folded_key) VALUES
  ('00000000-0000-0000-0000-000000000001', '{auction_comments_insert}', 'key-1'),
  ('00000000-0000-0000-0000-000000000002', '{}', 'key-1');

-- Before the migration: all stages, in the live order.
DO $$ BEGIN
  IF public.t_fold('00000000-0000-0000-0000-000000000001') <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN
    RAISE EXCEPTION 'baseline stage order is not the live one';
  END IF;
END $$;

\ir ../migrations/20261204221500_model_fold_stage_rules.sql

-- 1. No rule row: every stage runs; the run row carries reasons, six stages and seven stage_ms keys.
DO $$
DECLARE s text; r record;
BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '1: stages %', s; END IF;
  SELECT * INTO r FROM public.model_fold_tick_runs ORDER BY id DESC LIMIT 1;
  IF r.reasons <> '{auction_comments_insert}' OR cardinality(r.stages) <> 6
     OR (SELECT count(*) FROM jsonb_object_keys(r.stage_ms)) <> 7 THEN
    RAISE EXCEPTION '1: run row % % %', r.reasons, r.stages, r.stage_ms;
  END IF;
  IF r.readings_added <> 2 OR r.members_applied <> 3 OR r.members_superseded <> 1 OR r.membership_run_id IS NULL THEN
    RAISE EXCEPTION '1: counters changed';
  END IF;
END $$;

-- 2. Rule rows for the reason: only the ruled stages run (invalidate always does).
INSERT INTO public.model_fold_stage_rules (reason, stage, reasoning) VALUES
  ('auction_comments_insert', 'decode', 'contract fixture'),
  ('auction_comments_insert', 'membership', 'contract fixture'),
  ('auction_comments_insert', 'grade', 'contract fixture');
DO $$
DECLARE s text; r record;
BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade' THEN RAISE EXCEPTION '2: stages %', s; END IF;
  SELECT * INTO r FROM public.model_fold_tick_runs ORDER BY id DESC LIMIT 1;
  IF r.stages <> '{decode,membership,grade}' OR r.stage_ms ? 'labor' OR NOT r.stage_ms ? 'decode' THEN
    RAISE EXCEPTION '2: run row % %', r.stages, r.stage_ms;
  END IF;
END $$;

-- 3. A second reason with no rule row: every stage.
UPDATE public.model_fold_work SET reasons = '{auction_comments_insert,vehicle_observations_insert}'
 WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '3: stages %', s; END IF;
END $$;
UPDATE public.model_fold_work SET reasons = '{auction_comments_insert}' WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';

-- 4. Logic key changed since the last fold: every stage.
UPDATE public.model_fold_work SET folded_key = 'key-0' WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '4: stages %', s; END IF;
END $$;
UPDATE public.model_fold_work SET folded_key = NULL WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '4b (never folded): stages %', s; END IF;
END $$;
UPDATE public.model_fold_work SET folded_key = 'key-1' WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';

-- 5. Empty reasons, and no work row: every stage.
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000002');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '5 (empty reasons): stages %', s; END IF;
  s := public.t_fold('00000000-0000-0000-0000-000000000003');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '5 (no work row): stages %', s; END IF;
END $$;

-- 6. A skipped membership stage leaves membership_run_id null and the counters at 0.
UPDATE public.model_fold_stage_rules SET retired_at = now() WHERE stage IN ('decode', 'membership');
DO $$
DECLARE s text; r record;
BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,grade' THEN RAISE EXCEPTION '6: stages %', s; END IF;
  SELECT * INTO r FROM public.model_fold_tick_runs ORDER BY id DESC LIMIT 1;
  IF r.membership_run_id IS NOT NULL OR r.members_applied <> 0 OR r.members_superseded <> 0 OR r.readings_added <> 0 THEN
    RAISE EXCEPTION '6: run row %', row_to_json(r);
  END IF;
END $$;

-- 7. Every rule row of the reason retired: the reason has no live row, so every stage.
UPDATE public.model_fold_stage_rules SET retired_at = now();
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '7: stages %', s; END IF;
END $$;

-- 8. The table refuses an unknown stage and an empty reasoning; anon and authenticated cannot read or write it.
DO $$ BEGIN
  BEGIN
    INSERT INTO public.model_fold_stage_rules (reason, stage, reasoning) VALUES ('x', 'not_a_stage', 'y');
    RAISE EXCEPTION '8: unknown stage accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.model_fold_stage_rules (reason, stage, reasoning) VALUES ('x', 'grade', ' ');
    RAISE EXCEPTION '8: empty reasoning accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  IF has_table_privilege('anon', 'public.model_fold_stage_rules', 'SELECT')
     OR has_table_privilege('authenticated', 'public.model_fold_stage_rules', 'INSERT')
     OR has_function_privilege('anon', 'public.model_fold_stages_for(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION '8: anon or authenticated holds a privilege';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.model_fold_stage_rules'::regclass) THEN
    RAISE EXCEPTION '8: RLS is off';
  END IF;
END $$;

-- 9. Idempotent: a second run changes nothing in the body.
SELECT md5(pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure)) AS body_md5 \gset
\ir ../migrations/20261204221500_model_fold_stage_rules.sql
SELECT (md5(pg_get_functiondef('public.model_fold_one(uuid,uuid,jsonb,uuid[])'::regprocedure)) = :'body_md5') AS idempotent \gset
\if :idempotent
\else
  DO $$ BEGIN RAISE EXCEPTION '9: second run changed the body'; END $$;
\endif
-- 10. The first seeded rule (20261204234500): labor_logic_key alone runs invalidate and labor; with another reason, every stage.
\ir ../migrations/20261204234500_model_fold_stage_rule_labor_logic_key.sql
\ir ../migrations/20261204234500_model_fold_stage_rule_labor_logic_key.sql
UPDATE public.model_fold_work SET reasons = '{labor_logic_key}' WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE s text; BEGIN
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,labor' THEN RAISE EXCEPTION '10: stages %', s; END IF;
  UPDATE public.model_fold_work SET reasons = '{labor_logic_key,vehicle_observations_insert}' WHERE vehicle_id = '00000000-0000-0000-0000-000000000001';
  s := public.t_fold('00000000-0000-0000-0000-000000000001');
  IF s <> 'invalidate,decode,membership,grade,facet,labor,harness' THEN RAISE EXCEPTION '10b: stages %', s; END IF;
  IF (SELECT count(*) FROM public.model_fold_stage_rules WHERE retired_at IS NULL) <> 1 THEN RAISE EXCEPTION '10c: live rule rows'; END IF;
END $$;
\echo 'test_model_fold_stage_rules: all assertions passed'
