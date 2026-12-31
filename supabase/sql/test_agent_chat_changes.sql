-- Disposable synthetic contract; never production. The car, the chats and every row are invented (fixtures/harness_small_car.sql).
-- agent_chat_changes (20261231143500): a chat's list of changes lands as proposals, is rehearsed, entered as one step with every row naming the chat, and taken
-- back as one step. What cannot be entered whole is not entered at all, and says why.
\set ON_ERROR_STOP on
\ir fixtures/harness_live_20261231.sql
\ir fixtures/harness_small_car.sql
\ir ../migrations/20261231083000_agent_chats_on_cars.sql
\ir ../migrations/20261231143000_harness_boxes_by_unit.sql
\ir ../migrations/20261231143500_agent_chat_changes.sql
\ir ../migrations/20261231173000_harness_model_marks_once.sql
\ir ../migrations/20261231173100_harness_stands_past_evaluations.sql

-- The helpers of this contract. -----------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.l(p_table text, p_act text, p_code text, p_row uuid DEFAULT NULL, p_field text DEFAULT NULL, p_was jsonb DEFAULT NULL, p_becomes jsonb DEFAULT NULL, p_more jsonb DEFAULT '{}') RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$ SELECT jsonb_build_object('piece', 'sheet 2', 'table', p_table, 'act', p_act, 'code', p_code, 'row', p_row, 'field', p_field, 'was', p_was, 'becomes', p_becomes,
                                                       'source', 'sheet 2', 'why', 'a test') || p_more $$;
CREATE FUNCTION public.new_end(p_wire text, p_plug text, p_side text, p_cavity text, p_contact text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT l('wire_termination_specs', 'add', p_wire || ' @ ' || p_plug, p_becomes => jsonb_build_object('circuit_id', p_wire, 'endpoint_id', p_plug, 'wire_code', p_wire, 'endpoint_side', p_side,
           'cavity', p_cavity, 'connector_family', 'gt150', 'terminal_contact_pn', p_contact, 'terminal_contact_catalog_id', p_contact)) $$;
CREATE FUNCTION public.new_wire(p_code text, p_from text, p_from_cavity text, p_to text, p_to_cavity text, p_awg int, p_from_component text DEFAULT 'a box') RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT l('vehicle_custom_circuits', 'add', p_code, p_becomes => jsonb_build_object('circuit_code', p_code, 'circuit_name', p_code, 'system_category', 'test', 'wire_gauge_awg', p_awg, 'wire_color', 'red',
           'from_component', p_from_component, 'to_component', p_to, 'from_endpoint_id', p_from, 'from_cavity', p_from_cavity, 'to_endpoint_id', p_to, 'to_cavity', p_to_cavity, 'design_status', 'decided')) $$;
-- The list of the invented chat: a second box feeds a new lamp, the fan moves to another place on another plug, the pump gets thicker wire and another plug, the radio goes.
CREATE FUNCTION public.the_list() RETURNS jsonb LANGUAGE sql STABLE AS $f$ SELECT jsonb_build_array(
  l('catalog_parts', 'add', 'T-12', p_becomes => '{"part_number": "T-12", "name": "Contact, 10 to 12 AWG", "manufacturer": "Maker A"}'),
  l('catalog_parts', 'add', 'RELAY-1', p_becomes => '{"part_number": "RELAY-1", "name": "Relay, its maker not known"}'),
  l('catalog_parts', 'add', 'T-14', p_becomes => '{"part_number": "T-14", "name": "Contact, said once more", "manufacturer": "Maker A"}'),
  l('device_pin_maps', 'add', 'PDM32 D-B', p_becomes => '{"device_family": "pdm", "device_model": "PDM32", "connector_name": "Connector_D", "connector_type": "round", "pin_count": 8, "pin_number": "D-B", "pin_function": "Output 3"}'),
  l('device_pin_maps', 'add', 'PDM32 D-b', p_becomes => '{"device_family": "pdm", "device_model": "PDM32", "connector_name": "Connector_D", "connector_type": "round", "pin_count": 8, "pin_number": "D-b", "pin_function": "Battery -"}'),
  l('pdm_units', 'add', 'Box 2', p_becomes => '{"unit_name": "Box 2", "model": "MoTeC PDM32", "channel_count": 32}'),
  l('pdm_channels', 'add', 'Box 2, output 3', p_becomes => '{"pdm_unit_id": "Box 2", "channel_number": 3, "channel_group_name": "OUT3", "fuse_rating_amps": 30}'),
  l('pdm_channels', 'add', 'Box 1, output 5', p_becomes => '{"pdm_unit_id": "Box 1", "channel_number": 5, "channel_group_name": "OUT5", "fuse_rating_amps": 20}'),
  l('pdm_channels', 'set', 'Box 1, output 1', k('out 1'), 'load_a', NULL, '12')) || jsonb_build_array(
  l('harness_topology_nodes', 'set', 'PUMP-POINT', NULL, 'pos_x_m', '2.0', '2.1'),
  l('harness_topology_nodes', 'add', 'LAMP-POINT', p_becomes => '{"node_code": "LAMP-POINT", "kind": "device", "pos_x_m": 1.5, "pos_y_m": 0.5, "pos_z_m": 0, "source": "sheet 2", "method": "drawn", "observed_at": "2026-02-01", "trust": "T3"}'),
  l('harness_topology_nodes', 'add', 'FAN-NEW', p_becomes => '{"node_code": "FAN-NEW", "kind": "device", "pos_x_m": -1.2, "pos_y_m": 0, "pos_z_m": 0, "source": "sheet 2", "method": "drawn", "observed_at": "2026-02-01", "trust": "T3"}'),
  l('harness_topology_nodes', 'retire', 'FAN-POINT', NULL, NULL, NULL, '"FAN-NEW"'),
  l('vehicle_harness_landmarks', 'add', 'B6', p_becomes => '{"landmark_code": "B6", "distance_in": 30, "method": "sheet 2", "from_node_id": "REAR", "to_node_id": "LAMP-POINT"}'),
  l('vehicle_harness_landmarks', 'add', 'B7', p_becomes => '{"landmark_code": "B7", "distance_in": 50, "method": "sheet 2", "from_node_id": "CAB", "to_node_id": "FAN-NEW"}'),
  l('vehicle_harness_landmarks', 'retire', 'B3'),
  l('vehicle_harness_landmarks', 'set', 'B4', NULL, 'distance_in', '12', '14')) || jsonb_build_array(
  l('vehicle_build_manifest', 'set', 'Fuel pump', k('parts row pump'), 'part_number', NULL, '"PUMP-A"'),
  l('vehicle_build_manifest', 'set', 'Fuel pump', k('parts row pump'), 'purchased', 'false', 'true', jsonb_build_object('witness', k('paper'))),
  l('vehicle_build_manifest', 'set', 'Fan', k('parts row fan'), 'status', '"identified"', '"installed"'),
  l('vehicle_build_manifest', 'add', 'Lamp', p_becomes => '{"device_name": "Lamp", "device_category": "lighting", "status": "identified", "evidence_level": "assumed"}')) || jsonb_build_array(
  l('harness_endpoints', 'set', 'PUMP', k('plug PUMP'), 'part_number', '"PLUG-2"', '"PLUG-7"'),
  l('harness_endpoints', 'set', 'SENSOR', k('plug SENSOR'), 'part_number', '"PLUG-1"', '"PLUG-3"'),
  l('harness_endpoints', 'add', 'PDM32-D', p_becomes => '{"code": "PDM32-D", "name": "Box 2, round plug", "endpoint_type": "power_distribution", "family": "gt150", "design_status": "decided", "topology_node_id": "REAR"}'),
  l('harness_endpoints', 'add', 'LAMP', p_becomes => '{"code": "LAMP", "name": "Lamp", "endpoint_type": "actuator", "family": "gt150", "design_status": "decided", "topology_node_id": "LAMP-POINT", "mates_with_endpoint_id": "PDM32-D"}'),
  l('harness_endpoints', 'add', 'FAN-B', p_becomes => '{"code": "FAN-B", "name": "Fan", "endpoint_type": "actuator", "family": "gt150", "design_status": "decided", "part_number": "PLUG-2", "topology_node_id": "FAN-NEW"}'),
  l('harness_endpoints', 'retire', 'FAN', k('plug FAN'), NULL, NULL, '"FAN-B"')) || jsonb_build_array(
  l('vehicle_custom_circuits', 'set', 'W1', k('wire W1'), 'wire_gauge_awg', '14', '12'),
  l('vehicle_custom_circuits', 'set', 'W3', k('wire W3'), 'to_endpoint_id', '"FAN"', '"FAN-B"'),
  l('vehicle_custom_circuits', 'retire', 'W4', k('wire W4'), NULL, NULL, '"W8"'),
  l('vehicle_custom_circuits', 'retire', 'RADIO', k('wire RADIO')),
  new_wire('W6', 'PDM32-D', 'B', 'LAMP', '1', 14, 'PDM32:OUT3'), new_wire('W7', 'PDM32-D', 'b', 'GND-STUD', '1/4', 14), new_wire('W8', 'FAN-B', '2', 'GND-STUD', '1/4', 16), new_wire('W9', 'LAMP', '2', 'GND-STUD', '1/4', 14)) || jsonb_build_array(
  l('wire_termination_specs', 'set', 'W1 @ PUMP', k('end W1 PUMP'), 'terminal_contact_pn', '"T-14"', '"T-12"'),
  l('wire_termination_specs', 'set', 'W1 @ PUMP', k('end W1 PUMP'), 'terminal_contact_catalog_id', '"T-14"', '"T-12"'),
  l('wire_termination_specs', 'set', 'W1 @ PUMP', k('end W1 PUMP'), 'crimp_tool_pn', '"TOOL-1, die 5"', '"TOOL-1, die 7"'),
  l('wire_termination_specs', 'set', 'W1 @ PUMP', k('end W1 PUMP'), 'crimp_tool_catalog_id', '"TOOL-1"', '"TOOL-1"'),
  l('wire_termination_specs', 'set', 'W1 @ PDM30-A', k('end W1 PDM30-A'), 'terminal_contact_pn', '"T-14"', '"T-12"'),
  l('wire_termination_specs', 'set', 'W3 @ FAN', k('end W3 FAN'), 'endpoint_id', '"FAN"', '"FAN-B"'),
  l('wire_termination_specs', 'retire', 'W4 @ FAN', k('end W4 FAN')), l('wire_termination_specs', 'retire', 'W4 @ GND-STUD', k('end W4 GND-STUD')),
  new_end('W6', 'PDM32-D', 'source', 'B', 'T-14'), new_end('W6', 'LAMP', 'device', '1', 'T-14'), new_end('W7', 'PDM32-D', 'source', 'b', 'T-14'), new_end('W7', 'GND-STUD', 'device', '1/4', 'RING-1'),
  new_end('W8', 'FAN-B', 'source', '2', 'T-14'), new_end('W8', 'GND-STUD', 'device', '1/4', 'RING-1'), new_end('W9', 'LAMP', 'source', '2', 'T-14'), new_end('W9', 'GND-STUD', 'device', '1/4', 'RING-1')) || jsonb_build_array(
  l('harness_splices', 'set', 'splices', NULL, 'list', NULL, '[{"at": "GND-STUD 1/4", "splice": "JOINT-1", "type": "stub", "wires": ["W2", "W8"]}, {"at": "LAMP 2", "splice": "JOINT-1", "type": "stub", "wires": ["W7", "W9"]}]'),
  l('wiring_decisions', 'set', 'fan-side', NULL, 'chosen', '""', '"the passenger side"'), l('wiring_decisions', 'set', 'fan-side', NULL, 'work_status', '"open"', '"decided"'),
  l('wiring_decisions', 'add', 'pump-size-2', p_becomes => '{"slug": "pump-size-2", "subject": "Size of the pump wires", "chosen": "12 AWG", "status": "decided", "receipt_path": "none", "decision_kind": "part_choice", "work_status": "decided", "source": "sheet 2"}'),
  l('wiring_decisions', 'retire', 'pump-size', NULL, NULL, NULL, '"pump-size-2"'),
  l('wiring_design_issues', 'add', 'the fan plug', p_becomes => '{"severity": "warning", "category": "connector", "device_name": "Fan", "description": "The plug hangs low."}')) $f$;

-- Every table of the test database as it is, ids and clocks included: a rehearsal leaves it alone.
CREATE FUNCTION public.all_rows() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r record; h text; o jsonb := '{}';
BEGIN
  FOR r IN SELECT c.relname FROM pg_class c WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace ORDER BY 1 LOOP
    EXECUTE format('SELECT md5(coalesce(string_agg(t::text, ''|'' ORDER BY t::text COLLATE "C"), '''')) FROM public.%I t', r.relname) INTO h;
    o := o || jsonb_build_object(r.relname, h);
  END LOOP;
  RETURN o;
END $$;
-- The live harness by its names, without ids and clocks of the machine: what taking back has to bring back.
CREATE FUNCTION public.by_name() RETURNS TABLE (tab text, code text, doc jsonb) LANGUAGE sql STABLE AS $$
  WITH e AS (SELECT p.id, p.code FROM harness_endpoints p), n AS (SELECT t.id, t.node_code FROM harness_topology_nodes t), w AS (SELECT c.id, c.circuit_code FROM vehicle_custom_circuits c)
  SELECT 'plug', x.code, to_jsonb(x) - '{id,created_at,updated_at,topology_node_id,mates_with_endpoint_id}'::text[] || jsonb_build_object('at', (SELECT node_code FROM n WHERE n.id = x.topology_node_id), 'mates', (SELECT e.code FROM e WHERE e.id = x.mates_with_endpoint_id))
    FROM harness_endpoints x WHERE NOT x.is_superseded AND x.design_id = k('design')
  UNION ALL SELECT 'wire', x.circuit_code, to_jsonb(x) - '{id,created_at,updated_at,from_endpoint_id,to_endpoint_id}'::text[] || jsonb_build_object('from', (SELECT e.code FROM e WHERE e.id = x.from_endpoint_id), 'to', (SELECT e.code FROM e WHERE e.id = x.to_endpoint_id))
    FROM vehicle_custom_circuits x WHERE NOT x.is_superseded AND x.overlay_id = k('overlay')
  UNION ALL SELECT 'end', (SELECT circuit_code FROM w WHERE w.id = x.circuit_id) || ' @ ' || (SELECT e.code FROM e WHERE e.id = x.endpoint_id), to_jsonb(x) - '{id,created_at,updated_at,circuit_id,endpoint_id}'::text[]
    FROM wire_termination_specs x WHERE NOT x.is_superseded AND x.vehicle_id = k('car')
  UNION ALL SELECT 'point', x.node_code, to_jsonb(x) - '{updated_at}'::text[] FROM harness_topology_nodes x WHERE NOT x.is_superseded
  UNION ALL SELECT 'branch', x.landmark_code, to_jsonb(x) - '{updated_at}'::text[] FROM vehicle_harness_landmarks x WHERE NOT x.is_superseded
  UNION ALL SELECT 'decision', x.slug, to_jsonb(x) - '{updated_at}'::text[] FROM wiring_decisions x WHERE NOT x.is_superseded
  UNION ALL SELECT 'box', x.unit_name, to_jsonb(x) - '{updated_at}'::text[] FROM pdm_units x WHERE x.vehicle_id = k('car')
  UNION ALL SELECT 'output', x.channel_group_name, to_jsonb(x) - '{updated_at}'::text[] FROM pdm_channels x JOIN pdm_units u ON u.id = x.pdm_unit_id WHERE u.vehicle_id = k('car')
  UNION ALL SELECT 'parts row', x.device_name, to_jsonb(x) - '{updated_at}'::text[] FROM vehicle_build_manifest x WHERE x.vehicle_id = k('car')
  UNION ALL SELECT 'piece', (SELECT circuit_code FROM w WHERE w.id = s.vehicle_custom_circuit_id), jsonb_build_object('gauge', s.gauge_awg, 'colour', s.colour, 'status', s.design_status, 'note', s.design_note, 'ft', s.planned_length_ft,
      'net', (SELECT net_code FROM harness_nets h WHERE h.id = s.net_id), 'protected by', (SELECT protection_pdm_channel_id FROM harness_nets h WHERE h.id = s.net_id),
      'route', (SELECT string_agg(l.landmark_code, '>' ORDER BY r.seq) FROM harness_routings r JOIN vehicle_harness_landmarks l ON l.id = r.landmark_id WHERE r.segment_id = s.id AND NOT r.is_superseded),
      'options', (SELECT string_agg(d.slug, ',' ORDER BY d.slug) FROM wiring_decision_links q JOIN wiring_decisions d ON d.id = q.decision_id WHERE q.segment_id = s.id))
    FROM harness_segments s WHERE NOT s.is_superseded AND s.vehicle_id = k('car')
  UNION ALL SELECT 'splices', '', harness_splice_list(k('car')) $$;
CREATE FUNCTION public.is_as(p_table text) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE n int; first_ text;
BEGIN
  EXECUTE format('SELECT count(*), min(x.tab || '' '' || x.code || '': '' || left(x.doc::text, 900)) FROM ((SELECT * FROM by_name() EXCEPT SELECT * FROM %1$I) UNION ALL (SELECT * FROM %1$I EXCEPT SELECT * FROM by_name())) x', p_table) INTO n, first_;
  IF n > 0 THEN RAISE NOTICE '% rows differ, for example %', n, first_; END IF;
  RETURN n = 0;
END $$;
CREATE FUNCTION public.land(p_lines jsonb, p_chat text DEFAULT 'chat') RETURNS jsonb LANGUAGE sql AS $$ SELECT chat_changes_land(k(p_chat), k('car'), p_lines) $$;
CREATE FUNCTION public.enter(p_rehearse boolean, p_chat text DEFAULT 'chat') RETURNS jsonb LANGUAGE sql AS $$ SELECT chat_changes_enter(k(p_chat), k('car'), p_rehearse) $$;
CREATE FUNCTION public.back(p_rehearse boolean, p_chat text DEFAULT 'chat') RETURNS jsonb LANGUAGE sql AS $$ SELECT chat_changes_take_back(k(p_chat), k('car'), p_rehearse) $$;
CREATE FUNCTION public.in_the_way(p jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT string_agg(coalesce(v->>'why', v #>> '{}'), '; ' ORDER BY v) FROM jsonb_array_elements(p->'stands_in_the_way') v $$;

-- 0. The harness as it stands, and the people around it. ----------------------------------------------------------------------------------
INSERT INTO agent_chats (id, user_id, agent, door, external_id, title, started_at, last_at) VALUES
  (k('chat'), k('person'), 'claude', 'claude-code', 'one', 'The lamp and the fan', now(), now()), (k('later chat'), k('person'), 'chatgpt', 'codex', 'two', 'Something later', now(), now()),
  (k('chat that names it'), k('person'), 'claude', 'claude-code', 'three', 'Another car', now(), now()), (k('strange chat'), k('stranger'), 'claude', 'claude-code', 'four', 'Not their car', now(), now()),
  (k('chat about another car'), k('person'), 'claude', 'claude-code', 'five', 'Something else', now(), now());
INSERT INTO agent_chat_cars (chat_id, vehicle_id, basis, about, first_at, last_at) VALUES (k('chat'), k('car'), 'wrote', true, now(), now()), (k('later chat'), k('car'), 'wrote', true, now(), now()),
  (k('chat that names it'), k('car'), 'named', false, now(), now()), (k('strange chat'), k('car'), 'wrote', true, now(), now()), (k('chat about another car'), k('other car'), 'wrote', true, now(), now());
INSERT INTO vehicle_documents VALUES (k('paper'), k('car')), (k('paper of another car'), k('other car'));
UPDATE vehicle_custom_circuits SET checks = '{"R8": "ok"}', checks_version = 'v1', checked_at = '2026-01-02' WHERE circuit_code IN ('W1', 'W2');
SELECT harness_refold(k('car'), '[{"at": "GND-STUD 1/4", "splice": "JOINT-1", "type": "stub", "wires": ["W2", "W4"]}]', 'sheet 1');
SELECT harness_refold(k('car'));
UPDATE harness_segments s SET design_status = 'contradicted', design_note = 'conflicts with a decision on SENSOR' FROM vehicle_custom_circuits c WHERE c.id = s.vehicle_custom_circuit_id AND c.circuit_code = 'W5' AND NOT s.is_superseded;
SELECT assert((_harness_stands(k('car'))->'board'->'nets with protection'->>0)::int = 2 AND _harness_worse('{}', _harness_stands(k('car'))) IS NULL, 'the invented harness stands');
CREATE TABLE pg_temp.start_ AS SELECT * FROM by_name();

-- 1. The rule rows name what is there. ----------------------------------------------------------------------------------------------------
SELECT assert(NOT EXISTS (
  SELECT 1 FROM agent_chat_change_targets t CROSS JOIN LATERAL (
    SELECT unnest(t.may_set) UNION SELECT t.code_column UNION SELECT unnest(t.one_of) UNION SELECT jsonb_object_keys(t.refs) UNION SELECT jsonb_array_elements_text(z.value) FROM jsonb_each(t.clears) z
    UNION SELECT CASE WHEN t.history THEN 'is_superseded' END UNION SELECT CASE WHEN t.history THEN 'superseded_by' END UNION SELECT CASE WHEN t.way IN ('in_place', 'copy', 'insert') THEN 'chat_id' END
    UNION SELECT CASE WHEN t.way <> 'library' THEN t.car_column END) c(col)
  WHERE c.col IS NOT NULL AND c.col <> 'list' AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass('public.' || t.table_name) AND a.attname = c.col AND NOT a.attisdropped AND a.attgenerated = '')),
  'every column a rule row names is there, and can be written');
SELECT assert(NOT EXISTS (SELECT 1 FROM agent_chat_change_targets t, jsonb_each_text(t.refs) r LEFT JOIN agent_chat_change_targets o ON o.table_name = r.value WHERE o.place IS NULL OR o.place > t.place), 'a table comes after the ones it names');
SELECT assert(NOT EXISTS (SELECT 1 FROM agent_chat_change_targets t WHERE t.may_set && '{id,vehicle_id,chat_id,is_superseded,superseded_by,build_state,measured_length_ft,measured_at,price,supplier_contact,created_at}'), 'nobody''s chat writes keys, build steps, tape or prices');
-- every key into a table whose rows are replaced is one the change follows, or is derived, or keeps its own history
SELECT assert((SELECT string_agg(c.conrelid::regclass || '.' || a.attname, ', ' ORDER BY 1) FROM pg_constraint c JOIN agent_chat_change_targets p ON c.confrelid = to_regclass('public.' || p.table_name) AND p.way = 'copy'
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1] WHERE c.contype = 'f' AND a.attname <> 'superseded_by'
     AND NOT EXISTS (SELECT 1 FROM agent_chat_change_targets t WHERE c.conrelid = to_regclass('public.' || t.table_name) AND t.refs->>a.attname = p.table_name)
     AND c.conrelid NOT IN ('harness_segments'::regclass, 'harness_splices'::regclass, 'harness_splice_members'::regclass, 'wiring_decision_links'::regclass, 'harness_build_events'::regclass)) IS NULL,
  'no other table names a plug, a wire or an end without coming along');

-- 2. Who may. -----------------------------------------------------------------------------------------------------------------------------
SELECT assert(NOT EXISTS (SELECT 1 FROM pg_proc p CROSS JOIN (VALUES ('anon'), ('authenticated')) r(who) WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege(r.who, p.oid, 'EXECUTE')
    AND (p.proname IN ('_chat_may_change', 'harness_splice_list', 'harness_piece_marks', 'harness_refold', '_harness_stands', '_chat_change_open', '_chat_change_apply', '_harness_worse', '_chat_change_parent',
         'chat_changes_land', 'chat_changes_enter', 'chat_changes_take_back', 'harness_chat_rows_stand') OR (p.proname = 'chat_changes' AND r.who = 'anon'))), 'only the computer lands and enters');
SELECT assert(has_function_privilege('authenticated', 'public.chat_changes(uuid, integer, integer)', 'EXECUTE') AND NOT has_function_privilege('service_role', 'public._chat_change_apply()', 'EXECUTE'), 'a person reads; the inner steps are nobody''s');
SELECT assert(NOT EXISTS (SELECT 1 FROM (VALUES ('agent_chat_changes'), ('agent_chat_change_targets')) t(t) CROSS JOIN (VALUES ('anon'), ('authenticated')) r(who) WHERE has_table_privilege(r.who, 'public.' || t.t, 'SELECT, INSERT, UPDATE, DELETE'))
              AND NOT has_table_privilege('service_role', 'public.agent_chat_changes', 'INSERT, UPDATE, DELETE'), 'the lines are written by the functions alone');
SELECT must_fail($q$SELECT land(the_list(), 'chat that names it')$q$, '42501');
SELECT must_fail($q$SELECT land(the_list(), 'strange chat')$q$, '42501');
SELECT must_fail($q$SELECT chat_changes_land(k('chat'), k('other car'), the_list())$q$, '42501');
SELECT must_fail($q$SELECT enter(true, 'strange chat')$q$, '42501');
SELECT must_fail($q$SELECT back(true, 'strange chat')$q$, '42501');

-- 3. A line that cannot be entered as written is refused with the whole list. ---------------------------------------------------------------
CREATE FUNCTION public.refused(p_line jsonb, p_says text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE said text := must_fail(format('SELECT land(%L::jsonb)', jsonb_build_array(p_line, l('wiring_design_issues', 'add', 'x', p_becomes => '{"severity": "info", "category": "gauge", "description": "x"}'))), '23514');
BEGIN
  PERFORM assert(position(p_says IN said) > 0, format('"%s" says "%s"', p_line, p_says) || '; it said ' || said);
END $$;
SELECT refused(l('vehicles', 'set', 'car', k('car'), 'year', '1970', '1971'), 'cannot change vehicles');
SELECT refused(l('pdm_units', 'retire', 'Box 1'), 'no "retire" here');
SELECT refused(l('wire_termination_specs', 'follow', 'W1'), 'no "follow" here');
SELECT refused(l('harness_segments', 'set', 'W1', NULL, 'gauge_awg', '14', '12'), 'no "set" here');
SELECT refused(l('harness_endpoints', 'set', 'PUMP', k('plug PUMP'), 'name', '"PUMP"', '"Pump"', '{"source": " "}'), 'no source');
SELECT refused(l('harness_endpoints', 'set', NULL, NULL, 'name', '"PUMP"', '"Pump"'), 'a line without a row');
SELECT refused(l('vehicle_custom_circuits', 'set', 'W1', k('wire W1'), 'build_state', '"uncut"', '"cut"'), 'build_state is not open to a chat');
SELECT refused(l('vehicle_custom_circuits', 'set', 'W1', k('wire W1'), 'wire_gauge_awg', '14', '14'), 'changes nothing');
SELECT refused(l('vehicle_build_manifest', 'add', 'x', p_becomes => '{"device_name": "x", "device_category": "y", "price": 5}'), 'not open to a chat: price');
SELECT refused(l('harness_endpoints', 'add', 'x', p_becomes => '"x"'), 'an added row is an object');
SELECT refused(l('harness_endpoints', 'retire', 'FAN', NULL, NULL, NULL, '{"to": "x"}'), 'names the code or codes');
SELECT must_fail($q$SELECT land('{}')$q$, '22023');
SELECT must_fail($q$SELECT land(jsonb_build_array(l('harness_endpoints', 'set', 'PUMP', k('plug PUMP'), 'name', '"PUMP"', '"A"'), l('harness_endpoints', 'set', 'PUMP', k('plug PUMP'), 'name', '"PUMP"', '"B"')))$q$, '23514');
SELECT must_fail($q$SELECT land(jsonb_build_array(l('harness_endpoints', 'set', 'PUMP', k('plug PUMP'), 'name', '"PUMP"', '"A"'), l('harness_endpoints', 'retire', 'PUMP', k('plug PUMP'))))$q$, '23514');
SELECT assert(NOT EXISTS (SELECT 1 FROM agent_chat_changes), 'nothing of a refused list lands');

-- 4. It lands as a proposal; what says bought or installed waits for a paper of that car. ---------------------------------------------------
SELECT all_rows() - 'agent_chat_changes' AS untouched \gset
SELECT assert(land(the_list()) = jsonb_build_object('lines', jsonb_array_length(the_list()), 'waiting', 1), 'one line waits: the fan is called installed and nothing shows it');
SELECT assert((SELECT needs IS NOT NULL FROM agent_chat_changes WHERE row_code = 'Fan' AND field = 'status') AND (SELECT needs IS NULL FROM agent_chat_changes WHERE field = 'purchased'), 'the pump''s paper is there');
SELECT assert(land(the_list()) ->> 'lines' = jsonb_array_length(the_list())::text AND (SELECT count(*) FROM agent_chat_changes) = jsonb_array_length(the_list()), 'landing again replaces the list');
SELECT assert((land(jsonb_build_array(l('vehicle_build_manifest', 'set', 'Fan', k('parts row fan'), 'purchased', 'false', 'true', jsonb_build_object('witness', k('paper of another car'))))) ->> 'waiting')::int = 1, 'a paper of another car shows nothing');
SELECT assert((land(jsonb_build_array(l('vehicle_build_manifest', 'add', 'Seat', p_becomes => '{"device_name": "Seat", "device_category": "trim", "evidence_level": "photo_confirmed"}'))) ->> 'waiting')::int = 1, 'an added part that says so waits too');
-- a decision at T1 is the person's own: an agent's note, a stranger's words and words about another car do not make one, change one or set one aside
BEGIN;
INSERT INTO agent_chat_turns (id, chat_id, seq, who, kind, body) VALUES (k('their words'), k('chat'), 1, 'person', 'text', 'one battery is enough'), (k('the agent''s note'), k('chat'), 2, 'agent', 'text', 'You decided: one battery'),
  (k('a stranger''s words'), k('strange chat'), 1, 'person', 'text', 'one battery is enough'), (k('words about another car'), k('chat about another car'), 1, 'person', 'text', 'one battery is enough');
INSERT INTO wiring_decisions (id, vehicle_id, slug, chosen, status, work_status, trust, receipt_path) VALUES (k('their call'), k('car'), 'two-pumps', 'two pumps', 'decided', 'decided', 'T1', 'none'), (k('their idea'), k('car'), 'three-pumps', NULL, 'candidate', 'open', 'T1', 'none');
CREATE FUNCTION public.waits(p_act text, p_code text, p_field text, p_was text, p_becomes text, p_words text DEFAULT NULL) RETURNS boolean LANGUAGE sql AS $$
  SELECT (land(jsonb_build_array(l('wiring_decisions', p_act, p_code, NULL, p_field, to_jsonb(p_was), CASE p_act WHEN 'add' THEN p_becomes::jsonb ELSE to_jsonb(p_becomes) END, jsonb_strip_nulls(jsonb_build_object('witness', k(p_words)))))) ->> 'waiting')::int = 1 $$;
\set one '{"slug": "one-battery", "chosen": "one battery", "status": "decided", "receipt_path": "none", "work_status": "decided", "trust": "T1"}'
SELECT assert(waits('add', 'one-battery', NULL, NULL, :'one'), 'no words at all');
SELECT assert(waits('add', 'one-battery', NULL, NULL, :'one', 'the agent''s note'), 'an agent''s note about it');
SELECT assert(waits('add', 'one-battery', NULL, NULL, :'one', 'a stranger''s words'), 'somebody who may not decide');
SELECT assert(waits('add', 'one-battery', NULL, NULL, :'one', 'words about another car'), 'said about another car');
SELECT assert(NOT waits('add', 'one-battery', NULL, NULL, :'one', 'their words') AND NOT waits('add', 'one-battery', NULL, NULL, :'one', 'paper'), 'their own words, or a paper of the car');
SELECT assert(NOT waits('add', 'one-battery', NULL, NULL, replace(:'one', 'T1', 'T3')), 'an engineering call needs none');
SELECT assert(waits('retire', 'two-pumps', NULL, NULL, 'one-battery') AND NOT waits('retire', 'two-pumps', NULL, NULL, 'one-battery', 'their words'), 'to set theirs aside');
SELECT assert(waits('set', 'two-pumps', 'chosen', 'two pumps', 'one pump') AND waits('set', 'two-pumps', 'work_status', 'decided', 'deferred') AND waits('set', 'two-pumps', 'status', 'decided', 'candidate') AND waits('set', 'two-pumps', 'trust', 'T1', 'T3'), 'to change theirs');
SELECT assert(NOT waits('set', 'two-pumps', 'chosen', 'two pumps', 'one pump', 'their words') AND NOT waits('set', 'two-pumps', 'source', 'v1_file_substrate', 'sheet 2'), 'with their words, or beside the point');
SELECT assert(NOT waits('set', 'three-pumps', 'work_status', 'open', 'deferred') AND waits('set', 'three-pumps', 'trust', 'T3', 'T1'), 'an idea may wait its turn, it does not become a decision by itself');
SELECT assert((SELECT needs LIKE 'the message in which the person said so%' FROM agent_chat_changes), 'and it says what it waits for');
ROLLBACK;
SELECT must_fail('SELECT enter(false)', 'P0002');
SELECT land(the_list());
SELECT assert(all_rows() - 'agent_chat_changes' = :'untouched'::jsonb, 'landing moves nothing on the harness');

-- 5. A rehearsal does everything and leaves nothing. ----------------------------------------------------------------------------------------
SELECT all_rows() AS before_ \gset
SELECT enter(true) AS told \gset
SELECT assert((:'told'::jsonb ->> 'entered') = 'false' AND (:'told'::jsonb ->> 'in_the_way')::int = 0, 'nothing stands in the way: ' || coalesce(in_the_way(:'told'), ''));
SELECT assert((:'told'::jsonb #>> '{after,board,nets with protection,0}')::int = 3 AND (:'told'::jsonb #>> '{before,board,nets with protection,0}')::int = 2 AND jsonb_array_length(:'told'::jsonb -> 'steps') = 13, 'it says what would come of it, step by step');
SELECT assert(all_rows() = :'before_'::jsonb, 'and every table is as it was');

-- 6. All or nothing. --------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.not_entered(p_more jsonb, p_says text, p_base jsonb DEFAULT the_list()) RETURNS void LANGUAGE plpgsql AS $$
DECLARE told jsonb; was jsonb;
BEGIN
  PERFORM land(p_base || p_more); was := all_rows() - 'agent_chat_changes'; told := enter(false);
  PERFORM assert(told->>'entered' = 'false' AND position(p_says IN in_the_way(told)) > 0, format('"%s" stands in the way; it said %s', p_says, coalesce(in_the_way(told), 'nothing')));
  PERFORM assert(all_rows() - 'agent_chat_changes' = was AND NOT EXISTS (SELECT 1 FROM agent_chat_changes WHERE state <> 'proposed' AND chat_id = k('chat')), 'nothing is entered: ' || p_says);
END $$;
BEGIN;
SELECT not_entered(l('harness_endpoints', 'set', 'GND-STUD', k('plug GND-STUD'), 'harness_section', '"rear"', '"front"'), 'the record says "engine"');
SELECT assert((SELECT refused FROM agent_chat_changes WHERE row_code = 'GND-STUD') = 'the record says "engine"' AND (SELECT count(*) FROM agent_chat_changes WHERE refused IS NOT NULL) = 1, 'the line itself says why');
SELECT not_entered(l('wire_termination_specs', 'set', 'W5 @ SENSOR', k('end W5 SENSOR'), 'terminal_contact_catalog_id', '"T-14"', '"T-12"'), 'the record says "T-18"');
SELECT not_entered(l('harness_endpoints', 'set', 'NOPE', NULL, 'name', '"a"', '"b"'), 'no such live row');
SELECT not_entered(l('harness_endpoints', 'add', 'SENSOR', p_becomes => '{"code": "SENSOR", "name": "x", "endpoint_type": "sensor"}'), 'a live row has this code');
SELECT not_entered(new_wire('W10', 'NOPE', '1', 'LAMP', '3', 14), 'W10 names NOPE in from_endpoint_id');
SELECT not_entered(new_end('W5', 'LAMP', 'device', '3', 'T-99'), 'names T-99 in terminal_contact_catalog_id');
SELECT not_entered(l('vehicle_custom_circuits', 'retire', 'W5', k('wire W5'), NULL, NULL, '["W6", "NOPE"]'), 'goes over to NOPE');
SELECT not_entered(l('harness_endpoints', 'retire', 'GND-STUD', k('plug GND-STUD')), 'names GND-STUD in');
SELECT not_entered(jsonb_build_array(new_wire('W10', 'PDM30-A', 'A1', 'GND-STUD', '1/4', 14), new_end('W10', 'PDM30-A', 'source', 'A1', 'T-14'), new_end('W10', 'GND-STUD', 'device', '1/4', 'RING-1')), 'nets that join a supply to ground (must be 0): 1, was 0');
SELECT not_entered(jsonb_build_array(new_wire('W10', 'PDM32-D', 'C', 'LAMP', '3', 14)), 'no live segment (must be 0)');
SELECT not_entered(l('vehicle_custom_circuits', 'set', 'W5', k('wire W5'), 'circuit_code', '"W5"', '"W55"'), 'wire ends that call their wire by another code that name a row which stepped back: 2, was 0');
SELECT not_entered(l('harness_topology_nodes', 'retire', 'BATTERY-POINT'), 'BATTERY names BATTERY-POINT in topology_node_id');
SELECT not_entered(l('harness_topology_nodes', 'retire', 'REAR'), 'live rows in vehicle_harness_landmarks.to_node_id that name a row which stepped back: 1, was 0', '[]');
SAVEPOINT a;
INSERT INTO catalog_parts (part_number, name, manufacturer) VALUES ('T-14', 'Another contact with this number', 'Maker B');
SELECT not_entered('[]', 'names T-14 in terminal_contact_catalog_id: there is no such row, or more than one');
ROLLBACK TO a;
INSERT INTO harness_designs SELECT (jsonb_populate_record(d, jsonb_build_object('id', k('design 2'), 'name', 'a second design'))).* FROM harness_designs d WHERE d.id = k('design');
SELECT land(the_list());
SELECT must_fail('SELECT enter(true)', '21000');
ROLLBACK;
-- a later chat was there first: a line goes on with a row that only came along, and not with one that says something else now
BEGIN;
SELECT land(jsonb_build_array(l('harness_endpoints', 'set', 'SENSOR', k('plug SENSOR'), 'name', '"SENSOR"', '"The sensor"'), l('harness_endpoints', 'set', 'SENSOR', k('plug SENSOR'), 'part_number', '"PLUG-3"', '"PLUG-8"'),
  l('wire_termination_specs', 'set', 'W5 @ PDM30-A', k('end W5 PDM30-A'), 'notes', NULL, '"looked at"')), 'later chat');
SELECT assert(enter(false, 'later chat') ->> 'entered' = 'true', 'the later chat enters');
SELECT not_entered(l('harness_endpoints', 'set', 'SENSOR', k('plug SENSOR'), 'part_number', '"PLUG-3"', '"PLUG-4"'), 'the record says "PLUG-8"', '[]');
SELECT not_entered(l('wire_termination_specs', 'set', 'W5 @ PDM30-A', k('end W5 PDM30-A'), 'terminal_contact_pn', '"T-18"', '"T-14"'), 'the car has no such live row', '[]');
SELECT land(jsonb_build_array(l('wire_termination_specs', 'set', 'W5 @ SENSOR', k('end W5 SENSOR'), 'terminal_contact_pn', '"T-18"', '"T-14"')));
SELECT assert(enter(false) ->> 'entered' = 'true', 'the end at the sensor only came along');
SELECT assert((SELECT terminal_contact_pn || ' ' || (SELECT code FROM harness_endpoints e WHERE e.id = t.endpoint_id AND NOT e.is_superseded) FROM wire_termination_specs t WHERE t.wire_code = 'W5' AND t.endpoint_side = 'source' AND NOT t.is_superseded) = 'T-14 SENSOR', 'it is the renewed end that has the contact now');
ROLLBACK;

-- what the evaluator has stored names the rows it looked at then and does not stand in the way; a row that is live and names an old one does
BEGIN;
CREATE TABLE public.harness_model_evaluations (id uuid PRIMARY KEY);
CREATE TABLE public.harness_model_component_requirements (id uuid PRIMARY KEY, evaluation_id uuid REFERENCES public.harness_model_evaluations, termination_id uuid REFERENCES public.wire_termination_specs);
CREATE TABLE public.harness_model_component_contributors (requirement_id uuid REFERENCES public.harness_model_component_requirements, circuit_id uuid REFERENCES public.vehicle_custom_circuits);
CREATE TABLE public.harness_operating_case_revisions (id uuid PRIMARY KEY, prior_revision_id uuid REFERENCES public.harness_operating_case_revisions, reference_termination_id uuid REFERENCES public.wire_termination_specs);
INSERT INTO harness_model_evaluations VALUES (k('evaluation'));
INSERT INTO harness_model_component_requirements VALUES (k('requirement'), k('evaluation'), k('end W1 PUMP'));
INSERT INTO harness_model_component_contributors VALUES (k('requirement'), k('wire W4'));
INSERT INTO harness_operating_case_revisions VALUES (k('case'), NULL, k('end W1 PUMP'));
SELECT land(the_list());
SELECT chat_changes_enter(k('chat'), k('car')) AS told \gset
SELECT assert((:'told'::jsonb ->> 'in_the_way') = '0', 'a stored evaluation is history: ' || coalesce(in_the_way(:'told'), ''));
SELECT assert(NOT EXISTS (SELECT 1 FROM jsonb_object_keys(:'told'::jsonb #> '{after,names_an_old_row}') x WHERE x LIKE 'harness_model%' OR x LIKE 'harness_operating%'), 'and it is not counted at all');
CREATE TABLE public.harness_tags (termination_id uuid REFERENCES public.wire_termination_specs);
INSERT INTO harness_tags VALUES (k('end W1 PUMP'));
SELECT chat_changes_enter(k('chat'), k('car')) AS told \gset
SELECT assert(in_the_way(:'told') LIKE '%harness_tags.termination_id that name a row which stepped back: 1, was 0%', 'a live row on an old one stops it: ' || coalesce(in_the_way(:'told'), 'nothing'));
-- a table of the evaluator whose own rows can step back is a live one
DROP TABLE harness_tags;
ALTER TABLE harness_model_component_requirements ADD COLUMN is_superseded boolean NOT NULL DEFAULT false;
SELECT chat_changes_enter(k('chat'), k('car')) AS told \gset
SELECT assert(in_the_way(:'told') LIKE '%harness_model_component_requirements.termination_id that name a row which stepped back: 1, was 0%', 'so is one whose rows step back: ' || coalesce(in_the_way(:'told'), 'nothing'));
ROLLBACK;

-- 7. Entered, as the computer does it. ------------------------------------------------------------------------------------------------------
SELECT land(the_list());
SELECT coalesce((SELECT source_epoch FROM harness_model_state WHERE vehicle_id = k('car')), 0) AS epoch_before \gset
SET ROLE service_role;
SELECT chat_changes_enter(public.k('chat'), public.k('car'), false) AS told \gset
RESET ROLE;
SELECT assert((SELECT source_epoch FROM harness_model_state WHERE vehicle_id = k('car')) = :epoch_before + 1, 'the whole step is one change to the evaluator');
SELECT assert((:'told'::jsonb ->> 'entered') = 'true', 'entered: ' || coalesce(in_the_way(:'told'), ''));
SELECT assert((SELECT count(*) FROM agent_chat_changes WHERE state = 'proposed') = 1 AND (SELECT count(*) FROM agent_chat_changes WHERE state = 'entered' AND n IS NOT NULL) = jsonb_array_length(the_list()) - 2, 'all lines but the waiting one');
SELECT assert((SELECT state FROM agent_chat_changes WHERE row_code = 'SENSOR') = 'already' AND EXISTS (SELECT 1 FROM harness_endpoints WHERE id = k('plug SENSOR') AND NOT is_superseded), 'and the one the record says already, whose row stays');
CREATE FUNCTION public.plug(p_code text) RETURNS harness_endpoints LANGUAGE sql STABLE AS $$ SELECT e.* FROM harness_endpoints e WHERE e.code = p_code AND e.design_id = k('design') AND NOT e.is_superseded $$;
CREATE FUNCTION public.wire(p_code text) RETURNS vehicle_custom_circuits LANGUAGE sql STABLE AS $$ SELECT c.* FROM vehicle_custom_circuits c WHERE c.circuit_code = p_code AND c.overlay_id = k('overlay') AND NOT c.is_superseded $$;
CREATE FUNCTION public.end_of(p_wire text, p_plug text) RETURNS wire_termination_specs LANGUAGE sql STABLE AS $$ SELECT t.* FROM wire_termination_specs t WHERE t.circuit_id = (wire(p_wire)).id AND t.endpoint_id = (plug(p_plug)).id AND NOT t.is_superseded $$;
-- a changed row is a new row; the old one is kept and names it
SELECT assert((plug('PUMP')).part_number = 'PLUG-7' AND (plug('PUMP')).chat_id = k('chat') AND (plug('PUMP')).id <> k('plug PUMP') AND (plug('PUMP')).notes = 'as drawn', 'the plug has its new part, the rest as before, and names the chat');
SELECT assert((SELECT is_superseded AND superseded_by = (plug('PUMP')).id AND part_number = 'PLUG-2' FROM harness_endpoints WHERE id = k('plug PUMP')), 'the old plug stays, and says which came after');
SELECT assert((plug('PUMP')).source LIKE 'sheet 2. The rest as before: sheet 1', 'the source is the source of the value, not the chat');
SELECT assert((wire('W1')).wire_gauge_awg = 12 AND (wire('W1')).checks IS NULL AND (wire('W1')).checked_at IS NULL AND (wire('W1')).chat_id = k('chat') AND (wire('W1')).to_endpoint_id = (plug('PUMP')).id, 'the wire is 12, unchecked again, and on the new plug');
-- W2 only came along with the pump's plug
SELECT assert((wire('W2')).id <> k('wire W2') AND (wire('W2')).chat_id IS NULL AND (wire('W2')).source = 'sheet 1' AND (wire('W2')).from_endpoint_id = (plug('PUMP')).id AND (wire('W2')).checks IS NULL, 'a wire that came along names no chat');
SELECT assert((SELECT count(*) FROM agent_chat_changes WHERE act = 'follow' AND state = 'entered' AND row_code = 'W2' AND old_row_id = k('wire W2') AND new_row_id = (wire('W2')).id) = 1, 'and has a line of its own');
SELECT assert((wire('W5')).id = k('wire W5'), 'a wire nothing changed on stays the row it was');
SELECT assert((end_of('W1', 'PUMP')).terminal_contact_pn = 'T-12' AND (end_of('W1', 'PUMP')).terminal_contact_catalog_id = (SELECT id FROM catalog_parts WHERE part_number = 'T-12') AND (end_of('W1', 'PUMP')).pin_seal_pn = 'S-1', 'the end has the new contact, keyed');
SELECT assert((end_of('W1', 'PUMP')).crimp_tool_pn = 'TOOL-1, die 7' AND (end_of('W1', 'PUMP')).crimp_tool_catalog_id = (SELECT id FROM catalog_parts WHERE part_number = 'TOOL-1'), 'a key the new words would have emptied is written again');
SELECT assert((end_of('W1', 'PDM30-A')).terminal_contact_catalog_id = (SELECT id FROM catalog_parts WHERE part_number = 'T-12'), 'a contact changed by number alone does not keep the key of the old one');
SELECT assert((end_of('W3', 'FAN-B')).cavity = '1' AND (plug('FAN')).id IS NULL AND (SELECT superseded_by = (plug('FAN-B')).id FROM harness_endpoints WHERE id = k('plug FAN')), 'the fan is on its new plug');
SELECT assert((wire('W4')).id IS NULL AND (SELECT superseded_by = (wire('W8')).id FROM vehicle_custom_circuits WHERE id = k('wire W4')) AND (wire('RADIO')).id IS NULL AND (SELECT is_superseded AND superseded_by IS NULL FROM vehicle_custom_circuits WHERE id = k('wire RADIO')), 'W8 took over from W4, nothing from the radio');
SELECT assert((wire('W6')).source = 'sheet 2' AND (wire('W6')).trust = 'T3' AND (wire('W6')).overlay_id = k('overlay') AND (wire('W6')).chat_id = k('chat') AND (plug('LAMP')).mates_with_endpoint_id = (plug('PDM32-D')).id, 'an added row belongs to the car and says where it is from');
-- rows with one place for good
SELECT assert((SELECT pos_x_m = 2.1 AND chat_id = k('chat') FROM harness_topology_nodes WHERE id = k('point PUMP-POINT')) AND (SELECT is_superseded AND superseded_by = (SELECT id FROM harness_topology_nodes WHERE node_code = 'FAN-NEW') FROM harness_topology_nodes WHERE id = k('point FAN-POINT')), 'points');
SELECT assert((SELECT load_a FROM pdm_channels WHERE id = k('out 1')) = 12 AND (SELECT u.unit_name FROM pdm_channels c JOIN pdm_units u ON u.id = c.pdm_unit_id WHERE c.channel_group_name = 'OUT3') = 'Box 2', 'outputs');
SELECT assert((SELECT chosen = 'the passenger side' AND work_status = 'decided' FROM wiring_decisions WHERE slug = 'fan-side') AND (SELECT is_superseded AND superseded_by = (SELECT id FROM wiring_decisions WHERE slug = 'pump-size-2') FROM wiring_decisions WHERE slug = 'pump-size'), 'decisions');
SELECT assert((SELECT purchased AND part_number = 'PUMP-A' FROM vehicle_build_manifest WHERE id = k('parts row pump')) AND (SELECT status FROM vehicle_build_manifest WHERE id = k('parts row fan')) = 'identified', 'the pump is bought, the fan is not called installed');
SELECT assert((SELECT chat_id FROM wiring_design_issues WHERE device_name = 'Fan') = k('chat'), 'the open point');
-- the library
SELECT assert((SELECT count(*) FROM catalog_parts WHERE part_number = 'T-14') = 1 AND (SELECT name FROM catalog_parts WHERE part_number = 'T-14') = 'Contact, 14 to 16 AWG', 'a part that is there is not added again nor changed');
SELECT assert((SELECT manufacturer IS NULL FROM catalog_parts WHERE part_number = 'RELAY-1'), 'a part whose maker is not known has none, not the column''s default');
SELECT assert((SELECT count(*) FROM device_pin_maps WHERE device_model = 'PDM32') = 2, 'contact B and contact b are two pins');
-- what is derived came along
SELECT assert((SELECT doc->>'route' FROM by_name() WHERE tab = 'piece' AND code = 'W3') = 'B7' AND (SELECT doc->>'gauge' FROM by_name() WHERE tab = 'piece' AND code = 'W1') = '12', 'the piece follows its wire and its branch');
SELECT assert((SELECT n.protection_pdm_channel_id = (SELECT id FROM pdm_channels WHERE channel_group_name = 'OUT3') FROM harness_nets n JOIN harness_segments s ON s.net_id = n.id WHERE s.vehicle_custom_circuit_id = (wire('W6')).id AND NOT s.is_superseded), 'the lamp is protected by the new box');
SELECT assert(harness_splice_list(k('car')) = '[{"at": "GND-STUD 1/4", "type": "stub", "wires": ["W2", "W8"], "splice": "JOINT-1", "source": "sheet 2"}, {"at": "LAMP 2", "type": "stub", "wires": ["W7", "W9"], "splice": "JOINT-1", "source": "sheet 2"}]', 'the splices are the new list');
SELECT assert((SELECT doc->>'status' FROM by_name() WHERE tab = 'piece' AND code = 'W5') = 'contradicted', 'the mark on W5 stays');
SELECT assert(_harness_worse(:'told'::jsonb -> 'before', _harness_stands(k('car'))) IS NULL, 'the harness stands as well as before');
SELECT must_fail('SELECT enter(false)', 'P0002');
CREATE TABLE pg_temp.entered_ AS SELECT * FROM by_name();

-- 8. A loader with an older list does not undo it. --------------------------------------------------------------------------------------------
SELECT must_fail($q$UPDATE harness_endpoints SET is_superseded = true WHERE id = (plug('PUMP')).id$q$, '55000');
SELECT must_fail($q$UPDATE vehicle_custom_circuits SET is_superseded = true WHERE id = (wire('W6')).id$q$, '55000');
SELECT must_fail($q$UPDATE wire_termination_specs SET is_superseded = true WHERE id = (end_of('W1', 'PUMP')).id$q$, '55000');
SELECT must_fail($q$INSERT INTO harness_endpoints (design_id, code, name, endpoint_type) VALUES (k('design'), 'FAN', 'Fan', 'actuator')$q$, '55000');
SELECT must_fail($q$INSERT INTO vehicle_custom_circuits (overlay_id, circuit_code, circuit_name, system_category, from_component, to_component) VALUES (k('overlay'), 'RADIO', 'Radio', 'test', 'a', 'b')$q$, '55000');
BEGIN;
INSERT INTO harness_endpoints (design_id, code, name, endpoint_type) VALUES (k('other design'), 'FAN', 'Fan', 'actuator'), (k('design'), 'NEW-ONE', 'New', 'actuator');
UPDATE vehicle_custom_circuits SET is_superseded = true WHERE id = (wire('W2')).id;
UPDATE harness_endpoints SET notes = 'read again' WHERE id = (plug('PUMP')).id;
ROLLBACK;

-- 9. The person reads their chat's changes, nobody else does. -----------------------------------------------------------------------------------
SELECT set_config('test.auth_uid', k('person')::text, false);
SET ROLE authenticated;
SELECT public.assert(jsonb_array_length(public.chat_changes(public.k('chat'), 0, 5) -> 'lines') = 5 AND (public.chat_changes(public.k('chat'), 5, 1) #>> '{lines,0,n}') = '6'
  AND (SELECT sum((c->>'lines')::int) FROM jsonb_array_elements(public.chat_changes(public.k('chat')) -> 'counts') c WHERE c->>'state' = 'entered' AND c->>'act' <> 'follow') = jsonb_array_length(public.the_list()) - 2, 'their own');
SELECT public.must_fail($q$SELECT * FROM public.agent_chat_changes$q$, '42501');
RESET ROLE;
SELECT set_config('test.auth_uid', k('stranger')::text, false);
SET ROLE authenticated;
SELECT public.must_fail($q$SELECT public.chat_changes(public.k('chat'))$q$, '42501');
RESET ROLE;
SELECT set_config('test.auth_uid', '', false);

-- 10. Taken back. ---------------------------------------------------------------------------------------------------------------------------
SELECT all_rows() AS before_ \gset
SELECT back(true) AS told \gset
SELECT assert((:'told'::jsonb ->> 'taken_back') = 'false' AND (:'told'::jsonb ->> 'in_the_way')::int = 0 AND all_rows() = :'before_'::jsonb, 'a rehearsal of that leaves nothing either: ' || coalesce(in_the_way(:'told'), ''));
-- refused while something later stands on it
CREATE FUNCTION public.not_taken_back(p_says text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE told jsonb; was jsonb := all_rows();
BEGIN
  told := back(false);
  PERFORM assert(told->>'taken_back' = 'false' AND position(p_says IN in_the_way(told)) > 0 AND all_rows() = was, format('"%s" keeps it; it said %s', p_says, coalesce(in_the_way(told), 'nothing')));
END $$;
BEGIN;
UPDATE harness_topology_nodes SET pos_x_m = 2.2 WHERE id = k('point PUMP-POINT');
SELECT not_taken_back('PUMP-POINT: pos_x_m was changed again since');
ROLLBACK;
BEGIN;
SELECT land(jsonb_build_array(l('harness_endpoints', 'add', 'FAN', p_becomes => '{"code": "FAN", "name": "Another fan", "endpoint_type": "actuator"}'), l('harness_topology_nodes', 'set', 'PUMP-POINT', NULL, 'pos_x_m', '2.1', '2.3')), 'later chat');
SELECT assert(enter(false, 'later chat') ->> 'entered' = 'true', 'a later chat brings a fan back, and moves the pump');
SELECT must_fail($q$UPDATE harness_endpoints SET is_superseded = true WHERE id = (plug('FAN')).id$q$, '55000');
SELECT not_taken_back('harness_endpoints FAN is in the design again');
SELECT assert(back(false, 'later chat') ->> 'taken_back' = 'true', 'the later chat goes back');
SELECT must_fail($q$UPDATE harness_endpoints SET is_superseded = true WHERE id = (plug('PUMP')).id$q$, '55000');
SELECT assert((SELECT pos_x_m = 2.1 AND chat_id = k('chat') FROM harness_topology_nodes WHERE id = k('point PUMP-POINT')), 'and the point is the first chat''s again');
ROLLBACK;
BEGIN;
SELECT land(jsonb_build_array(l('harness_endpoints', 'set', 'PUMP', (plug('PUMP')).id, 'name', '"PUMP"', '"The pump"')), 'later chat');
SELECT assert(enter(false, 'later chat') ->> 'entered' = 'true', 'a later chat changes the same plug');
SELECT assert((plug('PUMP')).name = 'The pump' AND (plug('PUMP')).chat_id = k('later chat') AND (plug('PUMP')).part_number = 'PLUG-7', 'which names the later chat now');
SELECT not_taken_back('PUMP was changed again since');
SELECT assert(back(false, 'later chat') ->> 'taken_back' = 'true', 'the later one goes back');
SELECT assert((plug('PUMP')).name = 'PUMP' AND (plug('PUMP')).chat_id = k('chat') AND (plug('PUMP')).part_number = 'PLUG-7', 'and the plug is the first chat''s again');
SELECT assert(back(false) ->> 'taken_back' = 'true', 'whose own changes can be taken back then');
SELECT assert(is_as('start_'), 'to where it all began');
ROLLBACK;
-- the other way round: a wire a later chat added goes along when the plug it is on goes back, and can still be taken back itself
BEGIN;
SELECT land(jsonb_build_array(new_wire('W20', 'PUMP', '3', 'GND-STUD', '1/4', 16), new_end('W20', 'PUMP', 'source', '3', 'T-14'), new_end('W20', 'GND-STUD', 'device', '1/4', 'RING-1')), 'later chat');
SELECT assert(enter(false, 'later chat') ->> 'entered' = 'true', 'a wire on the pump''s plug');
SELECT assert(back(false) ->> 'taken_back' = 'true', 'the first chat goes back under it');
SELECT assert((plug('PUMP')).part_number = 'PLUG-2' AND (wire('W20')).from_endpoint_id = (plug('PUMP')).id AND (wire('W20')).chat_id = k('later chat') AND (end_of('W20', 'PUMP')).cavity = '3', 'the wire is on the old plug now, and still the later chat''s');
SELECT assert(back(false, 'later chat') ->> 'taken_back' = 'true', 'and it goes back too');
SELECT assert(is_as('start_'), 'to the same beginning');
ROLLBACK;
BEGIN;
SELECT land(jsonb_build_array(new_wire('W20', 'LAMP', '3', 'GND-STUD', '1/4', 16), new_end('W20', 'LAMP', 'source', '3', 'T-14'), new_end('W20', 'GND-STUD', 'device', '1/4', 'RING-1')), 'later chat');
SELECT assert(enter(false, 'later chat') ->> 'entered' = 'true', 'a wire on the lamp''s plug, which the first chat added');
SELECT not_taken_back('W20 names LAMP in from_endpoint_id');
ROLLBACK;
SELECT count(*) AS plugs FROM harness_endpoints \gset
SET ROLE service_role;
SELECT chat_changes_take_back(public.k('chat'), public.k('car'), false) AS told \gset
RESET ROLE;
SELECT assert((:'told'::jsonb ->> 'taken_back') = 'true', 'taken back: ' || coalesce(in_the_way(:'told'), ''));
SELECT assert(is_as('start_'), 'every live row is as it was before');
SELECT assert((SELECT count(*) FROM harness_endpoints) > :plugs AND (SELECT count(*) FROM harness_endpoints WHERE code = 'PDM32-D' AND is_superseded) = 1 AND (SELECT count(*) FROM catalog_parts WHERE part_number = 'T-12') = 1, 'forwards: no plug is deleted, the library keeps its part');
SELECT assert(NOT EXISTS (SELECT 1 FROM pdm_units WHERE unit_name = 'Box 2') AND (SELECT resolved FROM wiring_design_issues WHERE device_name = 'Fan'), 'a box without history goes, the open point is closed');
SELECT assert(NOT EXISTS (SELECT 1 FROM agent_chat_changes WHERE state = 'entered') AND (SELECT count(*) FROM agent_chat_changes WHERE state = 'taken_back' AND n IS NOT NULL) = jsonb_array_length(the_list()) - 2, 'the lines say so');
SELECT must_fail('SELECT back(false)', 'P0002');
SELECT must_fail($q$INSERT INTO wiring_decisions (vehicle_id, slug, receipt_path) VALUES (k('car'), 'pump-size-2', 'none')$q$, '23505');

-- 11. And entered again: the list written for the first rows finds the rows that took their place. ----------------------------------------------
SELECT land(the_list());
SELECT enter(false) AS told \gset
SELECT assert((:'told'::jsonb ->> 'entered') = 'true', 'entered again: ' || coalesce(in_the_way(:'told'), ''));
SELECT assert(is_as('entered_') OR (SELECT count(*) FROM ((SELECT tab, code FROM by_name() EXCEPT SELECT tab, code FROM entered_) UNION ALL (SELECT tab, code FROM entered_ EXCEPT SELECT tab, code FROM by_name())) x) = 0, 'the same harness as the first time');
SELECT back(false);
SELECT assert(is_as('start_'), 'and back once more');

-- 12. A code that was somebody's before is not used again. --------------------------------------------------------------------------------------
BEGIN;
INSERT INTO harness_topology_nodes (vehicle_id, node_code, kind, source, method, observed_at, trust, is_superseded) VALUES (k('car'), 'OLD-POINT', 'device', 'an older list', 'test', '2025-01-01', 'T3', true);
SELECT land(jsonb_build_array(l('harness_topology_nodes', 'add', 'OLD-POINT', p_becomes => '{"node_code": "OLD-POINT", "kind": "device", "source": "sheet 2", "method": "drawn", "observed_at": "2026-02-01", "trust": "T3"}')));
SELECT assert(in_the_way(enter(false)) = 'an earlier row had this code; it needs one of its own', 'a point that left long ago');
ROLLBACK;

-- 13. Without a list of its own a splice follows the wire that took over; a wire that goes takes its mark with it. ---------------------------------
BEGIN;
SELECT land(jsonb_build_array(l('vehicle_custom_circuits', 'retire', 'W4', k('wire W4'), NULL, NULL, '"W8"'), l('wire_termination_specs', 'retire', 'W4 @ FAN', k('end W4 FAN')), l('wire_termination_specs', 'retire', 'W4 @ GND-STUD', k('end W4 GND-STUD')),
  new_wire('W8', 'FAN', '2', 'GND-STUD', '1/4', 16), new_end('W8', 'FAN', 'source', '2', 'T-14'), new_end('W8', 'GND-STUD', 'device', '1/4', 'RING-1'),
  l('vehicle_custom_circuits', 'retire', 'W5', k('wire W5')), l('wire_termination_specs', 'retire', 'W5 @ SENSOR', k('end W5 SENSOR')), l('wire_termination_specs', 'retire', 'W5 @ PDM30-A', k('end W5 PDM30-A'))));
SELECT assert(enter(false) ->> 'entered' = 'true', 'entered without a list of splices');
SELECT assert(harness_splice_list(k('car')) -> 0 -> 'wires' = '["W2", "W8"]' AND harness_piece_marks(k('car')) = '[]', 'the splice is on W8 now, and W5 took its mark along');
SELECT assert((SELECT source FROM harness_splices WHERE NOT is_superseded) = 'sheet 1', 'it keeps its source, also after a list came and went');
SELECT assert(back(false) ->> 'taken_back' = 'true', 'taken back');
SELECT assert(is_as('start_'), 'and both come back');
-- a list that says a splice as it was: only the rows of its wires are new, and it keeps its source
SELECT land(jsonb_build_array(l('vehicle_custom_circuits', 'set', 'W2', (wire('W2')).id, 'wire_gauge_awg', '14', '12'),
  l('harness_splices', 'set', 'splices', NULL, 'list', NULL, '[{"at": "GND-STUD 1/4", "splice": "JOINT-1", "type": "stub", "wires": ["W2", "W4"]}]')));
SELECT assert(enter(false) ->> 'entered' = 'true', 'said again');
SELECT assert((SELECT s.source || ' ' || (m.circuit_id = (wire('W2')).id)::text FROM harness_splices s JOIN harness_splice_members m ON m.splice_id = s.id AND m.member_label = 'W2' WHERE NOT s.is_superseded) = 'sheet 1 true', 'on the new wire, from the old sheet');
SELECT assert(back(false) ->> 'taken_back' = 'true', 'taken back');
-- an empty list is a list
SELECT land(jsonb_build_array(l('harness_splices', 'set', 'splices', NULL, 'list', NULL, '[]')));
SELECT assert(enter(false) ->> 'entered' = 'true', 'no splice any more');
SELECT assert(harness_splice_list(k('car')) = '[]' AND (SELECT was -> 0 ->> 'source' FROM agent_chat_changes WHERE table_name = 'harness_splices' AND state = 'entered') = 'sheet 1', 'none is left, and the line keeps what was');
SELECT assert(back(false) ->> 'taken_back' = 'true', 'taken back');
SELECT assert(is_as('start_'), 'and the splice is back, with its source');
ROLLBACK;

-- 14. A chat that is deleted leaves the harness and the lines. ------------------------------------------------------------------------------------
BEGIN;
SELECT land(jsonb_build_array(l('harness_endpoints', 'set', 'PUMP', (plug('PUMP')).id, 'name', '"PUMP"', '"The pump"')));
SELECT assert(enter(false) ->> 'entered' = 'true', 'a small change');
DELETE FROM agent_chats WHERE id = k('chat');
SELECT assert((plug('PUMP')).name = 'The pump' AND (plug('PUMP')).chat_id IS NULL AND (SELECT count(*) FROM agent_chat_changes WHERE state = 'entered') > 0, 'the plug and its line stay');
ROLLBACK;

-- 15. What is left to do is counted. --------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.left_to_do(p_key text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r record; BEGIN EXECUTE (SELECT count_sql FROM done_checks WHERE key = p_key) INTO r; RETURN r.left_n || ' of ' || r.of_n; END $$;
BEGIN;
SELECT assert(left_to_do('chat-wire-ends-cited') = '0 of 0', 'nothing entered, nothing to cite');
SELECT land(the_list());
SELECT enter(false);
SELECT assert(left_to_do('chat-wire-ends-cited') = (SELECT count(*) || ' of ' || count(*) FROM wire_termination_specs WHERE chat_id = k('chat') AND NOT is_superseded AND terminal_contact_pn IS NOT NULL), 'each end a chat gave a contact needs its citation; one about its place does not count');
INSERT INTO harness_evidence (vehicle_id, observation_id, row_kind, row_id, field, relation) SELECT k('car'), k('cite contact'), 'termination', (end_of('W6', 'LAMP')).id, 'contact', 'supports';
SELECT assert(split_part(left_to_do('chat-wire-ends-cited'), ' of ', 1)::int = split_part(left_to_do('chat-wire-ends-cited'), ' of ', 2)::int - 1, 'with one that names it, one less is left');
ROLLBACK;

-- 16. Undo is refused while a change is entered; then it goes, and comes again. ---------------------------------------------------------------------
SELECT land(the_list());
SELECT enter(false);
\set guard `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/rollbacks/20261231143500_agent_chat_changes_down.sql`
SELECT assert(length(:'guard') > 100, 'the guard was read (run this from the repo root)');
SELECT must_fail(:'guard', '55000');
SELECT back(false);
\ir ../rollbacks/20261231143500_agent_chat_changes_down.sql
SELECT assert(to_regclass('public.agent_chat_changes') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attname = 'chat_id' AND attrelid = 'harness_endpoints'::regclass AND NOT attisdropped)
              AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('harness_refold', 'chat_changes_enter', 'harness_chat_rows_stand')), 'gone');
\ir ../rollbacks/20261231143000_harness_boxes_by_unit_down.sql
\ir ../migrations/20261231143000_harness_boxes_by_unit.sql
\ir ../migrations/20261231143500_agent_chat_changes.sql
\ir ../migrations/20261231173100_harness_stands_past_evaluations.sql
\ir ../rollbacks/20261231173100_harness_stands_past_evaluations_down.sql
\ir ../rollbacks/20261231173000_harness_model_marks_once_down.sql
SELECT assert((SELECT string_agg(md5(prosrc), ' ' ORDER BY proname) FROM pg_proc WHERE proname IN ('_harness_stands', 'harness_model_signal')) = '24e2f92f51c9c889c542b638db738f29 4868741fd43fa16034837d76a2f65bdc', 'both as they were');

\echo 'agent chat changes: proposal -> harness -> back contract PASS'
