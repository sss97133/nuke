-- An invented car with a small harness, on the shapes of harness_live_20261231.sql: a battery, one power box, a pump and a fan that share a ground stud,
-- a sensor, and a radio that is only an idea. k('name') is the id of the thing with that name.
CREATE FUNCTION public.k(text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5($1)::uuid $$;
CREATE FUNCTION public.assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'broken: %', p_what; END IF; END $$;
CREATE FUNCTION public.must_fail(p_sql text, p_state text DEFAULT NULL) RETURNS text LANGUAGE plpgsql AS $$
DECLARE state_ text; said text;
BEGIN
  BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS state_ = RETURNED_SQLSTATE, said = MESSAGE_TEXT; END;
  IF state_ IS NULL OR state_ IS DISTINCT FROM coalesce(p_state, state_) THEN RAISE EXCEPTION 'broken: % gave %, wanted %', p_sql, coalesce(state_ || ' ' || said, 'no error'), coalesce(p_state, 'an error'); END IF;
  RETURN said;
END $$;
INSERT INTO auth.users VALUES (k('person'), 'a@example.com'), (k('stranger'), 'b@example.com');
INSERT INTO public.vehicles (id, is_public, user_id, year, make, model) VALUES (k('car'), true, k('person'), 1970, 'Test', 'Car'), (k('other car'), true, k('stranger'), 1971, 'Test', 'Other');
INSERT INTO public.harness_designs (id, vehicle_id, user_id, name) VALUES (k('design'), k('car'), k('person'), 'small'), (k('other design'), k('other car'), k('stranger'), 'other');
INSERT INTO public.vehicle_wiring_overlays (id, vehicle_id, factory_generation, wiring_tier) VALUES (k('overlay'), k('car'), 'test', 'test'), (k('other overlay'), k('other car'), 'test', 'test');

INSERT INTO public.catalog_parts (id, part_number, name, manufacturer) VALUES
  (k('part T-14'), 'T-14', 'Contact, 14 to 16 AWG', 'Maker A'), (k('part T-18'), 'T-18', 'Contact, 18 to 20 AWG', 'Maker A'), (k('part S-1'), 'S-1', 'Wire seal', 'Maker A'),
  (k('part TOOL-1'), 'TOOL-1', 'Crimper', 'Maker B'), (k('part JOINT-1'), 'JOINT-1', 'Splice', 'Maker B'), (k('part RING-1'), 'RING-1', 'Ring, 1/4 in', 'Maker A');
INSERT INTO public.device_pin_maps (device_family, device_model, connector_name, connector_type, pin_count, pin_number, pin_function, signal_type) VALUES
  ('pdm', 'PDM30', 'Connector_A', 'superseal_34', 34, 'A1', 'OUT1', 'high_current_output'), ('pdm', 'PDM30', 'Connector_A', 'superseal_34', 34, 'A2', 'OUT2', 'high_current_output'), ('pdm', 'PDM30', 'Connector_A', 'superseal_34', 34, 'A3', 'DIG1', 'switch_input');
INSERT INTO public.pdm_units (id, vehicle_id, unit_name, model, channel_count) VALUES (k('box'), k('car'), 'Box 1', 'MoTeC PDM30', 30), (k('other box'), k('other car'), 'Box 1', 'MoTeC PDM30', 30);
INSERT INTO public.pdm_channels (id, pdm_unit_id, channel_number, channel_group_name, fuse_rating_amps) VALUES (k('out 1'), k('box'), 1, 'OUT1', 20), (k('out 2'), k('box'), 2, 'OUT2', 8), (k('other out 1'), k('other box'), 1, 'OUT1', 5);

INSERT INTO public.harness_topology_nodes (id, vehicle_id, node_code, kind, pos_x_m, pos_y_m, pos_z_m, source, method, observed_at, trust)
SELECT k('point ' || c), k('car'), c, kind, x, 0, 0, 'drawing 1', 'test', '2026-01-01', 'T3'
FROM (VALUES ('CAB', 'device', 0.0), ('REAR', 'breakout', 1.0), ('PUMP-POINT', 'device', 2.0), ('FAN-POINT', 'device', -1.0), ('STUD-POINT', 'ground', 0.3), ('BATTERY-POINT', 'device', -0.5)) v(c, kind, x);
INSERT INTO public.vehicle_harness_landmarks (id, vehicle_id, landmark_code, description, distance_in, method, from_node_id, to_node_id, derived_on, derived_by)
SELECT k('branch ' || c), k('car'), c, c, inches, 'drawing 1', k('point ' || a), k('point ' || b), '2026-01-01', 'test'
FROM (VALUES ('B1', 40.0, 'CAB', 'REAR'), ('B2', 40.0, 'REAR', 'PUMP-POINT'), ('B3', 40.0, 'CAB', 'FAN-POINT'), ('B4', 12.0, 'CAB', 'STUD-POINT'), ('B5', 30.0, 'STUD-POINT', 'BATTERY-POINT')) v(c, inches, a, b);

INSERT INTO public.vehicle_build_manifest (id, vehicle_id, device_name, device_category, status, evidence_level, purchased) VALUES
  (k('parts row pump'), k('car'), 'Fuel pump', 'fuel', 'identified', 'assumed', false), (k('parts row fan'), k('car'), 'Fan', 'cooling', 'identified', 'assumed', false);
INSERT INTO public.harness_endpoints (id, design_id, code, name, endpoint_type, family, harness_section, part_number, design_status, work_status, topology_node_id, notes, source, method, observed_at, trust)
SELECT k('plug ' || c), k('design'), c, c, kind, family, 'engine', part, 'decided', 'open', k('point ' || p), 'as drawn', 'sheet 1', 'test', '2026-01-01', 'T3'
FROM (VALUES ('PDM30-A', 'power_distribution', 'ssc', '4-1437290-0', 'CAB'), ('PUMP', 'actuator', 'gt150', 'PLUG-2', 'PUMP-POINT'), ('FAN', 'actuator', 'gt150', 'PLUG-2', 'FAN-POINT'),
             ('SENSOR', 'sensor', 'gt150', 'PLUG-3', 'PUMP-POINT'), ('GND-STUD', 'ground', 'ring_small', NULL, 'STUD-POINT'), ('BATTERY', 'power_source', 'lug', NULL, 'BATTERY-POINT')) v(c, kind, family, part, p);

INSERT INTO public.vehicle_custom_circuits (id, overlay_id, circuit_code, circuit_name, system_category, wire_color, wire_gauge_awg, wire_type, from_component, to_component,
  from_endpoint_id, to_endpoint_id, from_cavity, to_cavity, planned_length_ft, planned_length_kind, design_status, harness_section, source, method, observed_at, trust)
SELECT k('wire ' || c), k('overlay'), c, name, 'test', colour, awg, 'M22759/16', a_name, b_name, k('plug ' || a), k('plug ' || b), a_cav, b_cav, ft, 'estimate', 'decided', 'engine', 'sheet 1', 'test', '2026-01-01', 'T3'
FROM (VALUES ('W0', 'Battery minus', 'black', 2, 'Battery', 'Ground stud', 'BATTERY', '- post', 'GND-STUD', '1/4', 4.0),
             ('W1', 'Pump supply', 'red', 14, 'PDM30:OUT1', 'Pump', 'PDM30-A', 'A1', 'PUMP', '1', 9.0), ('W2', 'Pump ground', 'black', 14, 'Pump', 'Ground stud', 'PUMP', '2', 'GND-STUD', '1/4', 8.0),
             ('W3', 'Fan supply', 'red', 16, 'PDM30:OUT2', 'Fan', 'PDM30-A', 'A2', 'FAN', '1', 4.0), ('W4', 'Fan ground', 'black', 16, 'Fan', 'Ground stud', 'FAN', '2', 'GND-STUD', '1/4', 5.0),
             ('W5', 'Pressure', 'white', 20, 'Sensor', 'PDM30:DIG1', 'SENSOR', '1', 'PDM30-A', 'A3', 9.0))
  v(c, name, colour, awg, a_name, b_name, a, a_cav, b, b_cav, ft);
INSERT INTO public.vehicle_custom_circuits (id, overlay_id, circuit_code, circuit_name, system_category, wire_color, wire_gauge_awg, from_component, to_component, design_status, source, observed_at, trust)
VALUES (k('wire RADIO'), k('overlay'), 'RADIO', 'Radio supply', 'test', 'red', 18, 'a fuse', 'the radio', 'concept', 'an idea', '2026-01-01', 'T3');
INSERT INTO public.wire_termination_specs (id, vehicle_id, circuit_id, endpoint_id, wire_code, wire_number, endpoint_side, cavity, connector_family, terminal_contact_pn, pin_seal_pn, source, method, observed_at, trust)
SELECT k('end ' || w || ' ' || p), k('car'), k('wire ' || w), k('plug ' || p), w, NULL, side, cav, family, pn, CASE WHEN family = 'gt150' THEN 'S-1' END, 'sheet 1', 'test', '2026-01-01', 'T3'
FROM (VALUES ('W0', 'BATTERY', 'source', '- post', 'lug', NULL), ('W0', 'GND-STUD', 'device', '1/4', 'lug', NULL),
             ('W1', 'PDM30-A', 'source', 'A1', 'ssc', 'T-14'), ('W1', 'PUMP', 'device', '1', 'gt150', 'T-14'), ('W2', 'PUMP', 'source', '2', 'gt150', 'T-14'), ('W2', 'GND-STUD', 'device', '1/4', 'ring_small', 'RING-1'),
             ('W3', 'PDM30-A', 'source', 'A2', 'ssc', 'T-14'), ('W3', 'FAN', 'device', '1', 'gt150', 'T-14'), ('W4', 'FAN', 'source', '2', 'gt150', 'T-14'), ('W4', 'GND-STUD', 'device', '1/4', 'ring_small', 'RING-1'),
             ('W5', 'SENSOR', 'source', '1', 'gt150', 'T-18'), ('W5', 'PDM30-A', 'device', 'A3', 'ssc', 'T-18')) v(w, p, side, cav, family, pn);
UPDATE public.wire_termination_specs SET crimp_tool_pn = 'TOOL-1, die 5', crimp_tool_catalog_id = (SELECT id FROM public.catalog_parts WHERE part_number = 'TOOL-1') WHERE id = k('end W1 PUMP');
INSERT INTO public.wiring_decisions (id, vehicle_id, slug, decided_on, subject, chosen, status, decision_kind, work_status, receipt_path, source, method, observed_at, trust) VALUES
  (k('decision fan-side'), k('car'), 'fan-side', NULL, 'Which side the fan sits', '', 'open', 'placement', 'open', 'none', 'sheet 1', 'test', '2026-01-01', 'T3'),
  (k('decision pump-size'), k('car'), 'pump-size', '2026-01-01', 'Size of the pump wires', '14 AWG', 'decided', 'part_choice', 'decided', 'none', 'sheet 1', 'test', '2026-01-01', 'T3');
INSERT INTO public.wiring_decision_links (decision_id, relation, endpoint_id, note, source, trust) VALUES (k('decision fan-side'), 'coupled_with', k('plug FAN'), 'it decides where the plug hangs', 'sheet 1', 'T3');
INSERT INTO public.vehicle_observations (id, vehicle_id, content_text) VALUES
  (k('cite plug'), k('car'), 'Maker A catalogue: PLUG-2 is the mating plug of the pump.'), (k('cite contact'), k('car'), 'Maker A catalogue: contact T-14 takes 14 to 16 AWG.'), (k('cite place'), k('car'), 'The pump''s contact 1 is its supply.');
INSERT INTO public.harness_evidence (vehicle_id, observation_id, row_kind, row_id, field, relation) VALUES
  (k('car'), k('cite plug'), 'endpoint', k('plug PUMP'), 'part_number', 'supports'),
  (k('car'), k('cite contact'), 'termination', k('end W1 PUMP'), 'terminal_contact_pn', 'supports'), (k('car'), k('cite place'), 'termination', k('end W1 PUMP'), 'cavity', 'supports');
