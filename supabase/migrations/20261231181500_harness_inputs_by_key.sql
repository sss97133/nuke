-- The schematic of a car's harness, for a visitor (20261231181500).
--
-- WHY   The wiring page asks harness_source_workspace, and that harness_model_inputs. For the one car with a whole harness it ran into the 15 s a visitor has (2026-12-31
--       10:12Z, four calls of four), and the page stayed on "Reading the physical wiring model"; run as the owner of the tables it takes under 2 s. The function joins the
--       rows of the graph back to their tables by an id it takes out of JSON. Under row rules PostgreSQL may not use a key's index for that, because reading a value out of
--       JSON is not leakproof, so it read the whole wire table again, rules and all, for every wire: 460 times 3,648 rows.
-- SHAPE The id is taken out of JSON first, in a step of its own (fenced by OFFSET 0), and each of the six lookups is a query of its own per row (LATERAL, fenced too) that
--       is handed the plain id: the key's index serves it. The fence on the ids is what counts: with the id taken out inside the lookup, 17.6, which runs live, uses the
--       index and 17.12 does not. On a copy with the live rules, one after the other, a visitor waits 0.13 s in place of 1.5 s, and 0.13 s in place of 2.8 s with the next design in. The answer is
--       the same to the byte as before, for the owner and for a visitor.
-- RULES No grant and no row rule changes. The body this replaces ran live but was in no migration (scripts/ci/function-drift-accepted.tsv); it is in the undo file.
-- Contract: supabase/sql/test_harness_inputs_by_key.sql. Undo: supabase/rollbacks/20261231181500_harness_inputs_by_key_down.sql.

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'harness_model_inputs' AND md5(p.prosrc) = '37a4c1315b1cc3657f434eaa50a45650') THEN
    RAISE EXCEPTION 'harness_model_inputs is not what this was written on: read it again first';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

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

COMMIT;
