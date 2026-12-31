-- Takes 20261231200000_harness_wire_checks back: the five functions as they ran before, without the wire rules. What the evaluator wrote stays with its evaluations;
-- the rules stay as rows that are no longer current, because a finished evaluation points at them, and with them the column with their words and the function they name.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP TRIGGER IF EXISTS harness_model_harness_topology_nodes_changed ON public.harness_topology_nodes;
DROP TRIGGER IF EXISTS harness_model_vehicle_harness_landmarks_changed ON public.vehicle_harness_landmarks;
DROP TRIGGER IF EXISTS harness_model_pdm_units_changed ON public.pdm_units;
DROP TRIGGER IF EXISTS harness_model_pdm_channels_changed ON public.pdm_channels;
DROP TRIGGER IF EXISTS harness_model_device_pin_maps_changed ON public.device_pin_maps;
DROP TRIGGER IF EXISTS harness_model_connector_cavity_layouts_changed ON public.connector_cavity_layouts;
DROP TRIGGER IF EXISTS harness_model_document_pages_changed ON public.document_pages;
DELETE FROM public.done_checks WHERE key = 'harness-wires-against-a-rule';
UPDATE public.harness_model_rules SET is_current=false,superseded_at=clock_timestamp() WHERE is_current AND (rule_key IN ('wire_both_ends','wire_pin_job','wire_box_output','wire_protection','wire_crossing') OR (rule_key='engineering_coverage' AND version='2'));
INSERT INTO public.harness_model_rules(rule_key,version,subject_kind,display_name,attention_order,description,attention_action,implementation,citation)
 SELECT r.rule_key,'1-again',r.subject_kind,r.display_name,r.attention_order,r.description,r.attention_action,r.implementation,r.citation FROM public.harness_model_rules r
 WHERE r.rule_key='engineering_coverage' AND r.version='1' AND NOT EXISTS (SELECT 1 FROM public.harness_model_rules n WHERE n.rule_key='engineering_coverage' AND n.is_current);
DROP FUNCTION IF EXISTS public.harness_wire_checks(uuid);
CREATE OR REPLACE FUNCTION public.harness_model_source_changed()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE a jsonb; b jsonb; ids uuid[];
BEGIN
 IF TG_OP='UPDATE' AND to_jsonb(NEW) IS NOT DISTINCT FROM to_jsonb(OLD) THEN RETURN NULL; END IF;
 IF TG_OP<>'DELETE' THEN a:=to_jsonb(NEW); END IF;
 IF TG_OP<>'INSERT' THEN b:=to_jsonb(OLD); END IF;
 IF TG_TABLE_NAME='vehicles' THEN
  -- Visibility changes only concern already enrolled harnesses; do not enroll the vehicle population.
  IF NOT EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=NEW.id) THEN RETURN NULL; END IF;
  ids:=ARRAY[NEW.id];
 ELSIF TG_TABLE_NAME='vehicle_custom_circuits' THEN
  SELECT array_agg(DISTINCT o.vehicle_id) INTO ids FROM public.vehicle_wiring_overlays o
   WHERE o.id IN ((a->>'overlay_id')::uuid,(b->>'overlay_id')::uuid);
 ELSIF TG_TABLE_NAME='vehicle_wiring_overlays' THEN
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 ELSIF TG_TABLE_NAME='harness_endpoints' THEN
  SELECT array_agg(DISTINCT d.vehicle_id) INTO ids FROM public.harness_designs d
   WHERE d.id IN ((a->>'design_id')::uuid,(b->>'design_id')::uuid);
 ELSIF TG_TABLE_NAME='harness_splice_members' THEN
  SELECT array_agg(DISTINCT sp.vehicle_id) INTO ids FROM public.harness_splices sp
   WHERE sp.id IN((a->>'splice_id')::uuid,(b->>'splice_id')::uuid);
 ELSIF TG_TABLE_NAME='catalog_parts' THEN
  SELECT array_agg(DISTINCT v) INTO ids FROM (
   -- Canonical material status may resolve a missing or ambiguous MIL stock key after this insert/update.
   SELECT st.vehicle_id AS v FROM public.harness_model_state st
    WHERE coalesce(a->>'part_number','') ~ '^M22759/(16|32)-' OR coalesce(b->>'part_number','') ~ '^M22759/(16|32)-'
   UNION
   SELECT s.vehicle_id AS v FROM public.harness_segments s WHERE NOT s.is_superseded
    AND s.wire_part_id IN ((a->>'id')::uuid,(b->>'id')::uuid)
   UNION SELECT t.vehicle_id FROM public.wire_termination_specs t WHERE NOT coalesce(t.is_superseded,false)
    AND ((a->>'id')::uuid IN (t.terminal_contact_catalog_id,t.pin_seal_catalog_id,t.crimp_tool_catalog_id,t.connector_housing_catalog_id,t.wedge_lock_catalog_id,t.boot_catalog_id)
      OR (b->>'id')::uuid IN (t.terminal_contact_catalog_id,t.pin_seal_catalog_id,t.crimp_tool_catalog_id,t.connector_housing_catalog_id,t.wedge_lock_catalog_id,t.boot_catalog_id))
   UNION SELECT sp.vehicle_id FROM public.harness_splices sp WHERE NOT sp.is_superseded
    AND sp.part_id IN((a->>'id')::uuid,(b->>'id')::uuid)) q;
 ELSIF TG_TABLE_NAME='harness_build_events' THEN
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 ELSIF TG_TABLE_NAME='harness_model_rules' THEN
  SELECT array_agg(s.vehicle_id) INTO ids FROM public.harness_model_state s;
 ELSE
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 END IF;
 PERFORM public.harness_model_signal(ids,TG_TABLE_NAME||':'||lower(TG_OP));
 RETURN NULL;
END $function$;
CREATE OR REPLACE FUNCTION public.harness_model_logic_snapshot()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
 SELECT jsonb_build_object('functions',jsonb_build_object(
  'harness_schematic_model(uuid)',pg_get_functiondef('public.harness_schematic_model(uuid)'::regprocedure),
  -- Optional until the canonical workspace reader lands; its appearance or replacement invalidates prior receipts.
  'harness_segment_spec_status(uuid)',pg_get_functiondef(to_regprocedure('public.harness_segment_spec_status(uuid)')),
  'harness_model_inputs(uuid)',pg_get_functiondef('public.harness_model_inputs(uuid)'::regprocedure),
  'harness_model_compute(jsonb)',pg_get_functiondef('public.harness_model_compute(jsonb)'::regprocedure),
  'harness_model_segment_check(text,jsonb)',pg_get_functiondef('public.harness_model_segment_check(text,jsonb)'::regprocedure),
  'harness_model_check_input_guard()',pg_get_functiondef('public.harness_model_check_input_guard()'::regprocedure),
  'harness_model_fold(uuid)',pg_get_functiondef(to_regprocedure('public.harness_model_fold(uuid)')),
  'harness_model_scope_guard()',pg_get_functiondef(to_regprocedure('public.harness_model_scope_guard()')),
  'harness_evaluated_model(uuid)',pg_get_functiondef(to_regprocedure('public.harness_evaluated_model(uuid)')),
  'harness_model_logic_snapshot()',pg_get_functiondef(to_regprocedure('public.harness_model_logic_snapshot()')),
  'harness_model_logic_key()',pg_get_functiondef(to_regprocedure('public.harness_model_logic_key()'))),
  'harness_manual_compute(jsonb,jsonb)',pg_get_functiondef('public.harness_manual_compute(jsonb,jsonb)'::regprocedure),
  'harness_model_receipt_for_hash(uuid,text)',pg_get_functiondef('public.harness_model_receipt_for_hash(uuid,text)'::regprocedure),
  'harness_model_pending_status(uuid,text)',pg_get_functiondef('public.harness_model_pending_status(uuid,text)'::regprocedure),
  'harness_manual_cursor(uuid)',pg_get_functiondef('public.harness_manual_cursor(uuid)'::regprocedure),
  'harness_model_collection_page(uuid,uuid,text,text,integer)',pg_get_functiondef('public.harness_model_collection_page(uuid,uuid,text,text,integer)'::regprocedure),
  'harness_manual_index(uuid,text,integer,text,uuid)',pg_get_functiondef('public.harness_manual_index(uuid,text,integer,text,uuid)'::regprocedure),
  'harness_manual_sheet(uuid,uuid,uuid)',pg_get_functiondef('public.harness_manual_sheet(uuid,uuid,uuid)'::regprocedure),
  'harness_manual_continuations(uuid,uuid,uuid,text,text,integer)',pg_get_functiondef('public.harness_manual_continuations(uuid,uuid,uuid,text,text,integer)'::regprocedure),
  'harness_manual_mate_context(uuid,uuid,uuid,text,text,integer)',pg_get_functiondef('public.harness_manual_mate_context(uuid,uuid,uuid,text,text,integer)'::regprocedure),
  'harness_manual_sheet(uuid,uuid,uuid,text,integer)',pg_get_functiondef('public.harness_manual_sheet(uuid,uuid,uuid,text,integer)'::regprocedure),
  'harness_model_components(jsonb,jsonb)',pg_get_functiondef('public.harness_model_components(jsonb,jsonb)'::regprocedure),
  'postgres_version',current_setting('server_version_num'),
  'rules',coalesce((SELECT jsonb_agg(jsonb_build_object('key',r.rule_key,'version',r.version,'subject',r.subject_kind,
    'description',r.description,'display_name',r.display_name,'attention_action',r.attention_action,'attention_order',r.attention_order,
    'implementation',r.implementation::text) ORDER BY r.rule_key)
    FROM public.harness_model_rules r WHERE r.is_current),'[]'::jsonb));
$function$;
CREATE OR REPLACE FUNCTION public.harness_model_fold(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE st public.harness_model_state; inp jsonb; logic jsonb; result jsonb; h text; lk text; evaluation uuid;
  changed integer; reused boolean; cfg jsonb; max_attempts integer; failures integer; err text;
  -- harness_fold_phase_v1
  harness_started_at timestamptz:=clock_timestamp(); harness_phase text:='entry'; harness_context text;
BEGIN
 -- This initial recurring scope is public harness designs. Visibility is rechecked by each consumer.
 IF NOT public.harness_model_in_scope(p_vehicle_id) THEN
  RETURN jsonb_build_object('status','not_in_scope');
 END IF;
 -- Never wait behind a source writer that may request a fold in its own transaction.
 IF NOT pg_try_advisory_xact_lock(hashtextextended('harness_model:'||p_vehicle_id::text,0)) THEN
  RETURN jsonb_build_object('status','busy');
 END IF;
 INSERT INTO public.harness_model_state(vehicle_id) VALUES(p_vehicle_id) ON CONFLICT DO NOTHING;
 SELECT s.* INTO STRICT st FROM public.harness_model_state s WHERE s.vehicle_id=p_vehicle_id;
 BEGIN
  cfg:=public.model_fold_config();
  max_attempts:=greatest(1,coalesce((cfg->>'max_attempts')::integer,1));
  logic:=public.harness_model_logic_snapshot();
  lk:=md5(logic::text);
  harness_phase:='inputs';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  inp:=public.harness_model_inputs(p_vehicle_id);
  IF inp IS NULL THEN RAISE EXCEPTION 'harness input is unavailable' USING ERRCODE='22023'; END IF;
  h:=md5(inp::text);
  IF st.last_attempt_input_hash=h AND st.last_attempt_logic_key=lk
    AND (st.failure_count>=max_attempts OR st.retry_after>clock_timestamp()) THEN
   RETURN jsonb_build_object('status','backoff','error_code',st.last_error_code);
  END IF;
  -- Missing check contracts never silently remove a guard from a stock requirement.
  IF EXISTS (SELECT FROM (VALUES ('circuit_segments'),('segment_links'),('segment_specification'),('wire_stock_key'),('material_source_status'),('new_wire_demand'),('planned_wire_amount'),
     ('termination_cavity_key'),('terminal_catalog_key'),('seal_catalog_key'),('tool_catalog_key'),('component_source_status'),('component_part_assignment'),('component_quantity_basis'),('engineering_coverage')) expected(k)
    WHERE NOT EXISTS (SELECT FROM public.harness_model_rules r WHERE r.is_current AND r.rule_key=expected.k
      AND r.implementation='public.harness_model_compute(jsonb)'::regprocedure)) THEN
   RAISE EXCEPTION 'harness check contract is incomplete' USING ERRCODE='22023';
  END IF;
  SELECT r.id INTO evaluation FROM public.harness_model_evaluations r
   WHERE r.vehicle_id=p_vehicle_id AND r.input_hash=h AND r.logic_key=lk;
  reused:=FOUND;
  IF NOT reused THEN
   harness_phase:='compute';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  result:=public.harness_model_compute(inp);
   harness_phase:='manual';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  result:=result||jsonb_build_object('manual',public.harness_manual_compute(inp,result));
   harness_phase:='evaluation';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_evaluations(vehicle_id,input_hash,logic_key,input_snapshot,logic_snapshot,
      node_count,segment_end_count,check_count,wire_requirement_count,component_requirement_count,component_contributor_count,component_role_coverage,check_input_count,sheet_count,sheet_member_count,sheet_end_count)
    VALUES(p_vehicle_id,h,lk,inp,logic,jsonb_array_length(result->'nodes'),jsonb_array_length(result->'segment_ends'),
      jsonb_array_length(result->'checks'),jsonb_array_length(result->'wire_requirements'),jsonb_array_length(result->'component_requirements'),jsonb_array_length(result->'component_contributors'),result->'component_role_coverage',coalesce((SELECT sum(jsonb_array_length(c->'input_bindings')) FROM jsonb_array_elements(result->'checks') c),0),jsonb_array_length(result->'manual'->'sheets'),jsonb_array_length(result->'manual'->'members'),jsonb_array_length(result->'manual'->'ends')) RETURNING id INTO evaluation;
   harness_phase:='nodes';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_nodes(evaluation_id,id,net_id,endpoint_id,cavity_layout_id,source_segment_id,source_termination_id,basis,cavity_label)
    SELECT evaluation,x.id,x.net_id,x.endpoint_id,x.cavity_layout_id,x.source_segment_id,x.source_termination_id,x.basis,x.cavity_label
    FROM jsonb_to_recordset(result->'nodes') x(id uuid,net_id uuid,endpoint_id uuid,cavity_layout_id uuid,
      source_segment_id uuid,source_termination_id uuid,basis text,cavity_label text);
   harness_phase:='ends';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_segment_ends(evaluation_id,segment_id,side,termination_id,node_id)
    SELECT evaluation,x.segment_id,x.side,x.termination_id,x.node_id
    FROM jsonb_to_recordset(result->'segment_ends') x(segment_id uuid,side text,termination_id uuid,node_id uuid);
   harness_phase:='checks';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  harness_phase:='component_requirements';
   RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
   INSERT INTO public.harness_model_component_requirements(evaluation_id,id,demand_key,role,termination_id,endpoint_id,splice_id,catalog_part_id,quantity,unit,state,blockers,specified_part_numbers)
    SELECT evaluation,x.id,x.demand_key,x.role,x.termination_id,x.endpoint_id,x.splice_id,x.catalog_part_id,x.quantity,x.unit,x.state,x.blockers,x.specified_part_numbers
    FROM jsonb_to_recordset(result->'component_requirements') x(id uuid,demand_key text,role text,termination_id uuid,endpoint_id uuid,splice_id uuid,catalog_part_id uuid,quantity numeric,unit text,state text,blockers text[],specified_part_numbers text[]);
   harness_phase:='component_contributors';
   RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
   INSERT INTO public.harness_model_component_contributors(evaluation_id,requirement_id,segment_id,termination_id,circuit_id)
    SELECT evaluation,x.requirement_id,x.segment_id,x.termination_id,x.circuit_id
    FROM jsonb_to_recordset(result->'component_contributors') x(requirement_id uuid,segment_id uuid,termination_id uuid,circuit_id uuid);
   harness_phase:='checks';
   INSERT INTO public.harness_model_checks(evaluation_id,rule_key,rule_version,segment_id,termination_id,circuit_id,component_requirement_id,result,input_binding_count)
    SELECT evaluation,x.rule_key,x.rule_version,x.segment_id,x.termination_id,x.circuit_id,x.component_requirement_id,x.result,jsonb_array_length(x.input_bindings)
    FROM jsonb_to_recordset(result->'checks') x(rule_key text,rule_version text,segment_id uuid,termination_id uuid,circuit_id uuid,component_requirement_id uuid,result text,input_bindings jsonb);
   INSERT INTO public.harness_model_check_inputs(evaluation_id,check_id,segment_id,input_field,field_present,value_md5)
    SELECT evaluation,q.id,q.segment_id,b->>'input_field',(b->>'field_present')::boolean,b->>'value_md5'
    FROM jsonb_array_elements(result->'checks') c CROSS JOIN LATERAL jsonb_array_elements(c->'input_bindings') b
    JOIN public.harness_model_checks q ON q.evaluation_id=evaluation AND q.rule_key=c->>'rule_key'
     AND q.rule_version=c->>'rule_version' AND q.segment_id=(c->>'segment_id')::uuid;
   harness_phase:='wire_requirements';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_wire_requirements(evaluation_id,segment_id,catalog_part_id,planned_quantity,unit,state)
    SELECT evaluation,x.segment_id,x.catalog_part_id,x.planned_quantity,x.unit,x.state
    FROM jsonb_to_recordset(result->'wire_requirements') x(segment_id uuid,catalog_part_id uuid,planned_quantity numeric,unit text,state text);
   harness_phase:='sheets';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_sheets(evaluation_id,id,section,ordinal,title,sort_key,piece_count)
    SELECT evaluation,x.id,x.section,x.ordinal,x.title,x.sort_key,x.piece_count FROM jsonb_to_recordset(result->'manual'->'sheets') x(id uuid,section text,ordinal integer,title text,sort_key text,piece_count integer);
   harness_phase:='sheet_members';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_sheet_members(evaluation_id,sheet_id,segment_id,ordinal)
    SELECT evaluation,x.sheet_id,x.segment_id,x.ordinal FROM jsonb_to_recordset(result->'manual'->'members') x(sheet_id uuid,segment_id uuid,ordinal integer);
   harness_phase:='sheet_ends';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  INSERT INTO public.harness_model_sheet_ends(evaluation_id,sheet_id,segment_id,side)
    SELECT evaluation,x.sheet_id,x.segment_id,x.side FROM jsonb_to_recordset(result->'manual'->'ends') x(sheet_id uuid,segment_id uuid,side text);
  END IF;
  -- An intervening source commit or code change leaves this receipt historical, never current.
  harness_phase:='publish';
  RAISE LOG 'harness_fold_phase vehicle %, phase %, fold_ms %, statement_ms %',p_vehicle_id,harness_phase,
    round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  UPDATE public.harness_model_state s SET latest_evaluation_id=evaluation,folded_epoch=st.source_epoch,
    checked_at=clock_timestamp(),last_error_code=NULL,failure_count=0,retry_after=NULL,
    last_attempt_input_hash=h,last_attempt_logic_key=lk
   WHERE s.vehicle_id=p_vehicle_id AND s.source_epoch=st.source_epoch AND public.harness_model_logic_key()=lk;
  GET DIAGNOSTICS changed=ROW_COUNT;
  RAISE LOG 'harness_fold_result vehicle %, published %, reused %, fold_ms %, statement_ms %',
    p_vehicle_id,changed=1,reused,round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000);
  RETURN jsonb_build_object('status',CASE WHEN changed=1 THEN 'current' ELSE 'source_changed' END,
    'evaluation_id',evaluation,'input_hash',h,'logic_key',lk,'reused',reused);
 EXCEPTION WHEN OTHERS OR query_canceled THEN
  -- The inner transaction rolls back all partial result rows. Only the bounded failure cursor survives.
  err:=SQLSTATE;
  GET STACKED DIAGNOSTICS harness_context=PG_EXCEPTION_CONTEXT;
  RAISE LOG 'harness_fold_failure vehicle %, SQLSTATE %, phase %, fold_ms %, statement_ms %, context %',
    p_vehicle_id,err,harness_phase,round(extract(epoch from clock_timestamp()-harness_started_at)*1000),
    round(extract(epoch from clock_timestamp()-statement_timestamp())*1000),left(harness_context,1600);
  failures:=CASE WHEN st.last_attempt_input_hash IS NOT DISTINCT FROM h AND st.last_attempt_logic_key IS NOT DISTINCT FROM lk
    THEN st.failure_count+1 ELSE 1 END;
  UPDATE public.harness_model_state s SET last_error_code=err,failure_count=failures,
    retry_after=clock_timestamp()+make_interval(secs=>least(greatest(1,coalesce((cfg->>'max_delay_seconds')::int,1)),
      greatest(1,coalesce((cfg->>'settle_seconds')::int,1))*power(2,least(failures,8)))::double precision),
    last_attempt_input_hash=h,last_attempt_logic_key=lk
   WHERE s.vehicle_id=p_vehicle_id AND s.source_epoch=st.source_epoch;
  RETURN jsonb_build_object('status','error','error',true,'error_code',err);
 END;
END $function$;
CREATE OR REPLACE FUNCTION public.harness_model_compute(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH model AS (SELECT p_input->'model' AS g),
s AS MATERIALIZED (SELECT x FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'segments') a(x)),
t AS MATERIALIZED (SELECT x FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'terminations') a(x)),
e AS MATERIALIZED (SELECT x FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'endpoints') a(x)),
net_ids AS MATERIALIZED (SELECT x->>'id' AS id FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'nets') a(x)),
part_ids AS MATERIALIZED (SELECT x->>'id' AS id FROM jsonb_array_elements(p_input->'catalog_parts') a(x)),
ends AS MATERIALIZED (
 SELECT s.x AS seg,side.side,t.x AS term,e.x AS endpoint,
  CASE WHEN s.x->>'link_state'<>'stale'
    AND s.x->>'net_id' IN (SELECT id FROM net_ids)
    AND e.x->>'node_kind'='bus' THEN 'bus'
   WHEN s.x->>'link_state'<>'stale'
    AND s.x->>'net_id' IN (SELECT id FROM net_ids)
    AND e.x->>'node_kind'='terminals' AND t.x->>'cavity_layout_id' IS NOT NULL THEN 'keyed_cavity'
   WHEN s.x->>'link_state'<>'stale'
    AND s.x->>'net_id' IN (SELECT id FROM net_ids)
    AND e.x->>'node_kind'='terminals' AND nullif(t.x->>'cavity','') IS NOT NULL
    AND t.x->>'cavity' !~* '^(stud|lug|[-+]?\s*post)' THEN 'recorded_cavity'
   ELSE 'isolated_end' END AS basis
 FROM s CROSS JOIN (VALUES ('from'),('to')) side(side)
 JOIN t ON t.x->>'id'=CASE side.side WHEN 'from' THEN s.x->>'from_termination_id' ELSE s.x->>'to_termination_id' END
 JOIN e ON e.x->>'id'=t.x->>'endpoint_id'
 WHERE t.x->>'circuit_id'=s.x->>'circuit_id'),
-- These groups compare recorded claims, not manufacturer applicability or a
-- physical continuity test. Case and annotation are deliberately preserved.
key_claims AS MATERIALIZED (
 SELECT endpoint->>'id' AS endpoint_id,term->>'cavity_layout_id' AS cavity_key,
  count(DISTINCT coalesce(term->>'cavity','')) AS labels,
  count(DISTINCT seg->>'net_id') AS nets
 FROM ends WHERE basis='keyed_cavity' GROUP BY 1,2),
label_claims AS MATERIALIZED (
 SELECT endpoint->>'id' AS endpoint_id,term->>'cavity' AS label,
  count(DISTINCT coalesce(term->>'cavity_layout_id','unkeyed')) AS keys,
  count(DISTINCT seg->>'net_id') AS nets
 FROM ends WHERE basis IN('keyed_cavity','recorded_cavity') AND nullif(term->>'cavity','') IS NOT NULL GROUP BY 1,2),
bus_claims AS MATERIALIZED (
 SELECT endpoint->>'id' AS endpoint_id,count(DISTINCT seg->>'net_id') AS nets
 FROM ends WHERE basis='bus' GROUP BY 1),
contact_states AS MATERIALIZED (
 SELECT a.*,
  CASE WHEN coalesce(k.nets,0)>1 OR coalesce(b.nets,0)>1 THEN 'fail'
   WHEN coalesce(k.labels,0)>1 OR coalesce(l.keys,0)>1 OR coalesce(l.nets,0)>1
    OR(a.basis='keyed_cavity' AND nullif(a.term->>'cavity','') IS NULL) THEN 'hold'
   ELSE 'pass' END AS contact_state
 FROM ends a
 LEFT JOIN key_claims k ON k.endpoint_id=a.endpoint->>'id' AND k.cavity_key=a.term->>'cavity_layout_id'
 LEFT JOIN label_claims l ON l.endpoint_id=a.endpoint->>'id' AND l.label=a.term->>'cavity' AND a.basis<>'bus'
 LEFT JOIN bus_claims b ON b.endpoint_id=a.endpoint->>'id' AND a.basis='bus'),
safe_ends AS MATERIALIZED (
 SELECT seg,side,term,endpoint,CASE WHEN contact_state='pass' THEN basis ELSE 'isolated_end' END AS basis,contact_state
 FROM contact_states),
keyed AS MATERIALIZED (
 SELECT *,jsonb_build_array('harness_model_node_v1',p_input->'model'->>'vehicle_id',seg->>'net_id',endpoint->>'id',basis,
   CASE basis WHEN 'bus' THEN 'bus' WHEN 'keyed_cavity' THEN term->>'cavity_layout_id'
    WHEN 'recorded_cavity' THEN term->>'cavity' ELSE jsonb_build_array(seg->>'id',side,term->>'id')::text END)::text AS node_key FROM safe_ends),
nodes AS MATERIALIZED (
 SELECT DISTINCT ON (node_key) md5(node_key)::uuid AS id,
  CASE WHEN seg->>'net_id' IN (SELECT id FROM net_ids) THEN (seg->>'net_id')::uuid END AS net_id,
  (endpoint->>'id')::uuid AS endpoint_id,
  CASE WHEN basis='keyed_cavity' THEN (term->>'cavity_layout_id')::uuid END AS cavity_layout_id,
  (seg->>'id')::uuid AS source_segment_id,(term->>'id')::uuid AS source_termination_id,basis,
  CASE WHEN basis='bus' THEN NULL ELSE term->>'cavity' END AS cavity_label
 FROM keyed ORDER BY node_key,seg->>'id',side),
attachments AS MATERIALIZED (
 SELECT (seg->>'id')::uuid AS segment_id,side,(term->>'id')::uuid AS termination_id,md5(node_key)::uuid AS node_id
 FROM keyed),
rules AS MATERIALIZED (SELECT x FROM jsonb_array_elements(p_input->'rules') a(x)),
checks AS MATERIALIZED (
 SELECT r.x->>'rule_key' AS rule_key,r.x->>'version' AS rule_version,(s.x->>'id')::uuid AS segment_id,NULL::uuid AS termination_id,NULL::uuid AS circuit_id,
  CASE r.x->>'rule_key'
   WHEN 'segment_links' THEN CASE
    WHEN EXISTS(SELECT FROM safe_ends a WHERE a.seg->>'id'=s.x->>'id' AND a.contact_state='fail') THEN 'fail'
    WHEN EXISTS(SELECT FROM safe_ends a WHERE a.seg->>'id'=s.x->>'id' AND a.contact_state='hold') THEN 'hold'
    WHEN s.x->>'from_termination_id' IS NOT NULL
     AND s.x->>'from_termination_id'=s.x->>'to_termination_id' THEN 'fail'
     ELSE CASE s.x->>'link_state' WHEN 'linked' THEN 'pass' WHEN 'stale' THEN 'fail' ELSE 'hold' END END
   WHEN 'segment_plan_agreement' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   WHEN 'segment_specification' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   WHEN 'wire_stock_key' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   WHEN 'material_source_status' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   WHEN 'new_wire_demand' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   WHEN 'planned_wire_amount' THEN public.harness_model_segment_check(r.x->>'rule_key',s.x)->>'result'
   ELSE 'hold' END AS result
 FROM s CROSS JOIN rules r WHERE r.x->>'subject_kind'='segment'
 UNION ALL
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,(t.x->>'id')::uuid,NULL::uuid,
  CASE r.x->>'rule_key'
   WHEN 'termination_cavity_key' THEN CASE
    WHEN EXISTS(SELECT FROM safe_ends a WHERE a.term->>'id'=t.x->>'id' AND a.contact_state='fail') THEN 'fail'
    WHEN EXISTS(SELECT FROM safe_ends a WHERE a.term->>'id'=t.x->>'id' AND a.contact_state='hold') THEN 'hold'
    WHEN t.x->>'cavity_layout_id' IS NOT NULL THEN 'pass' ELSE 'hold' END
   WHEN 'terminal_catalog_key' THEN CASE WHEN t.x->>'terminal_contact_catalog_id' IN (SELECT id FROM part_ids) THEN 'pass' ELSE 'hold' END
   WHEN 'seal_catalog_key' THEN CASE WHEN t.x->>'pin_seal_catalog_id' IN (SELECT id FROM part_ids) THEN 'pass' ELSE 'hold' END
   WHEN 'tool_catalog_key' THEN CASE WHEN t.x->>'crimp_tool_catalog_id' IN (SELECT id FROM part_ids) THEN 'pass' ELSE 'hold' END
   ELSE 'hold' END
 FROM t CROSS JOIN rules r WHERE r.x->>'subject_kind'='termination'
 UNION ALL
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,NULL::uuid,(c.x->>'id')::uuid,
  CASE WHEN r.x->>'rule_key'='circuit_segments' AND EXISTS(SELECT FROM s WHERE s.x->>'circuit_id'=c.x->>'id')
   AND NOT EXISTS(SELECT FROM jsonb_array_elements(coalesce(g->'unsegmented_end_records','[]'::jsonb)) u(x)
    WHERE u.x->>'circuit_id'=c.x->>'id') THEN 'pass' ELSE 'hold' END
 FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'circuits') c(x) CROSS JOIN rules r WHERE r.x->>'subject_kind'='circuit'
 UNION ALL
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,NULL::uuid,NULL::uuid,'hold'
 FROM rules r WHERE r.x->>'subject_kind'='vehicle'),
requirements AS MATERIALIZED (
 SELECT (s.x->>'id')::uuid AS segment_id,(s.x->>'wire_part_id')::uuid AS catalog_part_id,
  CASE WHEN s.x->>'wire_type' ~ '^M22759/(16|32)$' AND (s.x->>'planned_length_ft')::numeric>0
   THEN (s.x->>'planned_length_ft')::numeric END AS planned_quantity,
  CASE WHEN s.x->>'wire_type' ~ '^M22759/(16|32)$' THEN 'ft' END AS unit,
  CASE WHEN s.x->>'wire_type' ~ '^M22759/(16|32)$' AND s.x->>'wire_part_id' IS NOT NULL
    AND (s.x->>'planned_length_ft')::numeric>0
    AND s.x->>'link_state'='linked' AND s.x->>'specification_state'='agrees'
    AND s.x->>'expected_part_number' IS NOT NULL AND s.x->>'keyed_part_number'=s.x->>'expected_part_number'
    AND s.x->>'from_termination_id' IS DISTINCT FROM s.x->>'to_termination_id'
    AND NOT EXISTS (SELECT FROM checks k WHERE k.segment_id=(s.x->>'id')::uuid AND k.result<>'pass')
    AND NOT EXISTS (SELECT FROM checks k WHERE k.circuit_id=(s.x->>'circuit_id')::uuid
      AND k.rule_key='circuit_segments' AND k.result<>'pass')
   THEN 'provisional' ELSE 'held' END AS state FROM s),
components AS MATERIALIZED (
 SELECT public.harness_model_components(p_input,coalesce((SELECT jsonb_agg(to_jsonb(k)) FROM checks k),'[]'::jsonb)) AS result)
SELECT jsonb_build_object(
 'nodes',coalesce((SELECT jsonb_agg(to_jsonb(n) ORDER BY n.id) FROM nodes n),'[]'::jsonb),
 'segment_ends',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.segment_id,a.side) FROM attachments a),'[]'::jsonb),
 'checks',coalesce((SELECT jsonb_agg(to_jsonb(c)||CASE WHEN c.segment_id IS NULL THEN '{}'::jsonb ELSE coalesce((SELECT public.harness_model_segment_check(c.rule_key,s.x)-'result' FROM s WHERE s.x->>'id'=c.segment_id::text),'{}'::jsonb) END ORDER BY c.rule_key,c.segment_id,c.termination_id,c.circuit_id) FROM checks c),'[]'::jsonb)||(SELECT result->'checks' FROM components),
 'component_role_coverage',(SELECT result->'coverage' FROM components),
 'component_requirements',(SELECT result->'requirements' FROM components),
 'component_contributors',(SELECT result->'contributors' FROM components),
 'wire_requirements',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.segment_id) FROM requirements r),'[]'::jsonb))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;
CREATE OR REPLACE FUNCTION public.harness_model_inputs(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
WITH raw AS MATERIALIZED (SELECT CASE WHEN public.harness_model_visible(p_vehicle_id)
 THEN public.harness_schematic_model(p_vehicle_id) END AS g),
c AS MATERIALIZED (
 SELECT a.x || jsonb_build_object('system_category',vc.system_category,
  'from_endpoint_id',vc.from_endpoint_id,'to_endpoint_id',vc.to_endpoint_id) AS x
 FROM (SELECT o.x,(o.x->>'id')::uuid AS id FROM raw CROSS JOIN LATERAL jsonb_array_elements(g->'circuits') o(x) OFFSET 0) a
 LEFT JOIN LATERAL (SELECT w.* FROM public.vehicle_custom_circuits w WHERE w.id=a.id
  AND EXISTS(SELECT FROM public.vehicle_wiring_overlays vo WHERE vo.id=w.overlay_id AND vo.vehicle_id=p_vehicle_id) OFFSET 0) vc ON true
 WHERE a.x->>'design_status'='decided' AND NOT coalesce((a.x->>'is_superseded')::boolean,false)),
c_id_map AS MATERIALIZED (
 SELECT coalesce(jsonb_object_agg(x->>'id', true), '{}'::jsonb) AS m
 FROM c WHERE x->>'id' IS NOT NULL),
progressed_circuits AS MATERIALIZED (
 SELECT DISTINCT b.circuit_id FROM public.harness_build_events b WHERE b.vehicle_id=p_vehicle_id AND b.to_state<>'uncut'),
s AS MATERIALIZED (
 SELECT a.x || jsonb_build_object('physical_progress',
   coalesce((a.x->>'physical_progress')::boolean,false) OR hs.build_state IS DISTINCT FROM 'uncut'
   OR hs.measured_length_ft IS NOT NULL OR hs.measured_at IS NOT NULL
   OR coalesce(vc.build_state,'uncut')<>'uncut' OR to_jsonb(vc)->>'measured_length_ft' IS NOT NULL
   OR hs.vehicle_custom_circuit_id IN (SELECT circuit_id FROM progressed_circuits)) AS x
 FROM (SELECT o.x,(o.x->>'id')::uuid AS id FROM raw CROSS JOIN LATERAL jsonb_array_elements(g->'segments') o(x) OFFSET 0) a
 LEFT JOIN LATERAL (SELECT h.* FROM public.harness_segments h WHERE h.id=a.id AND h.vehicle_id=p_vehicle_id OFFSET 0) hs ON true
 LEFT JOIN LATERAL (SELECT w.* FROM public.vehicle_custom_circuits w WHERE w.id=hs.vehicle_custom_circuit_id
  AND EXISTS (SELECT FROM public.vehicle_wiring_overlays vo WHERE vo.id=w.overlay_id AND vo.vehicle_id=p_vehicle_id) OFFSET 0) vc ON true
 WHERE a.x->>'design_status'='decided' AND coalesce((a.x->>'in_current_plan')::boolean,true)
  AND (SELECT m FROM c_id_map) ? (a.x->>'circuit_id')),
s_term_map AS MATERIALIZED (
 SELECT coalesce(jsonb_object_agg(tid, true), '{}'::jsonb) AS m
 FROM (
  SELECT s.x->>'from_termination_id' AS tid FROM s WHERE s.x->>'from_termination_id' IS NOT NULL
  UNION
  SELECT s.x->>'to_termination_id' FROM s WHERE s.x->>'to_termination_id' IS NOT NULL
 ) u),
t AS MATERIALIZED (
 SELECT a.x||jsonb_build_object(
  'connector_housing_catalog_id',wt.connector_housing_catalog_id,'connector_housing_pn',wt.connector_housing_pn,
  'wedge_lock_catalog_id',wt.wedge_lock_catalog_id,'wedge_lock_pn',wt.wedge_lock_pn,
  'boot_catalog_id',wt.boot_catalog_id,'boot_pn',wt.boot_pn,
  'is_superseded',wt.is_superseded,'superseded_by',wt.superseded_by) AS x
 FROM (SELECT o.x,(o.x->>'id')::uuid AS id FROM raw CROSS JOIN LATERAL jsonb_array_elements(g->'terminations') o(x) OFFSET 0) a
 LEFT JOIN LATERAL (SELECT e.* FROM public.wire_termination_specs e WHERE e.id=a.id AND e.vehicle_id=p_vehicle_id OFFSET 0) wt ON true
 WHERE (SELECT m FROM s_term_map) ? (a.x->>'id')),
t_ep_map AS MATERIALIZED (
 SELECT coalesce(jsonb_object_agg(x->>'endpoint_id', true), '{}'::jsonb) AS m
 FROM t WHERE x->>'endpoint_id' IS NOT NULL),
unattached_wt AS MATERIALIZED (
 SELECT wt.id, wt.circuit_id, wt.endpoint_id, wt.cavity, wt.cavity_layout_id
 FROM public.wire_termination_specs wt
 WHERE wt.vehicle_id=p_vehicle_id AND NOT coalesce(wt.is_superseded,false) AND wt.superseded_by IS NULL
  AND (SELECT m FROM c_id_map) ? wt.circuit_id::text
  AND NOT ((SELECT m FROM s_term_map) ? wt.id::text)),
unattached AS MATERIALIZED (
 SELECT jsonb_build_object('id',wt.id,'circuit_id',wt.circuit_id,'endpoint_id',wt.endpoint_id,
  'cavity',wt.cavity,'cavity_layout_id',wt.cavity_layout_id,
  'endpoint_code',he.code,'endpoint_name',he.name,'endpoint_node_kind',he.node_kind) AS x
 FROM unattached_wt wt
 LEFT JOIN LATERAL (SELECT e.* FROM public.harness_endpoints e WHERE e.id=wt.endpoint_id
  AND NOT coalesce(e.is_superseded,false) AND e.superseded_by IS NULL
  AND EXISTS(SELECT FROM public.harness_designs hd WHERE hd.id=e.design_id AND hd.vehicle_id=p_vehicle_id) OFFSET 0) he ON true),
qualified_endpoints AS MATERIALIZED (
 SELECT a.x||jsonb_build_object('design_status',he.design_status,'is_superseded',he.is_superseded,'superseded_by',he.superseded_by) AS x
 FROM (SELECT o.x,(o.x->>'id')::uuid AS id FROM raw CROSS JOIN LATERAL jsonb_array_elements(g->'endpoints') o(x) OFFSET 0) a
 LEFT JOIN LATERAL (SELECT e.* FROM public.harness_endpoints e WHERE e.id=a.id
  AND EXISTS(SELECT FROM public.harness_designs hd WHERE hd.id=e.design_id AND hd.vehicle_id=p_vehicle_id) OFFSET 0) he ON true),
splices AS MATERIALIZED (
 SELECT jsonb_build_object('id',sp.id,'endpoint_id',sp.endpoint_id,'placement',sp.placement,'cavity',sp.cavity,
  'part_id',sp.part_id,'part_number',sp.part_number) AS x
 FROM public.harness_splices sp WHERE sp.vehicle_id=p_vehicle_id AND NOT sp.is_superseded AND sp.superseded_by IS NULL
  AND((SELECT m FROM t_ep_map) ? sp.endpoint_id::text
   OR EXISTS(SELECT FROM public.harness_splice_members m WHERE m.splice_id=sp.id AND (SELECT m FROM c_id_map) ? m.circuit_id::text))),
splice_members AS MATERIALIZED (
 SELECT jsonb_build_object('id',sm.id,'splice_id',sm.splice_id,'circuit_id',sm.circuit_id,'ordinal',sm.ordinal,
  'member_label',sm.member_label,'side',sm.side) AS x
 FROM public.harness_splice_members sm WHERE sm.splice_id::text IN(SELECT x->>'id' FROM splices)),
allowed(k,keys) AS (VALUES
  ('circuits',ARRAY['id','code','name','section','system_category','from_endpoint_id','to_endpoint_id','design_status','gauge_awg','colour','wire_type','is_superseded','superseded_by']::text[]),
  ('segments',ARRAY['id','net_id','circuit_id','current_circuit_id','reference_fingerprint','from_termination_id','to_termination_id','wire_part_id','gauge_awg','colour','planned_length_ft','planned_length_method','measured_length_ft','measured_at','build_state','design_status','in_current_plan','expected_gauge_awg','expected_colour','expected_part_number','expected_part_id','physical_progress','needs_revision','circuit_code','circuit_gauge_awg','circuit_colour','wire_type','keyed_part_number','link_state','specification_state','blockers']::text[]),
  ('terminations',ARRAY['id','circuit_id','endpoint_id','cavity','cavity_layout_id','terminal_contact_catalog_id','terminal_contact_pn','pin_seal_catalog_id','pin_seal_pn','crimp_tool_catalog_id','crimp_tool_pn','connector_housing_catalog_id','connector_housing_pn','wedge_lock_catalog_id','wedge_lock_pn','boot_catalog_id','boot_pn','is_superseded','superseded_by']::text[]),
  ('endpoints',ARRAY['id','code','name','type','node_kind','part_number','topology_node_id','design_status','is_superseded','superseded_by']::text[]),
  ('nets',ARRAY['id','code','signal_id','signal_link_state','signal_reference_fingerprint','function','nominal_current_a','peak_current_a','protection_pdm_channel_ids','protection_pdm_channel_id','protection_fuse_part_id','protection_setting_a','is_superseded','superseded_by']::text[]),
  ('connector_matings',ARRAY['from_endpoint_id','to_endpoint_id','relation']::text[]),
  ('splices',ARRAY['id','endpoint_id','placement','cavity','part_id','part_number']::text[]),
  ('splice_members',ARRAY['id','splice_id','circuit_id','ordinal','member_label','side']::text[]),
  ('unsegmented_end_records',ARRAY['id','circuit_id','endpoint_id','cavity','cavity_layout_id','endpoint_code','endpoint_name','endpoint_node_kind']::text[]),
  ('evidence_edges',ARRAY['id','observation_id','row_kind','row_id','field','relation']::text[])),
objects AS (
 SELECT a.k,coalesce(jsonb_agg(coalesce((SELECT jsonb_object_agg(j.key,j.value) FROM jsonb_each(x) j
    WHERE j.key=ANY(a.keys)),'{}'::jsonb) ORDER BY x->>'id',x::text) FILTER(WHERE x IS NOT NULL),'[]'::jsonb) AS items
 FROM raw CROSS JOIN allowed a LEFT JOIN LATERAL jsonb_array_elements(
  CASE a.k WHEN 'circuits' THEN coalesce((SELECT jsonb_agg(x) FROM c),'[]'::jsonb)
   WHEN 'segments' THEN coalesce((SELECT jsonb_agg(x) FROM s),'[]'::jsonb)
   WHEN 'terminations' THEN coalesce((SELECT jsonb_agg(x) FROM t),'[]'::jsonb)
   WHEN 'endpoints' THEN coalesce((SELECT jsonb_agg(x) FROM qualified_endpoints),'[]'::jsonb)
   WHEN 'splices' THEN coalesce((SELECT jsonb_agg(x) FROM splices),'[]'::jsonb)
   WHEN 'splice_members' THEN coalesce((SELECT jsonb_agg(x) FROM splice_members),'[]'::jsonb)
   WHEN 'unsegmented_end_records' THEN coalesce((SELECT jsonb_agg(x) FROM unattached),'[]'::jsonb)
   ELSE coalesce(g->a.k,'[]'::jsonb) END) o(x) ON true GROUP BY a.k),
model AS (
 SELECT jsonb_object_agg(k,items) || jsonb_build_object('contract_version',2,'vehicle_id',p_vehicle_id,
  'snapshot_kind','current_read_not_published_revision','selection','decided_design') AS g
 FROM objects WHERE EXISTS (SELECT FROM raw WHERE g IS NOT NULL) HAVING count(*)>0),
part_ids AS (
 SELECT (x->>'wire_part_id')::uuid AS id FROM s
 UNION SELECT (x->>'terminal_contact_catalog_id')::uuid FROM t
 UNION SELECT (x->>'pin_seal_catalog_id')::uuid FROM t
 UNION SELECT (x->>'crimp_tool_catalog_id')::uuid FROM t
 UNION SELECT (x->>'connector_housing_catalog_id')::uuid FROM t
 UNION SELECT (x->>'wedge_lock_catalog_id')::uuid FROM t
 UNION SELECT (x->>'boot_catalog_id')::uuid FROM t
 UNION SELECT (x->>'part_id')::uuid FROM splices)
SELECT jsonb_build_object('model',g,
 'catalog_parts',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'part_number',p.part_number) ORDER BY p.id)
   FROM public.catalog_parts p WHERE p.id IN (SELECT id FROM part_ids)),'[]'::jsonb),
 'rules',coalesce((SELECT jsonb_agg(jsonb_build_object('rule_key',r.rule_key,'version',r.version,
   'subject_kind',r.subject_kind,'description',r.description,'display_name',r.display_name,
   'attention_action',r.attention_action,'attention_order',r.attention_order,'implementation',r.implementation::text)
   ORDER BY r.rule_key) FROM public.harness_model_rules r WHERE r.is_current),'[]'::jsonb))
FROM model
  );
END;
$function$;
DROP FUNCTION IF EXISTS public.harness_wire_facts(jsonb);
DROP FUNCTION IF EXISTS public.harness_wire_ratings();
COMMIT;
