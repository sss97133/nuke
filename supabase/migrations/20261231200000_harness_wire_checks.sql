-- Every wire of a harness is checked by the harness evaluator (20261231200000).
--
-- WHY   The wiring page prints RIGHT, WRONG or INCOMPLETE on each wire from vehicle_custom_circuits.checks, and a script of the wiring registry wrote those by hand. Any
--       change of a wire clears them, so a wire a chat, a person or a job writes stays UNCHECKED until somebody runs the script again. The database has an evaluator that
--       reads the whole harness after every change (harness_model_fold) and has rules as rows, but none of its 16 rules asks whether a wire is right.
-- SHAPE Five more rule rows, each about one wire: both ends, pin, box output, protection, way through. The evaluator's input gets the rows they need beside the model
--       (wire_rows: a wire's run and fuse, a plug's place, what a hole takes, the loom's points and branches, the outputs of the power boxes, the makers' pin tables, and
--       what a gauge carries, read from the stored page of the maker's manual). harness_wire_facts puts them together per wire, harness_wire_check judges, and the verdict
--       lands as a row of harness_model_checks with a note in words. The tables the rules read mark the harness as changed, as the others do. The page asks
--       harness_wire_checks, with the visitor's own rights.
-- RULES What is not recorded leaves a wire open; only what contradicts itself fails. The rules on structure answer exactly as before. A rule that does not apply gives no row.
--       On a private copy of the one harness on file, with its rows of 31 December 2026: 344 wires right, 99 open, 17 against a rule.
-- Contract: supabase/sql/test_harness_wire_checks.sql. Undo: supabase/rollbacks/20261231200000_harness_wire_checks_down.sql.

DO $guard$
DECLARE x record;
BEGIN
 FOR x IN SELECT * FROM (VALUES
  ('harness_model_inputs(uuid)','c706f7748ab6514250c46ed77d3ff710'),
  ('harness_model_compute(jsonb)','60e2ce701a90062db9dc1aed42289195'),
  ('harness_model_fold(uuid)','e62aee7197cfe8402057db1943d3aff3'),
  ('harness_model_logic_snapshot()','559269fe62146a9fe9e4c6229bb8d4d7'),
  ('harness_model_source_changed()','a0ba2f4dca4281c429806829bf9b3b85')) v(f,body) LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.'||x.f) AND md5(p.prosrc) = x.body) THEN
   RAISE EXCEPTION '% is not what this was written on: read it again first', x.f;
  END IF;
 END LOOP;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- What a rule found, in words, on its own row. The rules that judge structure give none.
ALTER TABLE public.harness_model_checks ADD COLUMN note text CONSTRAINT harness_model_checks_note_says CHECK (note <> '');
COMMENT ON COLUMN public.harness_model_checks.note IS 'What the check found, in words a person at the truck can act on. Given by the wire rules (harness_wire_check), empty for the rules on structure.';

-- What the maker of the power boxes says a wire of each gauge carries, read from his page as it is stored; nothing is typed in here.
CREATE OR REPLACE FUNCTION public.harness_wire_ratings() RETURNS TABLE(awg integer, amps_80c numeric, amps_100c numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
 SELECT m[1]::integer, m[2]::numeric, m[3]::numeric FROM public.document_pages p
 CROSS JOIN LATERAL regexp_matches(p.extracted_text, '^[[:blank:]]*([0-9]+)#[[:blank:]]+([0-9.]+)‡?[[:blank:]]+([0-9.]+)‡?[[:blank:]]+[0-9.]+[[:blank:]]+[0-9.]+[[:blank:]]*$', 'gn') m
 WHERE p.id = '5b962e61-ab64-44d3-855c-bd77c05997e9'
$function$;
COMMENT ON FUNCTION public.harness_wire_ratings() IS 'Amps a single M22759/16 wire carries at 80 and at 100 degrees C, by gauge, read from the stored page 48 of the MoTeC PDM User Manual (document_pages 5b962e61-ab64-44d3-855c-bd77c05997e9). The maker calls the figures an indication only.';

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
  'from_endpoint_id',vc.from_endpoint_id,'to_endpoint_id',vc.to_endpoint_id) AS x,
  vc.routing_description AS run,vc.fuse_type,vc.fuse_rating_amps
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
 SELECT a.x||jsonb_build_object('design_status',he.design_status,'is_superseded',he.is_superseded,'superseded_by',he.superseded_by) AS x,he.location_zone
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
-- What the wire rules read beside the model: a wire's run and fuse, a plug's side of the firewall, what a hole takes, the points and
-- branches of the loom, the outputs of the power boxes, the makers' pin tables and what a gauge carries.
wire_rows AS (
 SELECT jsonb_build_object(
  'wires',coalesce((SELECT jsonb_agg(jsonb_build_object('id',x->>'id','run',run,'fuse',fuse_type,'fuse_a',fuse_rating_amps) ORDER BY x->>'id') FROM c),'[]'::jsonb),
  'plugs',coalesce((SELECT jsonb_agg(jsonb_build_object('id',x->>'id','zone',location_zone) ORDER BY x->>'id') FROM qualified_endpoints WHERE location_zone IS NOT NULL),'[]'::jsonb),
  'holes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id,'takes',l.wire_gauge_range) ORDER BY l.id) FROM public.connector_cavity_layouts l
    WHERE l.id IN (SELECT (x->>'cavity_layout_id')::uuid FROM t) AND l.wire_gauge_range IS NOT NULL),'[]'::jsonb),
  'points',coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'code',n.node_code,'kind',n.kind) ORDER BY n.id) FROM public.harness_topology_nodes n
    WHERE n.vehicle_id=p_vehicle_id AND NOT n.is_superseded),'[]'::jsonb),
  'branches',coalesce((SELECT jsonb_agg(jsonb_build_object('a',l.from_node_id,'b',l.to_node_id) ORDER BY l.id) FROM public.vehicle_harness_landmarks l
    WHERE l.vehicle_id=p_vehicle_id AND NOT l.is_superseded AND l.from_node_id IS NOT NULL AND l.to_node_id IS NOT NULL),'[]'::jsonb),
  'outputs',coalesce((SELECT jsonb_agg(jsonb_build_object('box',regexp_replace(u.model,'^MoTeC ',''),'n',ch.channel_number,'load_a',ch.load_a,'limit_a',ch.max_current_setting_a,
     'most_a',ch.fuse_rating_amps,'status',ch.setting_status,'switched_by',ch.trigger_logic) ORDER BY u.model,ch.channel_number,ch.id)
    FROM public.pdm_units u LEFT JOIN public.pdm_channels ch ON ch.pdm_unit_id=u.id WHERE u.vehicle_id=p_vehicle_id),'[]'::jsonb),
  'pins',coalesce((SELECT jsonb_agg(jsonb_build_object('box',m.device_model,'plug',m.connector_name,'pin',m.pin_number,'does',m.pin_function) ORDER BY m.device_model,m.connector_name,m.pin_number,m.id)
    FROM public.device_pin_maps m WHERE m.device_family IN ('ecu','pdm') AND m.firmware_version IS NULL
     AND m.device_model IN (SELECT split_part(x->>'code','-',1) FROM qualified_endpoints)),'[]'::jsonb),
  'gauges',coalesce((SELECT jsonb_agg(jsonb_build_object('awg',w.awg,'amps_80c',w.amps_80c,'amps_100c',w.amps_100c) ORDER BY w.awg) FROM public.harness_wire_ratings() w),'[]'::jsonb)) AS x),
part_ids AS (
 SELECT (x->>'wire_part_id')::uuid AS id FROM s
 UNION SELECT (x->>'terminal_contact_catalog_id')::uuid FROM t
 UNION SELECT (x->>'pin_seal_catalog_id')::uuid FROM t
 UNION SELECT (x->>'crimp_tool_catalog_id')::uuid FROM t
 UNION SELECT (x->>'connector_housing_catalog_id')::uuid FROM t
 UNION SELECT (x->>'wedge_lock_catalog_id')::uuid FROM t
 UNION SELECT (x->>'boot_catalog_id')::uuid FROM t
 UNION SELECT (x->>'part_id')::uuid FROM splices)
SELECT jsonb_build_object('model',g,'wire_rows',(SELECT x FROM wire_rows),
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

-- Each wire with everything its rules ask for: its ends, its pieces, the contacts and box outputs on its net, what lets current into it and what its gauge carries.
CREATE OR REPLACE FUNCTION public.harness_wire_facts(p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN (
WITH RECURSIVE
plug AS MATERIALIZED (
 SELECT e.id, e.code, e.node_kind, e.type AS kind, z.zone, e.topology_node_id AS node_id
 FROM jsonb_to_recordset(p_input#>'{model,endpoints}') e(id uuid, code text, node_kind text, type text, topology_node_id uuid)
 LEFT JOIN jsonb_to_recordset(p_input#>'{wire_rows,plugs}') z(id uuid, zone text) ON z.id = e.id),
wire AS MATERIALIZED (
 SELECT c.id, c.code AS circuit_code, c.name AS circuit_name, c.gauge_awg AS wire_gauge_awg, c.from_endpoint_id, c.to_endpoint_id, r.run AS routing_description, r.fuse AS fuse_type, r.fuse_a AS fuse_rating_amps
 FROM jsonb_to_recordset(p_input#>'{model,circuits}') c(id uuid, code text, name text, gauge_awg integer, from_endpoint_id uuid, to_endpoint_id uuid)
 LEFT JOIN jsonb_to_recordset(p_input#>'{wire_rows,wires}') r(id uuid, run text, fuse text, fuse_a numeric) ON r.id = c.id),
piece AS MATERIALIZED (
 SELECT s.circuit_id AS wire_id, s.net_id, s.from_termination_id AS a, s.to_termination_id AS b
 FROM jsonb_to_recordset(p_input#>'{model,segments}') s(circuit_id uuid, net_id uuid, from_termination_id uuid, to_termination_id uuid)),
point AS MATERIALIZED (SELECT n.id, n.code AS node_code, n.kind FROM jsonb_to_recordset(p_input#>'{wire_rows,points}') n(id uuid, code text, kind text)),
branch AS MATERIALIZED (SELECT l.a, l.b FROM jsonb_to_recordset(p_input#>'{wire_rows,branches}') l(a uuid, b uuid)),
raw_end AS MATERIALIZED (
 SELECT t.id, t.circuit_id, t.endpoint_id, t.cavity, t.cavity_layout_id, false AS uncut
 FROM jsonb_to_recordset(p_input#>'{model,terminations}') t(id uuid, circuit_id uuid, endpoint_id uuid, cavity text, cavity_layout_id uuid)
 UNION ALL SELECT t.id, t.circuit_id, t.endpoint_id, t.cavity, t.cavity_layout_id, true
 FROM jsonb_to_recordset(p_input#>'{model,unsegmented_end_records}') t(id uuid, circuit_id uuid, endpoint_id uuid, cavity text, cavity_layout_id uuid)),
wire_end AS MATERIALIZED (
 SELECT t.id, t.circuit_id AS wire_id, p.id AS plug_id, p.code, p.node_kind, p.kind, p.zone, p.node_id, nullif(btrim(t.cavity), '') AS contact, l.takes,
        coalesce(n.kind IN ('bulkhead', 'grommet'), false) AS hole, t.uncut
 FROM raw_end t JOIN wire w ON w.id = t.circuit_id JOIN plug p ON p.id = t.endpoint_id
 LEFT JOIN jsonb_to_recordset(p_input#>'{wire_rows,holes}') l(id uuid, takes text) ON l.id = t.cavity_layout_id LEFT JOIN point n ON n.id = p.node_id),
-- Without its holes and grommets the loom falls apart into the places a wire can only leave through one: engine bay, cab, each door, under the floor. A branch whose far
-- point no longer stands says nothing.
way AS MATERIALIZED (
 SELECT x.a, x.b, q.kind IN ('bulkhead', 'grommet') AS from_hole, p.kind IN ('bulkhead', 'grommet') AS to_hole FROM branch l CROSS JOIN LATERAL (VALUES (l.a, l.b), (l.b, l.a)) x(a, b)
 JOIN point p ON p.id = x.b JOIN point q ON q.id = x.a),
reach AS (SELECT DISTINCT w.a AS root, w.a AS id FROM way w WHERE NOT w.from_hole UNION SELECT r.root, w.b FROM reach r JOIN way w ON w.a = r.id WHERE NOT w.to_hole),
place AS MATERIALIZED (SELECT id AS node_id, min(root::text) AS place FROM reach GROUP BY id),
net_wire AS MATERIALIZED (SELECT DISTINCT net_id, wire_id FROM piece WHERE net_id IS NOT NULL),
-- One contact can only belong to one net: where two are named for it, the record does not say which post, cavity or lead is meant.
shared AS MATERIALIZED (
 SELECT e.plug_id, e.contact FROM wire_end e JOIN net_wire n ON n.wire_id = e.wire_id WHERE e.node_kind = 'terminals' AND e.contact IS NOT NULL AND NOT e.uncut
 GROUP BY 1, 2 HAVING count(DISTINCT n.net_id) > 1),
-- What the makers' own tables say about the contacts of the engine computer and the power boxes
maker_pin AS MATERIALIZED (
 SELECT m.box, m.plug, m.pin, m.does, coalesce(substring(m.does, '^OUT([0-9]+)'), substring(m.does, '^Output ([0-9]+)'))::integer AS output,
        regexp_replace(upper(m.pin), '^([A-Z]+)0*([0-9]+)$', '\1\2') AS plain
 FROM jsonb_to_recordset(p_input#>'{wire_rows,pins}') m(box text, plug text, pin text, does text)),
output AS MATERIALIZED (
 SELECT o.* FROM jsonb_to_recordset(p_input#>'{wire_rows,outputs}') o(box text, n integer, load_a numeric, limit_a numeric, most_a numeric, status text, switched_by text)),
box_end AS MATERIALIZED (
 SELECT e.*, split_part(e.code, '-', 1) AS box, 'Connector_' || split_part(e.code, '-', 2) AS box_plug, split_part(e.code, '-', 2) || '-' || e.contact AS long,
        regexp_replace(upper(e.contact), '^([A-Z]+)0*([0-9]+)$', '\1\2') AS plain,
        EXISTS (SELECT 1 FROM maker_pin m WHERE m.box = split_part(e.code, '-', 1) AND m.plug = 'Connector_' || split_part(e.code, '-', 2)) AS listed
 FROM wire_end e WHERE e.code ~ '^[^-]+-[A-Za-z]$' AND split_part(e.code, '-', 1) IN (SELECT box FROM maker_pin UNION SELECT box FROM output)),
pin AS MATERIALIZED (
 SELECT DISTINCT e.wire_id, e.code, e.contact, m.does, m.output, e.box, e.listed
 FROM box_end e LEFT JOIN maker_pin m ON m.box = e.box AND m.plug = e.box_plug
   AND CASE WHEN m.pin LIKE split_part(e.code, '-', 2) || '-%' THEN m.pin = e.long ELSE m.plain = e.plain END),
-- Leads of one output on one net that meet again at the same plug or splice carry it together; a lead that goes somewhere of its own has to carry all of it.
own_output AS MATERIALIZED (
 SELECT p.wire_id, p.box, p.output AS n, count(*) OVER (PARTITION BY p.box, p.output, coalesce(m.net, w.id::text), coalesce(CASE WHEN f.code = p.code THEN w.to_endpoint_id ELSE w.from_endpoint_id END, w.id)) AS leads,
        ch.load_a, ch.limit_a, ch.most_a, ch.status, ch.switched_by
 FROM pin p JOIN wire w ON w.id = p.wire_id LEFT JOIN plug f ON f.id = w.from_endpoint_id LEFT JOIN (SELECT wire_id, min(net_id::text) AS net FROM net_wire GROUP BY wire_id) m ON m.wire_id = w.id
 LEFT JOIN output ch ON ch.box = p.box AND ch.n = p.output WHERE p.output IS NOT NULL AND p.box IN (SELECT box FROM output)),
-- The outputs behind a wire: those it lands on itself, whether or not it is divided into pieces, and those of its net.
fed AS MATERIALIZED (
 SELECT DISTINCT ON (x.wire_id, x.box, x.n) x.* FROM (
  SELECT o.wire_id, o.box, o.n, o.leads, o.load_a, o.limit_a, o.most_a, o.status, o.switched_by, true AS here FROM own_output o
  UNION ALL SELECT nw.wire_id, o.box, o.n, o.leads, o.load_a, o.limit_a, o.most_a, o.status, o.switched_by, false
  FROM own_output o JOIN net_wire src ON src.wire_id = o.wire_id JOIN net_wire nw ON nw.net_id = src.net_id) x ORDER BY x.wire_id, x.box, x.n, x.here DESC),
-- Every way current comes into a net: an output of a power box with its limit, and each wire that brings it from a battery post, a stud or the far side of a fuse, with the
-- fuse recorded on that wire. A negative post, a ground bar and the near side of a fuse bring nothing in.
net_feed AS MATERIALIZED (
 SELECT DISTINCT nw.net_id, o.box || ' output ' || o.n AS what, o.n AS ord, o.limit_a AS amps, NULL::text AS side FROM own_output o JOIN net_wire nw ON nw.wire_id = o.wire_id
 UNION ALL SELECT DISTINCT nw.net_id, coalesce(nullif(btrim(w.fuse_type), ''), 'the fuse of ' || w.circuit_code), 0, w.fuse_rating_amps, e.code
 FROM wire_end e JOIN net_wire nw ON nw.wire_id = e.wire_id JOIN wire w ON w.id = e.wire_id WHERE e.kind IN ('power_source', 'fuse') AND coalesce(e.contact, '') !~* '^-|ground|^line|^feed'),
-- Together they let the sum through; one of them unknown leaves the whole unknown.
net_guard AS MATERIALIZED (
 SELECT net_id, CASE WHEN bool_and(amps IS NOT NULL) THEN sum(amps) END AS amps, bool_or(side IS NOT NULL AND amps IS NULL) AS battery,
        CASE WHEN bool_and(amps IS NOT NULL) THEN string_agg(what, ' and ' ORDER BY ord, what COLLATE "C")
         ELSE concat_ws(' and ', string_agg(what, ' and ' ORDER BY ord, what COLLATE "C") FILTER (WHERE amps IS NULL AND side IS NULL),
           'the battery side (' || string_agg(DISTINCT side COLLATE "C", ', ' ORDER BY side COLLATE "C") FILTER (WHERE amps IS NULL) || ')') END AS what
 FROM net_feed GROUP BY net_id),
-- A relay passes on what feeds it: the nets on its load contacts belong together, coils and grounds do not.
relay_net AS MATERIALIZED (
 SELECT DISTINCT e.plug_id, e.code, w.net_id FROM wire_end e JOIN net_wire w ON w.wire_id = e.wire_id WHERE e.kind = 'relay' AND e.contact ~* 'contact|motor' AND e.contact !~* 'ground'),
behind AS (
 SELECT net_id AS root, net_id, 0 AS steps, NULL::text AS relay FROM net_wire
 UNION SELECT b.root, r2.net_id, b.steps + 1, concat_ws(', then ', r2.code, b.relay) FROM behind b JOIN relay_net r1 ON r1.net_id = b.net_id JOIN relay_net r2 ON r2.plug_id = r1.plug_id AND r2.net_id <> b.net_id WHERE b.steps < 3),
-- What a wire hangs on, its own net first, then what a relay can put on it. The worst counts: an unknown one before any, then the largest.
way_in AS MATERIALIZED (
 SELECT DISTINCT ON (nw.wire_id) nw.wire_id, g.amps, g.battery, g.what, b.relay
 FROM net_wire nw JOIN behind b ON b.root = nw.net_id JOIN net_guard g ON g.net_id = b.net_id ORDER BY nw.wire_id, (g.amps IS NOT NULL), g.amps DESC, b.steps, b.relay COLLATE "C", g.net_id),
-- What the maker's table says a gauge carries; for a gauge it does not list, the next thinner one is the least it carries.
rated AS MATERIALIZED (SELECT r.awg, r.amps_80c, r.amps_100c FROM jsonb_to_recordset(p_input#>'{wire_rows,gauges}') r(awg integer, amps_80c numeric, amps_100c numeric)),
carry AS MATERIALIZED (
 SELECT w.id AS wire_id, r.awg, CASE WHEN h.hot THEN r.amps_100c ELSE r.amps_80c END AS amps, h.hot
 FROM wire w CROSS JOIN LATERAL (SELECT coalesce(bool_or(e.zone = 'engine' OR (e.zone IS NULL AND e.kind IS DISTINCT FROM 'splice')), true) AS hot FROM wire_end e WHERE e.wire_id = w.id) h
 CROSS JOIN LATERAL (SELECT * FROM rated r WHERE r.awg >= w.wire_gauge_awg ORDER BY r.awg LIMIT 1) r)
SELECT coalesce(jsonb_agg(jsonb_build_object(
  'circuit_id', w.id, 'code', w.circuit_code, 'name', w.circuit_name, 'awg', w.wire_gauge_awg, 'run', w.routing_description,
  'from', (SELECT p.code FROM plug p WHERE p.id = w.from_endpoint_id), 'to', (SELECT p.code FROM plug p WHERE p.id = w.to_endpoint_id),
  'fuse', w.fuse_type, 'fuse_a', w.fuse_rating_amps,
  'pieces', (SELECT count(*) FROM piece s WHERE s.wire_id = w.id),
  'way_in', (SELECT jsonb_build_object('amps', y.amps, 'what', y.what, 'relay', y.relay, 'battery', y.battery) FROM way_in y WHERE y.wire_id = w.id),
  'carries', (SELECT jsonb_build_object('amps', c.amps, 'awg', c.awg, 'at', CASE WHEN c.hot THEN 100 ELSE 80 END) FROM carry c WHERE c.wire_id = w.id),
  'ends', coalesce((SELECT jsonb_agg(jsonb_build_object('plug', e.code, 'node', e.node_kind, 'kind', e.kind, 'zone', e.zone, 'contact', e.contact, 'takes', e.takes, 'hole', e.hole, 'uncut', e.uncut,
                     'shared', EXISTS (SELECT 1 FROM shared h WHERE h.plug_id = e.plug_id AND h.contact = e.contact AND NOT e.uncut))
                    ORDER BY e.code COLLATE "C", e.contact COLLATE "C", e.id) FROM wire_end e WHERE e.wire_id = w.id), '[]'),
  'steps', coalesce((SELECT jsonb_agg(jsonb_build_object('a', a.code, 'b', b.code, 'za', a.zone, 'zb', b.zone, 'hole', a.hole OR b.hole, 'pa', pa.place, 'pb', pb.place) ORDER BY a.code COLLATE "C", b.code COLLATE "C", a.id)
                    FROM piece s JOIN wire_end a ON a.id = s.a JOIN wire_end b ON b.id = s.b LEFT JOIN place pa ON pa.node_id = a.node_id LEFT JOIN place pb ON pb.node_id = b.node_id WHERE s.wire_id = w.id), '[]'),
  'pins', coalesce((SELECT jsonb_agg(DISTINCT jsonb_build_object('plug', p.code, 'contact', p.contact, 'does', p.does, 'listed', p.listed, 'here', p.wire_id = w.id))
                    FROM pin p WHERE p.wire_id = w.id OR p.wire_id IN (SELECT o.wire_id FROM net_wire me JOIN net_wire o ON o.net_id = me.net_id WHERE me.wire_id = w.id)), '[]'),
  'outputs', coalesce((SELECT jsonb_agg(jsonb_build_object('box', f.box, 'n', f.n, 'leads', f.leads, 'here', f.here, 'load_a', f.load_a, 'limit_a', f.limit_a, 'most_a', f.most_a, 'status', f.status, 'switched_by', f.switched_by)
                    ORDER BY f.box, f.n) FROM fed f WHERE f.wire_id = w.id), '[]')
 ) ORDER BY w.id), '[]') FROM wire w
  );
END $function$;
COMMENT ON FUNCTION public.harness_wire_facts(jsonb) IS 'Step of harness_model_compute: one object per selected wire with its ends, pieces, the contacts and outputs on its net, its way in and what its gauge carries, worked out from the evaluation''s own input and nothing else.';

-- The five rules. NULL: the rule does not apply to this wire. What is missing leaves a wire open, only what contradicts itself fails.
CREATE OR REPLACE FUNCTION public.harness_wire_check(p_rule text, p_wire jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'pg_catalog', 'public' AS $function$
DECLARE w jsonb := p_wire; name_ text := coalesce(w->>'name', ''); bad text; open_ text; ok text; amps numeric; carries numeric := (w#>>'{carries,amps}')::numeric; size text := CASE w->>'awg' WHEN '0' THEN '1/0' WHEN '-1' THEN '2/0' WHEN '-2' THEN '3/0' WHEN '-3' THEN '4/0' ELSE w->>'awg' END || ' AWG';
BEGIN
 CASE p_rule

 WHEN 'wire_both_ends' THEN
  IF w->>'from' IS NULL OR w->>'to' IS NULL THEN
   RETURN jsonb_build_object('result', 'hold', 'note', CASE WHEN w->>'from' IS NULL THEN 'where it starts is not recorded' ELSE 'where it goes is not recorded' END);
  END IF;
  -- A shield is tied to ground at one end only and cut back at the other.
  SELECT string_agg(x.p, ', ' ORDER BY x.p COLLATE "C") INTO open_ FROM (SELECT w->>'from' AS p UNION SELECT w->>'to') x
   WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(w->'ends') e WHERE e->>'plug' = x.p);
  IF open_ IS NOT NULL AND name_ ~* 'shield drain$' AND EXISTS (SELECT 1 FROM jsonb_array_elements(w->'ends') e WHERE e->>'plug' IN (w->>'from', w->>'to')) THEN
   RETURN jsonb_build_object('result', 'pass', 'note', 'a shield, tied to ground at one end; cut back at ' || open_);
  END IF;
  IF open_ IS NOT NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'no wire end recorded at ' || open_); END IF;
  SELECT string_agg(DISTINCT (e->>'plug' || coalesce(' (' || left(e->>'contact', 60) || ')', '')) COLLATE "C", ', ') INTO open_ FROM jsonb_array_elements(w->'ends') e
   WHERE e->>'node' = 'terminals' AND NOT (e->>'uncut')::boolean AND (e->>'contact' IS NULL OR e->>'contact' ~* '\m(unknown|todo|tbd)\M|\?');
  IF open_ IS NOT NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'contact not known at ' || open_); END IF;
  SELECT string_agg(DISTINCT (e->>'plug' || ' (' || left(e->>'contact', 60) || ')') COLLATE "C", ', ') INTO open_ FROM jsonb_array_elements(w->'ends') e WHERE (e->>'shared')::boolean;
  IF open_ IS NOT NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'one contact is named for two nets, so which one is meant is not recorded: ' || open_); END IF;
  IF (w->>'pieces')::int = 0 THEN RETURN jsonb_build_object('result', 'hold', 'note', 'it is not laid out in pieces yet, so what it hangs on cannot be followed'); END IF;
  RETURN jsonb_build_object('result', 'pass', 'note', w->>'from' || ' to ' || (w->>'to'));

 WHEN 'wire_pin_job' THEN
  SELECT string_agg(p->>'plug' || ' ' || (p->>'contact') || CASE WHEN p->>'does' IS NULL THEN ' is not a contact the maker lists' ELSE ' is a contact the maker leaves empty' END, '; ' ORDER BY (p->>'plug') COLLATE "C", (p->>'contact') COLLATE "C")
    FILTER (WHERE (p->>'listed')::boolean AND p->>'contact' IS NOT NULL AND (p->>'does' IS NULL OR p->>'does' ~* '^not connected')),
   string_agg(DISTINCT (p->>'plug') COLLATE "C", ', ') FILTER (WHERE p->>'contact' IS NOT NULL AND NOT (p->>'listed')::boolean)
   INTO bad, open_ FROM jsonb_array_elements(w->'pins') p WHERE (p->>'here')::boolean;
  IF bad IS NOT NULL THEN RETURN jsonb_build_object('result', 'fail', 'note', bad); END IF;
  -- Contacts that one net may not join: a supply with a ground, two supplies, two drivers, a bus line with anything else.
  SELECT string_agg(DISTINCT (a.at || ' = ' || a.does || ' joined with ' || b.at || ' = ' || b.does) COLLATE "C", '; ') INTO bad
  FROM (SELECT k.*, public.harness_contact_job(k.does) AS job FROM (SELECT p->>'plug' || ' ' || (p->>'contact') AS at, p->>'does' AS does FROM jsonb_array_elements(w->'pins') p WHERE p->>'does' IS NOT NULL) k) a
  JOIN (SELECT k.*, public.harness_contact_job(k.does) AS job FROM (SELECT p->>'plug' || ' ' || (p->>'contact') AS at, p->>'does' AS does FROM jsonb_array_elements(w->'pins') p WHERE p->>'does' IS NOT NULL) k) b
   ON a.at COLLATE "C" < b.at COLLATE "C" AND a.job <> b.job
  WHERE NOT ((a.job = 'in' AND b.job NOT IN ('zero', 'ground') AND b.job !~ '^(can|eth)') OR (b.job = 'in' AND a.job NOT IN ('zero', 'ground') AND a.job !~ '^(can|eth)')
          OR (a.job IN ('out', 'batt') AND b.job IN ('out', 'batt')));
  IF bad IS NOT NULL THEN RETURN jsonb_build_object('result', 'fail', 'note', 'one net joins what must stay apart: ' || bad); END IF;
  -- The last words of a wire's name say its job; a contact of the engine computer on its net has to do that job.
  SELECT string_agg(k.at || ' = ' || k.does, ', ' ORDER BY k.at COLLATE "C") FILTER (WHERE k.does ~ k.pins), string_agg(k.at || ' = ' || k.does, ', ' ORDER BY k.at COLLATE "C") FILTER (WHERE k.does !~ k.pins)
   INTO ok, bad FROM (
   SELECT p->>'plug' || ' ' || (p->>'contact') AS at, p->>'does' AS does, j.pins
   FROM jsonb_array_elements(w->'pins') p CROSS JOIN LATERAL (
    SELECT v.pins FROM (VALUES (0, '\m0 ?V$|shield drain$', '^(SEN_0V|BAT_NEG)'), (1, '\mground( \d+)?$', '^BAT_NEG'), (2, 'injector \d+ driver$', '^INJ_'), (3, 'coil \d+ trigger$', '^IGN_'), (4, '\m6\.3 ?V$', '^SEN_6V3'), (5, '(^|[^.\d])5 ?V$', '^SEN_5V0'),
      (6, 'knock \d+ signal$', '^KNOCK'), (7, '(crank|cam) signal$|speed sensor$|\(SENT\)$', '^UDIG'), (8, 'throttle motor .$', '^OUT_HB'), (9, 'temp signal$', '^AT'), (10, '(PSI|MAP|track \d) signal$', '^AV'),
      (11, '^CAN high', '^CAN_HI'), (12, '^CAN low', '^CAN_LO'), (13, '^Ethernet (TX|RX)', '^ETH_'), (14, '^ECU 12 ?V supply$', '^BAT_POS')) v(ord, words, pins) WHERE name_ ~* v.words ORDER BY v.ord LIMIT 1) j
   WHERE p->>'plug' LIKE 'M130-%' AND p->>'does' IS NOT NULL) k;
  IF bad IS NOT NULL AND ok IS NULL THEN RETURN jsonb_build_object('result', 'fail', 'note', 'named "' || name_ || '", but it lands on ' || bad); END IF;
  IF open_ IS NOT NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'the maker''s table of contacts is not on file for ' || open_); END IF;
  IF ok IS NOT NULL THEN RETURN jsonb_build_object('result', 'pass', 'note', ok); END IF;
  -- The contact it lands on, else those its net meets.
  SELECT string_agg(q.at, ', ' ORDER BY q.at COLLATE "C") FILTER (WHERE q.here), string_agg(q.at, ', ' ORDER BY q.at COLLATE "C") FILTER (WHERE q.nth <= 3) || CASE WHEN max(q.nth) > 3 THEN ' and ' || max(q.nth) - 3 || ' more' ELSE '' END
   INTO ok, bad FROM (SELECT p->>'plug' || ' ' || (p->>'contact') || ' = ' || (p->>'does') AS at, (p->>'here')::boolean AS here, row_number() OVER (ORDER BY (p->>'plug') COLLATE "C", (p->>'contact') COLLATE "C") AS nth
         FROM jsonb_array_elements(w->'pins') p WHERE p->>'does' IS NOT NULL) q;
  RETURN CASE WHEN coalesce(ok, bad) IS NOT NULL THEN jsonb_build_object('result', 'pass', 'note', coalesce(ok, 'its net meets ' || bad)) END;

 WHEN 'wire_box_output' THEN
  IF jsonb_array_length(w->'outputs') = 0 THEN RETURN NULL; END IF;
  SELECT string_agg(o->>'box' || ' output ' || (o->>'n') || CASE WHEN (o->>'load_a')::numeric > (o->>'limit_a')::numeric THEN ': its load of ' || (o->>'load_a') || ' A is over the limit of ' || (o->>'limit_a') || ' A'
     ELSE ': its limit of ' || (o->>'limit_a') || ' A is over the ' || (o->>'most_a') || ' A it can give' END, '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   FILTER (WHERE (o->>'load_a')::numeric > (o->>'limit_a')::numeric OR (o->>'limit_a')::numeric > (o->>'most_a')::numeric),
   string_agg(o->>'box' || ' output ' || (o->>'n') || CASE WHEN o->>'switched_by' IS NULL THEN ': what switches it is not recorded' WHEN o->>'limit_a' IS NULL THEN ': no limit set' ELSE ': limit ' || (o->>'limit_a') || ' A for now, its load is not known' END, '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   FILTER (WHERE o->>'switched_by' IS NULL OR o->>'limit_a' IS NULL OR o->>'status' IS DISTINCT FROM 'set'),
   string_agg(o->>'box' || ' output ' || (o->>'n') || ', limit ' || (o->>'limit_a') || ' A' || coalesce(' for ' || (o->>'load_a') || ' A', '') || ', switched: ' || btrim(o->>'switched_by'), '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   INTO bad, open_, ok FROM jsonb_array_elements(w->'outputs') o;
  IF (SELECT count(DISTINCT o->>'most_a') FROM jsonb_array_elements(w->'outputs') o) > 1 THEN bad := concat_ws('; ', bad, 'outputs of two kinds joined in parallel, and the maker allows only one kind'); END IF;
  RETURN CASE WHEN bad IS NOT NULL THEN jsonb_build_object('result', 'fail', 'note', bad) WHEN open_ IS NOT NULL THEN jsonb_build_object('result', 'hold', 'note', open_) ELSE jsonb_build_object('result', 'pass', 'note', ok) END;

 WHEN 'wire_protection' THEN
  -- What lets current into the wire: its own fuse, else the outputs it lands on (one lead of two carries half), else what its net hangs on, also through a relay.
  SELECT CASE WHEN bool_and(o->>'limit_a' IS NOT NULL) THEN sum((o->>'limit_a')::numeric / (o->>'leads')::int) END, string_agg(o->>'box' || ' output ' || (o->>'n'), ' and ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   INTO amps, ok FROM jsonb_array_elements(w->'outputs') o WHERE (o->>'here')::boolean;
  IF w->>'fuse_a' IS NOT NULL THEN amps := (w->>'fuse_a')::numeric; ok := coalesce(nullif(btrim(w->>'fuse'), ''), 'its fuse');
  ELSIF w->>'fuse' ~* '^none' THEN RETURN jsonb_build_object('result', 'pass', 'note', w->>'fuse');
  ELSIF ok IS NULL THEN amps := (w#>>'{way_in,amps}')::numeric; ok := (w#>>'{way_in,what}') || coalesce(' through ' || (w#>>'{way_in,relay}'), '');
  END IF;
  IF ok IS NULL THEN RETURN NULL; END IF;
  IF amps IS NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'fed from ' || ok || CASE WHEN (w#>>'{way_in,battery}')::boolean IS TRUE THEN ', and no fuse is recorded for it' ELSE ', and no limit is set there' END); END IF;
  IF w->>'awg' IS NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'its size is not recorded'); END IF;
  IF carries IS NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'no rating on file for ' || size); END IF;
  ok := ok || CASE WHEN ok ~ ' and ' THEN ' let ' ELSE ' lets ' END || round(amps, 1)::float || ' A through; ';
  -- A size the maker does not list carries at least what the next thinner one does, and how much more is not on file.
  IF (w#>>'{carries,awg}')::int <> (w->>'awg')::int THEN
   RETURN jsonb_build_object('result', CASE WHEN amps > carries THEN 'hold' ELSE 'pass' END, 'note', ok || size || CASE WHEN amps > carries THEN ' has no rating on file, ' ELSE ' carries more than ' END || (w#>>'{carries,awg}') || ' AWG' || CASE WHEN amps > carries THEN ' carries ' ELSE ' with its ' END || carries::float || ' A');
  END IF;
  RETURN jsonb_build_object('result', CASE WHEN amps > carries THEN 'fail' ELSE 'pass' END, 'note', ok || size || ' carries ' || carries::float || ' A');

 WHEN 'wire_crossing' THEN
  SELECT string_agg('in at ' || h.c1 || ' and out at ' || h.c2 || ' (' || h.plugs || ')', '; ' ORDER BY h.plugs COLLATE "C") INTO bad
  FROM (SELECT regexp_replace(e->>'plug', '-(CABIN|ENGINE|PASS|PASS-P)$', '') AS hole, min(e->>'contact') AS c1, max(e->>'contact') AS c2, string_agg(e->>'plug', ', ' ORDER BY (e->>'plug') COLLATE "C") AS plugs, count(DISTINCT e->>'plug') AS n
        FROM jsonb_array_elements(w->'ends') e WHERE (e->>'hole')::boolean GROUP BY 1) h WHERE h.n = 2 AND h.c1 IS DISTINCT FROM h.c2;
  IF bad IS NOT NULL THEN RETURN jsonb_build_object('result', 'fail', 'note', 'changes contact inside the plug: ' || bad); END IF;
  SELECT string_agg(DISTINCT (e->>'plug' || ' takes ' || (e->>'takes') || ', the wire is ' || size) COLLATE "C", '; ') INTO bad FROM jsonb_array_elements(w->'ends') e
   WHERE (e->>'hole')::boolean AND e->>'takes' ~ '^\d+-\d+ AWG$' AND (w->>'awg')::int NOT BETWEEN split_part(e->>'takes', '-', 1)::int AND substring(e->>'takes' FROM '-(\d+)')::int;
  IF bad IS NOT NULL THEN RETURN jsonb_build_object('result', 'fail', 'note', bad); END IF;
  SELECT string_agg(DISTINCT ('through ' || (e->>'plug') || CASE WHEN (e->>'uncut')::boolean THEN ', uncut' ELSE coalesce(' ' || (e->>'contact'), '') END) COLLATE "C", '; ') INTO ok FROM jsonb_array_elements(w->'ends') e WHERE (e->>'hole')::boolean;
  -- A piece from one side to the other that touches no hole: the wire has to name one it passes uncut, or run outside.
  SELECT string_agg(DISTINCT CASE WHEN s->>'za' = s->>'zb' THEN (s->>'a') || ' to ' || (s->>'b') || ', which the loom joins only through a hole or a sleeve'
                                  ELSE (s->>'a') || ' (' || (s->>'za') || ') to ' || (s->>'b') || ' (' || (s->>'zb') || ')' END COLLATE "C", '; ') INTO bad
  FROM jsonb_array_elements(w->'steps') s WHERE NOT (s->>'hole')::boolean AND ((s->>'za' = 'engine') <> (s->>'zb' = 'engine') OR (s->>'za' = 'chassis') <> (s->>'zb' = 'chassis') OR (s->>'za' = s->>'zb' AND s->>'pa' <> s->>'pb'))
   AND s->>'za' IS NOT NULL AND s->>'zb' IS NOT NULL;
  IF bad IS NOT NULL AND ok IS NULL AND w->>'run' ~* 'frame rail|underfloor' THEN RETURN jsonb_build_object('result', 'pass', 'note', 'outside the cab: ' || (w->>'run')); END IF;
  IF bad IS NOT NULL AND ok IS NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'the way through is not recorded: ' || bad); END IF;
  RETURN CASE WHEN ok IS NOT NULL THEN jsonb_build_object('result', 'pass', 'note', ok) END;
 ELSE RETURN jsonb_build_object('result', 'hold', 'note', 'no such rule');
 END CASE;
END $function$;
CREATE OR REPLACE FUNCTION public.harness_contact_job(p_does text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $function$
 SELECT CASE WHEN p_does ~ '^SEN_0V' THEN 'zero' WHEN p_does ~ '^(BAT_NEG|VBATT_NEG|Batt[–-]|GND)' THEN 'ground' WHEN p_does ~ '^SEN_(5V0|6V3)' THEN p_does
  WHEN p_does ~ '^(BAT_POS|VBATT_POS|Batt\+|BAT_BAK)' THEN 'batt' WHEN p_does ~ '^(OUT[0-9]|Output )' THEN 'out' WHEN p_does ~ '^(AV|AT|UDIG|KNOCK|DIG|Digital)' THEN 'in'
  WHEN p_does ~* '^CAN[_ ]HI' THEN 'can high' WHEN p_does ~* '^CAN[_ ]LO' THEN 'can low' WHEN p_does ~ '^ETH' THEN 'eth ' || p_does ELSE p_does END
$function$;
COMMENT ON FUNCTION public.harness_wire_check(text,jsonb) IS 'The wire rules of harness_model_rules (wire_both_ends, wire_pin_job, wire_box_output, wire_protection, wire_crossing) for one object of harness_wire_facts: result and note, or NULL when the rule does not apply.';
COMMENT ON FUNCTION public.harness_contact_job(text) IS 'What a contact does, from the maker''s name for it: ground, sensor zero, supply, output, input, one side of a bus. Contacts of different jobs may not meet on one net, except as harness_wire_check allows.';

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
wires AS MATERIALIZED (SELECT x FROM jsonb_array_elements(CASE WHEN p_input ? 'wire_rows' THEN public.harness_wire_facts(p_input) ELSE '[]'::jsonb END) a(x)),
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
   ELSE 'hold' END AS result,NULL::text AS note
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
   ELSE 'hold' END,NULL
 FROM t CROSS JOIN rules r WHERE r.x->>'subject_kind'='termination'
 UNION ALL
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,NULL::uuid,(c.x->>'id')::uuid,
  CASE WHEN r.x->>'rule_key'='circuit_segments' AND EXISTS(SELECT FROM s WHERE s.x->>'circuit_id'=c.x->>'id')
   AND NOT EXISTS(SELECT FROM jsonb_array_elements(coalesce(g->'unsegmented_end_records','[]'::jsonb)) u(x)
    WHERE u.x->>'circuit_id'=c.x->>'id') THEN 'pass' ELSE 'hold' END,NULL
 FROM model CROSS JOIN LATERAL jsonb_array_elements(g->'circuits') c(x) CROSS JOIN rules r WHERE r.x->>'subject_kind'='circuit'
  AND r.x->>'implementation' IS DISTINCT FROM 'harness_wire_check(text,jsonb)'
 UNION ALL
 -- The wire rules say in words what they found, and say nothing about a wire they do not apply to.
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,NULL::uuid,(w.x->>'circuit_id')::uuid,k.c->>'result',k.c->>'note'
 FROM wires w CROSS JOIN rules r CROSS JOIN LATERAL (SELECT public.harness_wire_check(r.x->>'rule_key',w.x) AS c OFFSET 0) k
 WHERE r.x->>'implementation'='harness_wire_check(text,jsonb)' AND k.c IS NOT NULL
 UNION ALL
 SELECT r.x->>'rule_key',r.x->>'version',NULL::uuid,NULL::uuid,NULL::uuid,'hold',NULL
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
 SELECT public.harness_model_components(p_input,coalesce((SELECT jsonb_agg(to_jsonb(k)-'note') FROM checks k WHERE k.note IS NULL),'[]'::jsonb)) AS result)
SELECT jsonb_build_object(
 'nodes',coalesce((SELECT jsonb_agg(to_jsonb(n) ORDER BY n.id) FROM nodes n),'[]'::jsonb),
 'segment_ends',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.segment_id,a.side) FROM attachments a),'[]'::jsonb),
 'checks',coalesce((SELECT jsonb_agg(to_jsonb(c)-'note'||CASE WHEN c.note IS NOT NULL THEN jsonb_build_object('note',c.note) WHEN c.segment_id IS NULL THEN '{}'::jsonb ELSE coalesce((SELECT public.harness_model_segment_check(c.rule_key,s.x)-'result' FROM s WHERE s.x->>'id'=c.segment_id::text),'{}'::jsonb) END ORDER BY c.rule_key,c.segment_id,c.termination_id,c.circuit_id) FROM checks c),'[]'::jsonb)||(SELECT result->'checks' FROM components),
 'component_role_coverage',(SELECT result->'coverage' FROM components),
 'component_requirements',(SELECT result->'requirements' FROM components),
 'component_contributors',(SELECT result->'contributors' FROM components),
 'wire_requirements',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.segment_id) FROM requirements r),'[]'::jsonb))
  ) AS _sub(_val);
  RETURN _res;
END;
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
   INSERT INTO public.harness_model_checks(evaluation_id,rule_key,rule_version,segment_id,termination_id,circuit_id,component_requirement_id,result,input_binding_count,note)
    SELECT evaluation,x.rule_key,x.rule_version,x.segment_id,x.termination_id,x.circuit_id,x.component_requirement_id,x.result,jsonb_array_length(x.input_bindings),x.note
    FROM jsonb_to_recordset(result->'checks') x(rule_key text,rule_version text,segment_id uuid,termination_id uuid,circuit_id uuid,component_requirement_id uuid,result text,input_bindings jsonb,note text);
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
  'harness_wire_facts(jsonb)',pg_get_functiondef('public.harness_wire_facts(jsonb)'::regprocedure),
  'harness_wire_check(text,jsonb)',pg_get_functiondef('public.harness_wire_check(text,jsonb)'::regprocedure),
  'harness_contact_job(text)',pg_get_functiondef('public.harness_contact_job(text)'::regprocedure),
  'harness_wire_ratings()',pg_get_functiondef('public.harness_wire_ratings()'::regprocedure),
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
 ELSIF TG_TABLE_NAME='pdm_channels' THEN
  SELECT array_agg(DISTINCT u.vehicle_id) INTO ids FROM public.pdm_units u
   WHERE u.id IN ((a->>'pdm_unit_id')::uuid,(b->>'pdm_unit_id')::uuid);
 ELSIF TG_TABLE_NAME='device_pin_maps' AND coalesce(a->>'device_family','') NOT IN ('ecu','pdm') AND coalesce(b->>'device_family','') NOT IN ('ecu','pdm') THEN
  -- The wire rules read the tables of engine computers and power boxes only.
  RETURN NULL;
 ELSIF TG_TABLE_NAME IN ('harness_model_rules','device_pin_maps','connector_cavity_layouts','document_pages') THEN
  SELECT array_agg(s.vehicle_id) INTO ids FROM public.harness_model_state s;
 ELSE
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 END IF;
 PERFORM public.harness_model_signal(ids,TG_TABLE_NAME||':'||lower(TG_OP));
 RETURN NULL;
END $function$;

CREATE TRIGGER harness_model_harness_topology_nodes_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_topology_nodes FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_vehicle_harness_landmarks_changed AFTER INSERT OR DELETE OR UPDATE ON public.vehicle_harness_landmarks FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_pdm_units_changed AFTER INSERT OR DELETE OR UPDATE ON public.pdm_units FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_pdm_channels_changed AFTER INSERT OR DELETE OR UPDATE ON public.pdm_channels FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_device_pin_maps_changed AFTER INSERT OR DELETE OR UPDATE ON public.device_pin_maps FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_connector_cavity_layouts_changed AFTER INSERT OR DELETE OR UPDATE ON public.connector_cavity_layouts FOR EACH ROW EXECUTE FUNCTION public.harness_model_source_changed();
CREATE TRIGGER harness_model_document_pages_changed AFTER DELETE OR UPDATE OF extracted_text ON public.document_pages FOR EACH ROW WHEN (OLD.id = '5b962e61-ab64-44d3-855c-bd77c05997e9') EXECUTE FUNCTION public.harness_model_source_changed();

INSERT INTO public.harness_model_rules(rule_key,version,subject_kind,display_name,attention_order,description,attention_action,implementation,citation) VALUES
 ('wire_both_ends','1','circuit','Both ends',11,
  'The wire names a plug at each end, a wire end is recorded at both, and the contact is known there. A shield tied to ground at one end only passes. A contact that is not known, one contact named for two nets, or a wire not laid out in pieces leaves it open. Measured length, crimp and the physical contact are not established.',
  'Record the plug, the wire end or the contact the note names.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check wire_both_ends version 1 is defined in its INSERT'),
 ('wire_pin_job','1','circuit','Pin fits',12,
  'The contact of the engine computer or a power box the wire lands on is in the maker''s own pin table, and its job fits the wire''s name and what else is on its net: no supply joined with a ground, no two supplies, no two drivers, no bus line with anything else. A box whose table is not on file leaves it open. A wire whose net meets no such contact gets no verdict.',
  'Correct the contact, or file the maker''s pin table the note asks for.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check wire_pin_job version 1 is defined in its INSERT; the contacts are the rows of device_pin_maps, each with the maker''s document'),
 ('wire_box_output','1','circuit','Box output',13,
  'Each power box output behind the wire has a set limit that covers its recorded load and stays within what the output gives, says what switches it, and outputs joined in parallel are of one kind. A load or a limit that is not settled leaves it open. Measured running and starting current are not established.',
  'Settle the load, the limit and what switches the output, or move the wire to an output that can give it.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check wire_box_output version 1 is defined in its INSERT; MoTeC PDM User Manual PN63029, October 2021, pages 6 and 25'),
 ('wire_protection','1','circuit','Protected',14,
  'What lets current into the wire lets through no more than the maker of the power boxes rates its gauge for: the wire''s own fuse, else the box outputs it lands on, else the feed of its net, also through a relay. The rating is the maker''s M22759/16 table at 100 °C when an end is in the engine bay or its place is not recorded, else at 80 °C; the maker calls it an indication only. A gauge the table leaves out counts with the next thinner one and never fails. Returns and wires behind a load get no verdict. Voltage drop, bundling and ageing are not established.',
  'Lower the limit or the fuse, split the feed, take a thicker wire, or record the fuse the note asks for.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check wire_protection version 1 is defined in its INSERT; MoTeC PDM User Manual PN63029, October 2021, page 25 (the wire must carry the current set as the limit) and page 48 (table M22759/16, document_pages 5b962e61-ab64-44d3-855c-bd77c05997e9)'),
 ('wire_crossing','1','circuit','Way through',15,
  'Where a wire goes from the engine bay into the cab, or from one body zone to the next, it names the plug, hole or grommet it takes; it keeps its contact on both halves of a plug, and its gauge fits the contacts there. A run recorded outside along the frame passes. A way that is not recorded leaves it open. The real route and the free space are not established.',
  'Record the hole the wire takes, or correct the contact or the gauge at the one it names.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check wire_crossing version 1 is defined in its INSERT');
UPDATE public.harness_model_rules SET is_current=false,superseded_at=clock_timestamp() WHERE rule_key='engineering_coverage' AND version='1' AND is_current;
INSERT INTO public.harness_model_rules(rule_key,version,subject_kind,display_name,attention_order,description,attention_action,implementation,citation) VALUES
 ('engineering_coverage','2','vehicle','Electrical and construction qualification incomplete',120,
  'This evaluation covers structure, and for each wire its ends, the job of its contacts, the box output behind it, its protection and its way through. Voltage drop, measured length, geometry, construction and procurement release still require their own input-bound rules.',
  'Complete the voltage drop, length, route and contact-fit checks before final cutting or assembly; reconcile stock and supplier packs before ordering.',
  'public.harness_model_compute(jsonb)'::regprocedure,
  'supabase/migrations/20261231200000_harness_wire_checks.sql: harness check engineering_coverage version 2 is defined in its INSERT');

-- What the wiring page shows on each wire: the verdicts of the newest evaluation, in the rules' own words, and whether anything has changed since.
CREATE OR REPLACE FUNCTION public.harness_wire_checks(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO 'public' AS $function$
 WITH rule AS (SELECT r.rule_key, r.version, r.display_name, r.description, r.attention_action, r.attention_order FROM public.harness_model_rules r
   WHERE r.is_current AND r.implementation = 'public.harness_wire_check(text,jsonb)'::regprocedure)
 SELECT jsonb_build_object(
  'state', CASE WHEN e.id IS NULL THEN 'none' WHEN s.last_error_code IS NOT NULL THEN 'error'
    WHEN s.source_epoch IS DISTINCT FROM s.folded_epoch OR e.logic_key IS DISTINCT FROM public.harness_model_logic_key() THEN 'pending' ELSE 'current' END,
  'checked_at', CASE WHEN e.id IS NOT NULL THEN s.checked_at END,
  'rules', coalesce((SELECT jsonb_agg(jsonb_build_object('key', r.rule_key, 'name', r.display_name, 'says', r.description, 'to_do', r.attention_action) ORDER BY r.attention_order, r.rule_key) FROM rule r), '[]'::jsonb),
  'wires', coalesce((SELECT jsonb_object_agg(w.circuit_id, w.said) FROM (
     SELECT k.circuit_id, jsonb_object_agg(k.rule_key, jsonb_build_array(k.result, k.note)) AS said
     FROM public.harness_model_checks k JOIN rule r ON r.rule_key = k.rule_key AND r.version = k.rule_version
     WHERE k.evaluation_id = e.id AND k.circuit_id IS NOT NULL GROUP BY k.circuit_id) w), '{}'::jsonb))
 FROM (SELECT 1) one LEFT JOIN public.harness_model_state s ON s.vehicle_id = p_vehicle_id LEFT JOIN public.harness_model_evaluations e ON e.id = s.latest_evaluation_id
$function$;
COMMENT ON FUNCTION public.harness_wire_checks(uuid) IS 'The wire rules'' verdicts of a car''s newest harness evaluation: state (current, pending, error, none), checked_at, the rules in order, and per wire id the result and note of each rule. Runs with the reader''s own rights.';

COMMENT ON COLUMN public.vehicle_custom_circuits.checks IS 'Retired on 31 December 2026: rule results a script of the wiring registry wrote by hand. The verdicts are rows of harness_model_checks now, read with harness_wire_checks.';

REVOKE ALL ON FUNCTION public.harness_wire_ratings(), public.harness_wire_facts(jsonb), public.harness_wire_check(text,jsonb), public.harness_contact_job(text), public.harness_wire_checks(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.harness_wire_ratings(), public.harness_wire_checks(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.harness_wire_facts(jsonb), public.harness_wire_check(text,jsonb), public.harness_contact_job(text) TO service_role;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES (
  'harness-wires-against-a-rule',
  'No wire of a recorded harness goes against one of its rules',
  $sql$SELECT count(DISTINCT k.circuit_id) FILTER (WHERE k.result = 'fail') AS left_n, count(DISTINCT k.circuit_id) AS of_n
        FROM public.harness_model_state s JOIN public.harness_model_checks k ON k.evaluation_id = s.latest_evaluation_id
        JOIN public.harness_model_rules r ON r.rule_key = k.rule_key AND r.version = k.rule_version AND r.is_current AND r.implementation = 'public.harness_wire_check(text,jsonb)'::regprocedure$sql$,
  'supabase/migrations/20261231200000_harness_wire_checks.sql')
ON CONFLICT (key) DO NOTHING;
COMMIT;
