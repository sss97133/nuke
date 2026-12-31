-- Disposable synthetic contract; never production. The car and every row on it are invented (fixtures/harness_small_car.sql).
-- harness_boxes_by_unit (20261231143000): the folds know a power box by the car's own unit, and what is derived from a wire, a plug or a branch follows it when it
-- is replaced or leaves: size, colour, state, route, net, name, citations, open questions.
\set ON_ERROR_STOP on
\ir fixtures/harness_live_20261231.sql
\ir fixtures/harness_small_car.sql

-- The derived steps in their order (harness_refold comes with 20261231143500).
CREATE FUNCTION public.steps() RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE told jsonb := '{}'; got jsonb; step text;
BEGIN
  FOREACH step IN ARRAY ARRAY['classify_harness_endpoint_nodes', 'carry_harness_plug_facts', 'resync_harness_segments', 'conform_harness_segments', 'key_harness_wire_ends', 'key_harness_segments',
      'key_harness_wire_end_cavities', 'carry_harness_termination_evidence', 'key_harness_endpoints_to_topology', 'route_harness_segments', 'plan_harness_segment_lengths', 'refold_harness_nets'] LOOP
    IF to_regprocedure('public.' || step || '(uuid)') IS NOT NULL THEN
      EXECUTE format('SELECT to_jsonb(public.%I($1))', step) INTO got USING k('car');
      told := told || jsonb_build_object(step, got);
    END IF;
  END LOOP;
  RETURN told;
END $$;
-- Everything derived, as one text: the same twice means a second run changed nothing.
CREATE FUNCTION public.all_derived() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT md5(concat_ws('|', (SELECT string_agg(s::text, '|' ORDER BY s.id) FROM harness_segments s), (SELECT string_agg(n::text, '|' ORDER BY n.id) FROM harness_nets n),
    (SELECT string_agg(r::text, '|' ORDER BY r.id) FROM harness_routings r), (SELECT string_agg(l::text, '|' ORDER BY l.id) FROM wiring_decision_links l),
    (SELECT string_agg(e::text, '|' ORDER BY e.id) FROM harness_evidence e), (SELECT string_agg(t::text, '|' ORDER BY t.id) FROM wire_termination_specs t),
    (SELECT string_agg(p::text, '|' ORDER BY p.id) FROM harness_endpoints p))) $$;
-- What the loader does with a changed row: the old one steps back and names the new one.
CREATE FUNCTION public.renew(p_table text, p_old uuid, p_new uuid, p_changes jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE doc jsonb; cols text := (SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) FROM pg_attribute a
                                WHERE a.attrelid = to_regclass('public.' || p_table) AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = '');
BEGIN
  EXECUTE format('SELECT to_jsonb(r) FROM public.%I r WHERE id = $1', p_table) INTO doc USING p_old;
  EXECUTE format('UPDATE public.%I SET is_superseded = true WHERE id = $1', p_table) USING p_old;
  EXECUTE format('INSERT INTO public.%1$I (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::public.%1$I, $1)', p_table, cols) USING doc || jsonb_build_object('id', p_new) || p_changes;
  EXECUTE format('UPDATE public.%I SET superseded_by = $2 WHERE id = $1', p_table) USING p_old, p_new;
END $$;
-- A plug gets a new row; the wires and ends on it come along.
CREATE FUNCTION public.renew_plug(p_code text, p_changes jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; old_plug uuid := (SELECT id FROM harness_endpoints WHERE code = p_code AND NOT is_superseded); new_plug uuid := gen_random_uuid(); new_id uuid;
BEGIN
  PERFORM renew('harness_endpoints', old_plug, new_plug, p_changes);
  FOR r IN SELECT c.id, c.from_endpoint_id = old_plug AS here FROM vehicle_custom_circuits c WHERE old_plug IN (c.from_endpoint_id, c.to_endpoint_id) AND NOT c.is_superseded LOOP
    new_id := gen_random_uuid();
    PERFORM renew('vehicle_custom_circuits', r.id, new_id, jsonb_build_object(CASE WHEN r.here THEN 'from_endpoint_id' ELSE 'to_endpoint_id' END, new_plug));
    UPDATE wire_termination_specs SET circuit_id = new_id WHERE circuit_id = r.id AND NOT is_superseded AND endpoint_id <> old_plug;
    PERFORM renew('wire_termination_specs', t.id, gen_random_uuid(), jsonb_build_object('circuit_id', new_id, 'endpoint_id', new_plug)) FROM wire_termination_specs t WHERE t.circuit_id = r.id AND NOT t.is_superseded;
  END LOOP;
END $$;
CREATE FUNCTION public.measure(p_measure text) RETURNS numeric LANGUAGE sql STABLE AS $$ SELECT numerator FROM v_harness_coverage WHERE vehicle_id = k('car') AND measure = p_measure $$;
CREATE FUNCTION public.piece(p_wire text) RETURNS harness_segments LANGUAGE sql STABLE AS $$
  SELECT s.* FROM harness_segments s JOIN vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id WHERE c.circuit_code = p_wire AND NOT s.is_superseded $$;
CREATE FUNCTION public.net_of(p_wire text) RETURNS text LANGUAGE sql STABLE AS $$ SELECT n.net_code FROM harness_nets n WHERE n.id = (piece(p_wire)).net_id AND NOT n.is_superseded $$;
CREATE FUNCTION public.route_of(p_wire text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg(l.landmark_code, '>' ORDER BY r.seq) FROM harness_routings r JOIN vehicle_harness_landmarks l ON l.id = r.landmark_id WHERE r.segment_id = (piece(p_wire)).id AND NOT r.is_superseded $$;

-- 0. The harness as it stands today, then the migration on it. ---------------------------------------------------------------------------
SELECT steps();
SELECT steps();
SELECT assert(route_of('W1') = 'B1>B2' AND net_of('W2') = 'GND-STUD' AND net_of('W4') = 'GND-STUD' AND measure('nets with protection') = 2, 'the invented harness folds as a real one');
\ir ../migrations/20261231143000_harness_boxes_by_unit.sql
SELECT steps();
SELECT assert(measure('nets with protection') = 2 AND measure('nets that join a supply to ground (must be 0)') = 0 AND route_of('W1') = 'B1>B2', 'what was right stays right');
SELECT all_derived() AS once \gset
SELECT steps();
SELECT assert(:'once' = all_derived(), 'a second run changes nothing');

-- 1. A concept wire has one piece, a candidate on a net of its own. ----------------------------------------------------------------------
SELECT assert((SELECT count(*) = 1 AND bool_and(s.design_status = 'candidate' AND s.from_termination_id IS NULL AND s.to_termination_id IS NULL) FROM harness_segments s
               WHERE s.vehicle_custom_circuit_id = k('wire RADIO') AND NOT s.is_superseded) AND net_of('RADIO') = 'RADIO', 'the radio has one piece');

-- 2. Which output a wire end lands on, for any box; the case of a round plug's contact counts. --------------------------------------------
BEGIN;
INSERT INTO device_pin_maps (device_family, device_model, connector_name, connector_type, pin_count, pin_number, pin_function, signal_type) VALUES
  ('pdm', 'PDM32', 'Connector_D', 'round', 8, 'D-B', 'Output 3', 'high_current_output'), ('pdm', 'PDM32', 'Connector_D', 'round', 8, 'D-b', 'Battery -', 'ground'),
  ('pdm', 'PDM32', 'Connector_D', 'round', 8, 'D-C', 'Output 4', 'high_current_output');
INSERT INTO pdm_units (id, vehicle_id, unit_name, model, channel_count) VALUES (k('box 2'), k('car'), 'Box 2', 'MoTeC PDM32', 32);
INSERT INTO pdm_channels (id, pdm_unit_id, channel_number, fuse_rating_amps) VALUES (k('out 3'), k('box 2'), 3, 30), (k('out 4'), k('box 2'), 4, 30);
INSERT INTO harness_endpoints (id, design_id, code, name, endpoint_type, design_status, topology_node_id) VALUES
  (k('plug PDM32-D'), k('design'), 'PDM32-D', 'round plug', 'power_distribution', 'decided', k('point REAR')), (k('plug LAMP'), k('design'), 'LAMP', 'lamp', 'actuator', 'decided', k('point PUMP-POINT'));
INSERT INTO vehicle_custom_circuits (id, overlay_id, circuit_code, circuit_name, system_category, wire_color, wire_gauge_awg, from_component, to_component, from_endpoint_id, to_endpoint_id, design_status) VALUES
  (k('wire W6'), k('overlay'), 'W6', 'Lamp supply', 'test', 'red', 14, 'PDM32:OUT3', 'Lamp', k('plug PDM32-D'), k('plug LAMP'), 'decided'),
  (k('wire W7'), k('overlay'), 'W7', 'Box minus', 'test', 'black', 14, 'Box 2', 'Ground stud', k('plug PDM32-D'), k('plug GND-STUD'), 'decided');
INSERT INTO wire_termination_specs (id, vehicle_id, circuit_id, endpoint_id, wire_code, endpoint_side, cavity) VALUES
  (k('end W6 PDM32-D'), k('car'), k('wire W6'), k('plug PDM32-D'), 'W6', 'source', 'B'), (k('end W6 LAMP'), k('car'), k('wire W6'), k('plug LAMP'), 'W6', 'device', '1'),
  (k('end W7 PDM32-D'), k('car'), k('wire W7'), k('plug PDM32-D'), 'W7', 'source', 'b'), (k('end W7 GND-STUD'), k('car'), k('wire W7'), k('plug GND-STUD'), 'W7', 'device', '1/4');
SELECT renew('wire_termination_specs', k('end W3 PDM30-A'), k('end W3 PDM30-A, two digits'), '{"cavity": "A02"}');
SELECT steps();
SELECT assert((SELECT string_agg(b.plug || ' ' || b.cavity || ' = ' || b.output_number, ', ' ORDER BY b.plug, b.cavity COLLATE "C") FROM v_harness_box_outputs b WHERE b.vehicle_id = k('car'))
              = 'PDM30-A A02 = 2, PDM30-A A1 = 1, PDM32-D B = 3', 'contact B is output 3, contact b is the minus, A02 is A2');
SELECT assert((SELECT n.protection_pdm_channel_id FROM harness_nets n WHERE n.id = (piece('W6')).net_id) = k('out 3'), 'a net behind a box no code names is protected by its output');
SELECT assert(measure('nets with protection') = 3 AND measure('nets that join a supply to ground (must be 0)') = 0, 'three protected nets, no short');
SELECT assert((SELECT agrees FROM v_harness_pdm_protection_check WHERE circuit_code = 'W6'), 'the check reads that box too');
-- the design says output 4, the wire sits on output 3
SAVEPOINT a;
UPDATE vehicle_custom_circuits SET from_component = 'PDM32:OUT4' WHERE circuit_code = 'W6';
SELECT steps();
SELECT assert(NOT (SELECT agrees FROM v_harness_pdm_protection_check WHERE circuit_code = 'W6') AND measure('PDM-fed wires not protected by the output the design names (must be 0)') = 1, 'a wire on another output than its design names is seen');
ROLLBACK TO a;
-- an output of that box on the ground stud
UPDATE wire_termination_specs SET cavity = 'C' WHERE id = k('end W7 PDM32-D');
SELECT steps();
SELECT assert(measure('nets that join a supply to ground (must be 0)') = 1, 'a supply of that box on a ground is a short');
ROLLBACK;

-- 3. A citation stays with what it says. -------------------------------------------------------------------------------------------------
BEGIN;
SELECT renew('wire_termination_specs', k('end W1 PUMP'), k('end W1 PUMP, other contact'), '{"terminal_contact_pn": "T-18", "terminal_contact_catalog_id": null}');
SELECT steps();
SELECT assert((SELECT string_agg(e.field, ', ') FROM harness_evidence e WHERE e.row_kind = 'termination' AND e.row_id = k('end W1 PUMP, other contact')) = 'cavity',
              'the citation of the old contact is not carried to an end with another; the one about its place is');
ROLLBACK;
BEGIN;
SELECT renew('wire_termination_specs', k('end W1 PUMP'), k('end W1 PUMP, again'), '{"notes": "checked"}');
SELECT steps();
SELECT assert((SELECT count(*) FROM harness_evidence e WHERE e.row_kind = 'termination' AND e.row_id = k('end W1 PUMP, again')) = 2, 'both are carried when the contact is the same');
ROLLBACK;

-- 4. A piece takes after its wire. -------------------------------------------------------------------------------------------------------
BEGIN;
UPDATE harness_segments SET design_status = 'contradicted', design_note = 'conflicts with a decision on SENSOR' WHERE id = (piece('W5')).id;
UPDATE harness_segments SET design_status = 'contradicted', design_note = 'conflicts with a decision on OLD-PLUG' WHERE id = (piece('W4')).id;
UPDATE harness_segments SET design_status = 'candidate' WHERE id = (piece('W2')).id;
UPDATE harness_segments SET build_state = 'cut' WHERE id = (piece('W3')).id;
UPDATE vehicle_custom_circuits SET wire_gauge_awg = 12, wire_color = 'blue' WHERE circuit_code IN ('W1', 'W3');
SELECT steps();
SELECT assert((piece('W1')).gauge_awg = 12 AND (piece('W1')).colour = 'blue', 'a piece not cut yet takes the size and colour of its wire');
SELECT assert((piece('W3')).gauge_awg = 16 AND (piece('W3')).colour = 'red', 'a cut piece stays what it is');
SELECT assert((piece('W2')).design_status = 'decided', 'a piece is decided when its wire is');
SELECT assert((piece('W5')).design_status = 'contradicted', 'a mark stays while the wire lands on the plug it names');
SELECT assert((piece('W4')).design_status = 'decided' AND (piece('W4')).design_note IS NULL, 'a mark goes when the wire lands elsewhere');
ROLLBACK;
BEGIN;
-- the wire goes back to being an idea: it keeps its piece, whose ends are unknown again
UPDATE vehicle_custom_circuits SET design_status = 'concept' WHERE id = k('wire W5');
UPDATE wire_termination_specs SET is_superseded = true WHERE circuit_id = k('wire W5');
SELECT steps();
SELECT assert((piece('W5')).id IS NOT NULL AND (piece('W5')).from_termination_id IS NULL AND (piece('W5')).to_termination_id IS NULL, 'an end that left the design is unknown again');
SELECT assert(measure('live segments on superseded legacy rows (must be 0)') = 0, 'no piece holds an end that stepped back');
ROLLBACK;

-- 5. A route never runs over a branch that left, and a piece that left has none. ---------------------------------------------------------
BEGIN;
UPDATE vehicle_harness_landmarks SET is_superseded = true WHERE id = k('branch B2');
UPDATE vehicle_custom_circuits SET is_superseded = true WHERE id = k('wire W3');
UPDATE wire_termination_specs SET is_superseded = true WHERE circuit_id = k('wire W3');
SELECT steps();
SELECT assert(route_of('W1') IS NULL AND route_of('W2') IS NULL AND route_of('W5') IS NULL AND route_of('W4') = 'B3>B4', 'the routes over the lost branch step back whole, the others stay');
SELECT assert(NOT EXISTS (SELECT 1 FROM harness_routings r JOIN harness_segments s ON s.id = r.segment_id WHERE NOT r.is_superseded AND s.is_superseded), 'a piece that left has no route');
-- another way round takes over
INSERT INTO vehicle_harness_landmarks (id, vehicle_id, landmark_code, distance_in, method, from_node_id, to_node_id) VALUES (k('branch B9'), k('car'), 'B9', 50, 'drawing 2', k('point REAR'), k('point PUMP-POINT'));
SELECT steps();
SELECT assert(route_of('W1') = 'B1>B9', 'a new branch takes them');
ROLLBACK;

-- 6. A net has at least one wire, and the name its wires give it. -------------------------------------------------------------------------
BEGIN;
UPDATE vehicle_custom_circuits SET is_superseded = true WHERE id = k('wire W5');
UPDATE wire_termination_specs SET is_superseded = true WHERE circuit_id = k('wire W5');
SELECT steps();
SELECT assert(NOT EXISTS (SELECT 1 FROM harness_nets n WHERE n.vehicle_id = k('car') AND NOT n.is_superseded AND NOT EXISTS (SELECT 1 FROM harness_segments s WHERE s.net_id = n.id AND NOT s.is_superseded)),
              'a net without a wire steps back');
SELECT assert(NOT EXISTS (SELECT 1 FROM harness_signals g WHERE g.vehicle_id = k('car') AND NOT g.is_superseded AND NOT EXISTS (SELECT 1 FROM harness_nets n WHERE n.signal_id = g.id AND NOT n.is_superseded)),
              'and its signal with it');
ROLLBACK;
BEGIN;
INSERT INTO harness_endpoints (id, design_id, code, name, endpoint_type, design_status, topology_node_id) VALUES (k('plug GND-NEW'), k('design'), 'GND-NEW', 'another stud', 'ground', 'decided', k('point STUD-POINT'));
UPDATE wire_termination_specs SET endpoint_id = k('plug GND-NEW') WHERE id IN (k('end W0 GND-STUD'), k('end W2 GND-STUD'), k('end W4 GND-STUD'));
UPDATE vehicle_custom_circuits SET to_endpoint_id = k('plug GND-NEW') WHERE id IN (k('wire W0'), k('wire W2'), k('wire W4'));
SELECT steps();
SELECT assert(net_of('W2') = 'GND-NEW' AND net_of('W4') = 'GND-NEW', 'a net takes the name of the stud its wires are on now');
-- the old stud comes back into use, and wants its name
UPDATE wire_termination_specs SET endpoint_id = k('plug GND-STUD') WHERE id = k('end W4 GND-STUD');
UPDATE vehicle_custom_circuits SET to_endpoint_id = k('plug GND-STUD') WHERE id = k('wire W4');
SELECT steps();
SELECT assert(net_of('W2') = 'GND-NEW' AND net_of('W4') = 'GND-STUD', 'each stud has its own net, and the name was free');
ROLLBACK;

-- 7. A piece carries the open options of the plugs it lands on, and only those. ----------------------------------------------------------
SELECT assert((SELECT count(*) FROM wiring_decision_links l WHERE l.segment_id = (piece('W4')).id) = 1, 'W4 hangs on the open question about the fan');
BEGIN;
INSERT INTO harness_endpoints (id, design_id, code, name, endpoint_type, design_status, topology_node_id) VALUES (k('plug OTHER'), k('design'), 'OTHER', 'other', 'actuator', 'decided', k('point PUMP-POINT'));
INSERT INTO wiring_decision_links (decision_id, relation, segment_id, source) VALUES (k('decision pump-size'), 'coupled_with', (piece('W4')).id, 'said by a person');
UPDATE wire_termination_specs SET endpoint_id = k('plug OTHER') WHERE id = k('end W4 FAN');
UPDATE vehicle_custom_circuits SET from_endpoint_id = k('plug OTHER') WHERE id = k('wire W4');
SELECT steps();
SELECT assert((SELECT string_agg(l.source, ', ') FROM wiring_decision_links l WHERE l.segment_id = (piece('W4')).id) = 'said by a person', 'the derived link goes with the plug, a link somebody made stays');
SELECT assert((SELECT count(*) FROM wiring_decision_links l WHERE l.segment_id = (piece('W3')).id) = 1, 'the wire still on the fan keeps its link');
ROLLBACK;

-- 8. A replaced plug hands on what was said of it. ---------------------------------------------------------------------------------------
BEGIN;
SELECT renew_plug('PUMP', '{"notes": "drawn again"}');
SELECT renew_plug('FAN', '{"part_number": "PLUG-9"}');
SELECT steps();
SELECT assert(EXISTS (SELECT 1 FROM harness_evidence h JOIN harness_endpoints e ON e.id = h.row_id WHERE h.row_kind = 'endpoint' AND e.code = 'PUMP' AND NOT e.is_superseded AND h.observation_id = k('cite plug')),
              'the same part under the same code keeps its citation');
SELECT assert(EXISTS (SELECT 1 FROM wiring_decision_links l JOIN harness_endpoints e ON e.id = l.endpoint_id WHERE e.code = 'FAN' AND NOT e.is_superseded AND l.decision_id = k('decision fan-side')),
              'the open question goes on with the new plug, whatever its part');
SELECT assert(EXISTS (SELECT 1 FROM wiring_decision_links WHERE endpoint_id = k('plug FAN')) AND EXISTS (SELECT 1 FROM harness_evidence WHERE row_id = k('plug PUMP')), 'the old rows stay where they were');
SELECT all_derived() AS once \gset
SELECT steps();
SELECT assert(:'once' = all_derived(), 'and a second run adds nothing');
ROLLBACK;
BEGIN;
SELECT renew_plug('PUMP', '{"part_number": "PLUG-9"}');
UPDATE wiring_decisions SET is_superseded = true WHERE id = k('decision fan-side');
SELECT renew_plug('FAN', '{"notes": "drawn again"}');
SELECT steps();
SELECT assert(NOT EXISTS (SELECT 1 FROM harness_evidence h JOIN harness_endpoints e ON e.id = h.row_id WHERE h.row_kind = 'endpoint' AND e.code = 'PUMP' AND NOT e.is_superseded), 'another part does not inherit the citation');
SELECT assert(NOT EXISTS (SELECT 1 FROM wiring_decision_links l JOIN harness_endpoints e ON e.id = l.endpoint_id WHERE e.code = 'FAN' AND NOT e.is_superseded), 'a question that was dropped is not carried');
ROLLBACK;

-- 9. A question may be put off, and nothing else is new. ----------------------------------------------------------------------------------
BEGIN;
UPDATE wiring_decisions SET work_status = 'deferred' WHERE slug = 'fan-side';
SELECT assert((SELECT work_status FROM wiring_decisions WHERE slug = 'fan-side') = 'deferred', 'put off');
SELECT must_fail($q$UPDATE wiring_decisions SET work_status = 'later' WHERE slug = 'fan-side'$q$, '23514');
ROLLBACK;

-- 10. Who may do what. -------------------------------------------------------------------------------------------------------------------
SELECT assert(NOT has_function_privilege('anon', 'public.carry_harness_plug_facts(uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.carry_harness_plug_facts(uuid)', 'EXECUTE')
              AND has_function_privilege('service_role', 'public.carry_harness_plug_facts(uuid)', 'EXECUTE'), 'only the service writes');
SET ROLE anon;
SELECT assert((SELECT count(*) FROM public.v_harness_box_outputs) = 2, 'a visitor reads which outputs are used');
RESET ROLE;
SELECT assert(NOT has_table_privilege('anon', 'public.v_harness_box_outputs', 'INSERT, UPDATE, DELETE') AND NOT has_table_privilege('authenticated', 'public.v_harness_box_outputs', 'INSERT, UPDATE, DELETE'), 'and changes nothing');

-- 11. Undo, and again. -------------------------------------------------------------------------------------------------------------------
\ir ../rollbacks/20261231143000_harness_boxes_by_unit_down.sql
SELECT assert(to_regclass('public.v_harness_box_outputs') IS NULL AND to_regprocedure('public.carry_harness_plug_facts(uuid)') IS NULL AND measure('nets with protection') = 2, 'as it was');
\ir ../migrations/20261231143000_harness_boxes_by_unit.sql
-- a body somebody else has changed since is not overwritten
\ir ../rollbacks/20261231143000_harness_boxes_by_unit_down.sql
\set guard `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/migrations/20261231143000_harness_boxes_by_unit.sql`
SELECT assert(length(:'guard') > 500, 'the guard was read (run this from the repo root)');
CREATE FUNCTION public.run_text(p text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN EXECUTE p; END $$;
SELECT run_text(:'guard');
CREATE OR REPLACE FUNCTION public.key_harness_segments(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
SELECT must_fail(:'guard', '55000');

\echo 'harness boxes by unit: contract PASS'
