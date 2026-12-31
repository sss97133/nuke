-- What a chat changes on a car's harness: every value with its source, entered as one step, each row naming the chat that made it, and taken back as one step.
--
-- WHY (Skylar, 2026-12-30): "its the provenance foundation for all chats that ever reference the vehicle". 20261231083000 put the chats on the car.
-- What they found out still ended in files. The only way from there into the harness was docs/wiring/calc-data/load_map_rows.py: some twenty calls, one after
-- the other, from a list kept in a file. A run that broke off left the harness half changed, no row said which chat it came from, and nothing could be undone.
--
-- SHAPE
--   agent_chat_changes          one line per row and value: what it was, what it becomes, the source, why, and the row it made. It starts as a proposal.
--   agent_chat_change_targets   the tables a chat may change, as rule rows: which columns, in which order, and what happens to the old row.
--   chat_id                     on plugs, wires, wire ends, points, branches, boxes, outputs, decisions, parts and open points: the chat that made or changed the row.
--   chat_changes_land(chat, car, lines)          the computer brings a chat's list. Nothing on the harness moves.
--   chat_changes_enter(chat, car, rehearse)      all lines or none. A rehearsal does the same work, says what came of it, and undoes it. That is the default.
--   chat_changes_take_back(chat, car, rehearse)  the chat's last entering, backwards.
--   chat_changes(chat)                           the list, for the person whose chat it is.
--   harness_refold(car, splices)                 every derived step in its order, with its time. It was a list of calls in the loader.
--
-- RULES
--   A line names the value it found. If the record says something else by now, nothing is entered and the line says what the record says.
--   Plugs, wires and wire ends are never written over: the old row steps back and names the new one. Rows that name a replaced row come along.
--   A row that several new ones replace names none of them; its line holds their codes.
--   Points, branches, boxes, outputs, decisions and parts keep one row for good (their codes are unique over time); the old value stays in the line.
--   A line that says bought, installed or proven waits until it names a paper, a receipt or a photo of that car. Any line can wait for something, and says for what.
--   A decision at T1 is the owner's own (20260927030100). To add one, or to change or retire one that is decided, a line names the message in which the owner said so, or a
--   paper or photo of that car. An agent's note about what the owner wants is not that.
--   Nothing is entered that raises one of the scoreboard's "must be 0" counts, or leaves a live row naming a row that stepped back.
--   What a chat retired stays retired: a loader that works from an older list is refused, and so is a write that puts a chat's row aside.
--   Taking back goes forward too: a fresh copy of the old row takes the place of the chat's row. It is refused when a later change stands on it.
--   Row source stays the source of the value. The chat is only in chat_id.
-- Not here: a citation row for each new part number (harness_evidence). done_check chat-wire-ends-cited counts them.
-- Next, on the same lines: the person enters them with one tap in the chat.
-- Contract: supabase/sql/test_agent_chat_changes.sql. Undo: supabase/rollbacks/20261231143500_agent_chat_changes_down.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- 0. The lines first, alone: their key needs vehicles still for a moment.
-- guardrail-allow(center-key-fk): agent_chat_changes.vehicle_id: keyed to vehicles (id) right below, with short lock waits
BEGIN;
CREATE TABLE IF NOT EXISTS public.agent_chat_changes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL,
  vehicle_id uuid NOT NULL,
  n integer CHECK (n > 0),
  piece text CHECK (length(piece) <= 60),
  table_name text NOT NULL,
  act text NOT NULL CHECK (act IN ('set', 'add', 'retire', 'follow')),
  row_code text,
  field text,
  was jsonb,
  becomes jsonb,
  source text,
  why text,
  witness uuid,
  needs text,
  state text NOT NULL DEFAULT 'proposed' CHECK (state IN ('proposed', 'already', 'entered', 'taken_back')),
  refused text,
  old_row_id uuid,
  new_row_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  entered_at timestamptz,
  taken_back_at timestamptz,
  CHECK ((act = 'set') = (field IS NOT NULL)),
  CHECK (act = 'follow' OR source IS NOT NULL),
  CHECK (state NOT IN ('entered', 'taken_back') OR entered_at IS NOT NULL),
  CHECK ((state = 'taken_back') = (taken_back_at IS NOT NULL)),
  CHECK (needs IS NULL OR state = 'proposed'));
CREATE INDEX IF NOT EXISTS agent_chat_changes_chat ON public.agent_chat_changes (chat_id, vehicle_id, state, n);
CREATE INDEX IF NOT EXISTS agent_chat_changes_car ON public.agent_chat_changes (vehicle_id, table_name, row_code) WHERE state = 'entered';
CREATE INDEX IF NOT EXISTS agent_chat_changes_row ON public.agent_chat_changes (new_row_id) WHERE new_row_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS agent_chat_changes_table ON public.agent_chat_changes (table_name);
ALTER TABLE public.agent_chat_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_chat_changes FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.agent_chat_changes TO service_role;
COMMIT;
-- Every write to vehicles waits while the key goes on: at most 2 s a try, then 2 s for them to pass, 20 tries. The table is empty here, so nothing is read.
SET statement_timeout = '100s';
DO $key$
BEGIN
  FOR i IN 1..20 LOOP
    EXIT WHEN EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'agent_chat_changes_vehicle_id_fkey');
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.agent_chat_changes ADD CONSTRAINT agent_chat_changes_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE CASCADE;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $key$;
SET statement_timeout = '30s';

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- 1. Which chat made a row.
ALTER TABLE public.harness_endpoints ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_custom_circuits ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.wire_termination_specs ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.harness_topology_nodes ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_harness_landmarks ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.pdm_units ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.pdm_channels ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.wiring_decisions ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_build_manifest ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
ALTER TABLE public.wiring_design_issues ADD COLUMN chat_id uuid REFERENCES public.agent_chats(id) ON DELETE SET NULL;
CREATE INDEX harness_endpoints_chat ON public.harness_endpoints (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX vehicle_custom_circuits_chat ON public.vehicle_custom_circuits (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX wire_termination_specs_chat ON public.wire_termination_specs (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX harness_topology_nodes_chat ON public.harness_topology_nodes (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX vehicle_harness_landmarks_chat ON public.vehicle_harness_landmarks (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX pdm_units_chat ON public.pdm_units (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX pdm_channels_chat ON public.pdm_channels (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX wiring_decisions_chat ON public.wiring_decisions (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX vehicle_build_manifest_chat ON public.vehicle_build_manifest (chat_id) WHERE chat_id IS NOT NULL;
CREATE INDEX wiring_design_issues_chat ON public.wiring_design_issues (chat_id) WHERE chat_id IS NOT NULL;
COMMENT ON COLUMN public.harness_endpoints.chat_id IS 'The agent_chats row whose change made this row. Null: no chat did, or the row only came along with a neighbour.';
COMMENT ON COLUMN public.vehicle_custom_circuits.chat_id IS 'The agent_chats row whose change made this row. Null: no chat did, or the row only came along with a plug.';
COMMENT ON COLUMN public.wire_termination_specs.chat_id IS 'The agent_chats row whose change made this row. Null: no chat did, or the row only came along with its wire or plug.';
COMMENT ON COLUMN public.harness_topology_nodes.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.vehicle_harness_landmarks.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.pdm_units.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.pdm_channels.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.wiring_decisions.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.vehicle_build_manifest.chat_id IS 'The agent_chats row that last changed this row. Its lines are in agent_chat_changes.';
COMMENT ON COLUMN public.wiring_design_issues.chat_id IS 'The agent_chats row that raised this point.';

-- 2. What a chat may change, and how.
CREATE TABLE public.agent_chat_change_targets (
  table_name text PRIMARY KEY,
  place smallint NOT NULL UNIQUE,
  way text NOT NULL CHECK (way IN ('library', 'in_place', 'copy', 'insert', 'list')),
  history boolean NOT NULL,
  acts text[] NOT NULL CHECK (acts <@ ARRAY['set', 'add', 'retire']),
  code_column text,
  car_column text,
  car_table text,
  one_of text[],
  may_set text[] NOT NULL,
  refs jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(refs) = 'object'),
  clears jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(clears) = 'object'),
  CHECK (way <> 'library' OR one_of IS NOT NULL),
  CHECK (way = 'library' OR car_column IS NOT NULL));
COMMENT ON TABLE public.agent_chat_change_targets IS 'The tables a chat may change on a car, one rule row each. Read by chat_changes_land, chat_changes_enter and chat_changes_take_back. A table or column that is not here is not open to a chat.';
COMMENT ON COLUMN public.agent_chat_change_targets.place IS 'Order of entering: a table comes after the tables it names.';
COMMENT ON COLUMN public.agent_chat_change_targets.way IS 'library: shared by all cars, added when absent and never taken back. in_place: one row for good, the old value stays in the line. copy: the old row steps back and a new one takes its place. insert: a new row each time. list: the whole list is loaded again.';
COMMENT ON COLUMN public.agent_chat_change_targets.history IS 'The table has is_superseded and superseded_by.';
COMMENT ON COLUMN public.agent_chat_change_targets.code_column IS 'The column whose value is the row''s name in a line. Null: a line names the row by its id.';
COMMENT ON COLUMN public.agent_chat_change_targets.car_column IS 'How the row belongs to a car: vehicle_id, or the key of the parent in car_table.';
COMMENT ON COLUMN public.agent_chat_change_targets.car_table IS 'The parent whose vehicle_id is the car. Null: car_column is the car itself.';
COMMENT ON COLUMN public.agent_chat_change_targets.one_of IS 'library: the columns that make two rows the same thing.';
COMMENT ON COLUMN public.agent_chat_change_targets.refs IS 'Column -> the table it names. In a line such a column carries the code of the row, or its id.';
COMMENT ON COLUMN public.agent_chat_change_targets.clears IS 'Column -> columns that are derived from it and are emptied when it changes; "*" for any change.';
INSERT INTO public.agent_chat_change_targets (table_name, place, way, history, acts, code_column, car_column, car_table, one_of, may_set, refs, clears) VALUES
  ('catalog_parts', 1, 'library', false, '{add}', 'part_number', NULL, NULL, '{part_number,manufacturer}',
   '{part_number,name,description,manufacturer,category,subcategory,supplier_url,product_image_url,weight_lbs}', '{}', '{}'),
  ('device_pin_maps', 2, 'library', false, '{add}', NULL, NULL, NULL, '{device_model,connector_name,pin_number,firmware_version}',
   '{device_family,device_model,firmware_version,connector_name,connector_type,pin_count,pin_number,pin_function,signal_type,max_current_amps,default_wire_gauge_awg,typical_connection,notes,source_document}', '{}', '{}'),
  ('pdm_units', 3, 'in_place', false, '{set,add}', 'unit_name', 'vehicle_id', NULL, NULL, '{unit_name,model,channel_count,rated_amps,notes}', '{}', '{}'),
  ('pdm_channels', 4, 'in_place', false, '{set,add}', NULL, 'pdm_unit_id', 'pdm_units', NULL,
   '{pdm_unit_id,channel_number,channel_group_name,fuse_rating_amps,trigger_logic,notes,max_current_setting_a,load_a,setting_status,setting_basis,setting_loads,setting_source,setting_observed_at}',
   '{"pdm_unit_id": "pdm_units"}', '{}'),
  ('harness_topology_nodes', 5, 'in_place', true, '{set,add,retire}', 'node_code', 'vehicle_id', NULL, NULL,
   '{node_code,kind,pos_x_m,pos_y_m,pos_z_m,pos_source,source,method,observed_at,trust}', '{}', '{}'),
  ('vehicle_harness_landmarks', 6, 'in_place', true, '{set,add,retire}', 'landmark_code', 'vehicle_id', NULL, NULL,
   '{landmark_code,description,distance_in,method,from_node_id,to_node_id,polyline_m,derived_on,derived_by,source_file,assumptions,notes}',
   '{"from_node_id": "harness_topology_nodes", "to_node_id": "harness_topology_nodes"}', '{}'),
  ('vehicle_build_manifest', 7, 'in_place', false, '{set,add}', NULL, 'vehicle_id', NULL, NULL,
   '{device_name,device_category,manufacturer,model_number,part_number,product_image_url,pin_count,connector_type,power_draw_amps,location_zone,purchased,status,evidence_level,harness_relevant,integration_decision,notes}', '{}', '{}'),
  ('harness_endpoints', 8, 'copy', true, '{set,add,retire}', 'code', 'design_id', 'harness_designs', NULL,
   '{code,name,endpoint_type,family,harness_section,location_zone,connector_type,pin_count,part_number,design_status,work_status,voltage,is_switched,is_required,manifest_device_id,mates_with_endpoint_id,topology_node_id,pos_x_m,pos_y_m,pos_z_m,pos_source,node_kind,node_kind_basis,notes,source,method,observed_at,trust}',
   '{"mates_with_endpoint_id": "harness_endpoints", "topology_node_id": "harness_topology_nodes", "manifest_device_id": "vehicle_build_manifest"}',
   '{"part_number": ["catalog_part_id"], "*": ["checks", "checks_version", "checked_at"]}'),
  ('vehicle_custom_circuits', 9, 'copy', true, '{set,add,retire}', 'circuit_code', 'overlay_id', 'vehicle_wiring_overlays', NULL,
   '{circuit_code,circuit_name,system_category,harness_section,wire_gauge_awg,wire_type,wire_color,is_shielded,from_endpoint_id,from_cavity,from_component,to_endpoint_id,to_cavity,to_component,planned_length_ft,planned_length_kind,planned_length_basis,routing_description,design_status,notes,source,method,observed_at,trust}',
   '{"from_endpoint_id": "harness_endpoints", "to_endpoint_id": "harness_endpoints"}', '{"*": ["checks", "checks_version", "checked_at"]}'),
  ('wire_termination_specs', 10, 'copy', true, '{set,add,retire}', NULL, 'vehicle_id', NULL, NULL,
   '{circuit_id,endpoint_id,wire_code,endpoint_side,cavity,cavity_layout_id,connector_family,connector_housing_pn,contact_gender,terminal_contact_pn,terminal_contact_catalog_id,pin_seal_pn,pin_seal_catalog_id,wedge_lock_pn,wedge_lock_catalog_id,crimp_tool_pn,crimp_tool_catalog_id,qty_needed,label_text,notes,source,method,observed_at,trust}',
   '{"circuit_id": "vehicle_custom_circuits", "endpoint_id": "harness_endpoints", "terminal_contact_catalog_id": "catalog_parts", "pin_seal_catalog_id": "catalog_parts", "wedge_lock_catalog_id": "catalog_parts", "crimp_tool_catalog_id": "catalog_parts"}',
   '{"terminal_contact_pn": ["terminal_contact_catalog_id"], "pin_seal_pn": ["pin_seal_catalog_id"], "wedge_lock_pn": ["wedge_lock_catalog_id"], "crimp_tool_pn": ["crimp_tool_catalog_id"], "cavity": ["cavity_layout_id"], "endpoint_id": ["cavity_layout_id"]}'),
  ('harness_splices', 11, 'list', true, '{set}', NULL, 'vehicle_id', NULL, NULL, '{list}', '{}', '{}'),
  ('harness_segments', 14, 'list', true, '{}', NULL, 'vehicle_id', NULL, NULL, '{}', '{}', '{}'),  -- derived; only the conflict marks on its pieces are kept with a change
  ('wiring_decisions', 12, 'in_place', true, '{set,add,retire}', 'slug', 'vehicle_id', NULL, NULL,
   '{slug,decided_on,subject,chosen,change_type,scope,status,source,supersedes,receipt_path,decision_kind,work_status,assignee,method,observed_at,trust}', '{}', '{}'),
  ('wiring_design_issues', 13, 'insert', false, '{add}', NULL, 'vehicle_id', NULL, NULL,
   '{severity,category,device_name,description,source_document,resolution,resolved}', '{}', '{}');

-- 3. The lines name their table's rule.
ALTER TABLE public.agent_chat_changes ADD CONSTRAINT agent_chat_changes_table_name_fkey FOREIGN KEY (table_name) REFERENCES public.agent_chat_change_targets (table_name);
COMMENT ON TABLE public.agent_chat_changes IS 'What a chat changes on a car, one line per row and value, from proposal to entered to taken back. Written by chat_changes_land, chat_changes_enter and chat_changes_take_back; read by the chat''s person through chat_changes.';
COMMENT ON COLUMN public.agent_chat_changes.piece IS 'The part of the chat''s work the line belongs to, for example a sheet.';
COMMENT ON COLUMN public.agent_chat_changes.act IS 'set: one value of a row. add: a new row (becomes holds it whole). retire: a row leaves the design (becomes: the code of the row that takes over, a list of codes when several do, or nothing). follow: a row that was copied only because a row it names was replaced.';
COMMENT ON COLUMN public.agent_chat_changes.row_code IS 'The row as the chat calls it: a plug, wire, point or decision code, or a wire end as wire @ plug.';
COMMENT ON COLUMN public.agent_chat_changes.was IS 'The value the chat found. Entering refuses the line when the record says something else.';
COMMENT ON COLUMN public.agent_chat_changes.witness IS 'For a line that says bought, installed or proven: the paper, receipt, photo or observation of that car that shows it. For a decision at T1, the person''s own: one of those, or the message (agent_chat_turns) in which the person said so.';
COMMENT ON COLUMN public.agent_chat_changes.needs IS 'What the line waits for. A waiting line is not entered.';
COMMENT ON COLUMN public.agent_chat_changes.refused IS 'Why the last try did not enter it.';
ALTER TABLE public.agent_chat_change_targets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_chat_change_targets FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.agent_chat_change_targets TO service_role;

-- 4. Reading the harness.
CREATE FUNCTION public._chat_may_change(p_chat uuid, p_vehicle uuid) RETURNS void
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM agent_chats k JOIN agent_chat_cars a ON a.chat_id = k.id
                 WHERE k.id = p_chat AND a.vehicle_id = p_vehicle AND a.about AND vehicle_user_has_access(p_vehicle, k.user_id)) THEN
    RAISE EXCEPTION 'This chat is not about this car, or its person may not change it' USING ERRCODE = '42501';
  END IF;
END $$;
COMMENT ON FUNCTION public._chat_may_change(uuid, uuid) IS 'Refuses unless the chat is about the car and its person has access to the car.';

-- The splices as the loader takes them, from the rows. A wire that has a successor goes by the successor's code.
CREATE FUNCTION public.harness_splice_list(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  WITH RECURSIVE chain AS (
    SELECT c.id AS first_id, c.id, c.superseded_by, c.is_superseded, c.circuit_code FROM vehicle_custom_circuits c
    WHERE c.id IN (SELECT m.circuit_id FROM harness_splice_members m JOIN harness_splices s ON s.id = m.splice_id WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded)
    UNION
    SELECT ch.first_id, c.id, c.superseded_by, c.is_superseded, c.circuit_code FROM chain ch JOIN vehicle_custom_circuits c ON c.id = ch.superseded_by WHERE ch.is_superseded),
  member AS (
    SELECT m.splice_id, m.ordinal, m.side, coalesce(ch.circuit_code, m.member_label) AS label
    FROM harness_splice_members m JOIN harness_splices s ON s.id = m.splice_id LEFT JOIN chain ch ON ch.first_id = m.circuit_id AND NOT ch.is_superseded
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded)
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('at', s.at_label, 'splice', s.part_number, 'type', CASE s.placement WHEN 'in_line' THEN 'in-line' ELSE 'stub' END, 'source', s.source,
           'equiv_awg', CASE WHEN cardinality(s.design_equiv_awg) = 1 THEN to_jsonb(s.design_equiv_awg[1]) ELSE to_jsonb(s.design_equiv_awg) END,
           'wires', (SELECT jsonb_agg(m.label ORDER BY m.ordinal) FROM member m WHERE m.splice_id = s.id),
           'sides', (SELECT jsonb_agg(x.labels ORDER BY x.side) FROM (SELECT m.side, jsonb_agg(m.label ORDER BY m.ordinal) AS labels FROM member m
                                                                      WHERE m.splice_id = s.id AND m.side IS NOT NULL GROUP BY m.side) x)))
         ORDER BY s.splice_code COLLATE "C"), '[]'::jsonb)
  FROM harness_splices s WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;
$$;
COMMENT ON FUNCTION public.harness_splice_list(uuid) IS 'The car''s live splices in the shape load_harness_splices takes, read from the rows, each with its source.';

-- The marks on pieces of wire that conflict with a decision: said of a wire at a plug, so they are kept as wire and note.
CREATE FUNCTION public.harness_piece_marks(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('wire', c.circuit_code, 'note', s.design_note)), '[]')
  FROM harness_segments s JOIN vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.design_status = 'contradicted';
$$;
COMMENT ON FUNCTION public.harness_piece_marks(uuid) IS 'The pieces of wire marked as in conflict with a decision, as wire and note. harness_refold puts such a list back on the pieces that land on a plug the note names.';

CREATE FUNCTION public.harness_refold(p_vehicle_id uuid, p_splices jsonb DEFAULT NULL, p_source text DEFAULT NULL, p_marks jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
DECLARE step text; at_ timestamptz; got jsonb; told jsonb := '[]';
        list jsonb := coalesce(p_splices, harness_splice_list(p_vehicle_id));
BEGIN
  -- each step reads what the one before it wrote
  FOREACH step IN ARRAY ARRAY['classify_harness_endpoint_nodes', 'carry_harness_plug_facts', 'resync_harness_segments', 'conform_harness_segments', 'key_harness_wire_ends',
      'key_harness_segments', 'key_harness_wire_end_cavities', 'carry_harness_termination_evidence', 'key_harness_endpoints_to_topology', 'route_harness_segments',
      'plan_harness_segment_lengths', 'refold_harness_nets'] LOOP
    at_ := clock_timestamp();
    EXECUTE format('SELECT to_jsonb(public.%I($1))', step) INTO got USING p_vehicle_id;
    IF step = 'conform_harness_segments' AND p_marks IS NOT NULL THEN
      UPDATE harness_segments s SET design_status = 'contradicted', design_note = m.v->>'note'
      FROM jsonb_array_elements(p_marks) m(v), vehicle_custom_circuits c
      WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.design_status = 'decided' AND c.id = s.vehicle_custom_circuit_id AND NOT c.is_superseded AND c.circuit_code = m.v->>'wire'
        AND EXISTS (SELECT 1 FROM wire_termination_specs t JOIN harness_endpoints e ON e.id = t.endpoint_id
                    WHERE t.id IN (s.from_termination_id, s.to_termination_id) AND position(e.code IN m.v->>'note') > 0);
    END IF;
    told := told || jsonb_build_object('step', step, 'ms', round(extract(epoch FROM clock_timestamp() - at_) * 1000), 'did', got);
  END LOOP;
  IF p_splices IS NOT NULL OR jsonb_array_length(list) > 0 THEN
    at_ := clock_timestamp();
    got := load_harness_splices(p_vehicle_id, list, coalesce(p_source, 'a list without a source'));
    -- a splice that brings its source along keeps it, and so does one that says what the one before it said: only the rows of its wires are new
    WITH say AS (SELECT s.id, s.superseded_by, s.is_superseded, s.source, jsonb_build_array(s.at_label, s.part_number, (SELECT jsonb_agg(m.member_label ORDER BY m.ordinal) FROM harness_splice_members m WHERE m.splice_id = s.id)) AS what
                 FROM harness_splices s WHERE s.vehicle_id = p_vehicle_id)
    UPDATE harness_splices n SET source = k.source
    FROM (SELECT DISTINCT ON (y.id) y.id, x.source FROM say y JOIN (
            SELECT 1 AS first_, NULL::uuid AS next_, jsonb_build_array(btrim(v->>'at'), nullif(btrim(v->>'splice'), ''), v->'wires') AS what, v->>'source' AS source FROM jsonb_array_elements(list) v WHERE v ? 'source'
            UNION ALL SELECT 2, o.superseded_by, o.what, o.source FROM say o WHERE o.is_superseded AND o.superseded_by IS NOT NULL) x ON x.what = y.what AND coalesce(x.next_, y.id) = y.id
          WHERE NOT y.is_superseded ORDER BY y.id, x.first_) k
    WHERE n.id = k.id AND n.source IS DISTINCT FROM k.source;
    told := told || jsonb_build_object('step', 'load_harness_splices', 'ms', round(extract(epoch FROM clock_timestamp() - at_) * 1000), 'did', got);
  END IF;
  RETURN told;
END $$;
COMMENT ON FUNCTION public.harness_refold(uuid, jsonb, text, jsonb) IS 'Every derived step of a car''s harness, in order: node kinds, segments, keys, evidence, route, lengths, nets with their protection, splices. Without a list of splices the live ones are loaded again, so they follow replaced wires.';

-- How the harness stands: the scoreboard, and live rows that name a row which stepped back.
CREATE FUNCTION public._harness_stands(p_vehicle uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r record; n bigint; board jsonb; old_ jsonb := '{}';
BEGIN
  SELECT coalesce(jsonb_object_agg(v.measure, jsonb_build_array(v.numerator, v.denominator)), '{}') INTO board FROM v_harness_coverage v WHERE v.vehicle_id = p_vehicle;
  FOR r IN
    SELECT c.conrelid::regclass::text AS child, a.attname AS col, t.table_name AS parent, t.car_column, t.car_table,
           EXISTS (SELECT 1 FROM pg_attribute h WHERE h.attrelid = c.conrelid AND h.attname = 'is_superseded' AND NOT h.attisdropped) AS child_history
    FROM agent_chat_change_targets t
    JOIN pg_constraint c ON c.contype = 'f' AND c.confrelid = to_regclass('public.' || quote_ident(t.table_name)) AND cardinality(c.conkey) = 1
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE t.history AND a.attname <> 'superseded_by'
      AND c.conrelid NOT IN ('public.wiring_decision_links'::regclass, 'public.wiring_decision_alternatives'::regclass, 'public.harness_splice_members'::regclass, 'public.harness_build_events'::regclass)  -- history of their own
    ORDER BY 1, 2
  LOOP
    EXECUTE format('SELECT count(*) FROM %s c JOIN public.%I p ON p.id = c.%I WHERE p.is_superseded AND %s AND %s', r.child, r.parent, r.col,
      CASE WHEN r.child_history THEN 'NOT c.is_superseded' ELSE 'true' END,
      CASE WHEN r.car_table IS NULL THEN format('p.%I = $1', r.car_column) ELSE format('p.%I IN (SELECT o.id FROM public.%I o WHERE o.vehicle_id = $1)', r.car_column, r.car_table) END)
      INTO n USING p_vehicle;
    old_ := old_ || jsonb_build_object(r.child || '.' || r.col, n);
  END LOOP;
  SELECT count(*) INTO n FROM wire_termination_specs t JOIN vehicle_custom_circuits c ON c.id = t.circuit_id
  WHERE t.vehicle_id = p_vehicle AND NOT t.is_superseded AND t.wire_code IS DISTINCT FROM c.circuit_code;
  RETURN jsonb_build_object('board', board, 'names_an_old_row', old_ || jsonb_build_object('wire ends that call their wire by another code', n));
END $$;
COMMENT ON FUNCTION public._harness_stands(uuid) IS 'The measures of v_harness_coverage for one car, and per key how many live rows name a row that stepped back. Compared before and after a chat''s changes.';

-- 5. The engine. Three lists for one run: the live rows, what happens to which row, and the codes that hold from then on.
CREATE FUNCTION public._chat_change_open(p_vehicle uuid) RETURNS void
LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t agent_chat_change_targets%ROWTYPE;
BEGIN
  IF to_regclass('pg_temp.chat_live') IS NOT NULL THEN  -- a run before this one in the same transaction
    DROP TABLE IF EXISTS pg_temp.chat_live, pg_temp.chat_plan, pg_temp.chat_now, pg_temp.chat_said, pg_temp.chat_back, pg_temp.chat_old;
  END IF;
  CREATE TEMP TABLE chat_live (table_name text, id uuid, code text, doc jsonb, PRIMARY KEY (table_name, id)) ON COMMIT DROP;
  CREATE TEMP TABLE chat_plan (table_name text, act text, stands_for uuid, old_id uuid, new_id uuid, code text, doc jsonb, heirs text[], line uuid) ON COMMIT DROP;
  CREATE TEMP TABLE chat_now (table_name text, id uuid, code text) ON COMMIT DROP;
  CREATE INDEX ON chat_live (table_name, code);
  CREATE INDEX ON chat_plan (table_name, old_id);
  CREATE INDEX ON chat_plan (table_name, stands_for);
  CREATE INDEX ON chat_now (table_name, id);
  CREATE INDEX ON chat_now (table_name, code);
  FOR t IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way IN ('in_place', 'copy') ORDER BY x.place LOOP
    EXECUTE format('INSERT INTO chat_live SELECT %L, r.id, %s, to_jsonb(r) FROM public.%I r WHERE %s AND %s', t.table_name,
      CASE WHEN t.code_column IS NULL THEN 'NULL' ELSE format('r.%I::text', t.code_column) END, t.table_name,
      CASE WHEN t.car_table IS NULL THEN format('r.%I = $1', t.car_column) ELSE format('r.%I IN (SELECT o.id FROM public.%I o WHERE o.vehicle_id = $1)', t.car_column, t.car_table) END,
      CASE WHEN t.history THEN 'NOT r.is_superseded' ELSE 'true' END) USING p_vehicle;
  END LOOP;
  -- and the library's parts these rows name, so that a line may give the old part by its number too
  FOR t IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way = 'library' AND x.code_column IS NOT NULL ORDER BY x.place LOOP
    EXECUTE format('INSERT INTO chat_live SELECT %1$L, o.id, o.%2$I::text, ''{}'' FROM public.%1$I o WHERE o.id IN (SELECT (l.doc->>f.key)::uuid '
      'FROM agent_chat_change_targets r CROSS JOIN LATERAL jsonb_each_text(r.refs) f JOIN chat_live l ON l.table_name = r.table_name WHERE f.value = %1$L)', t.table_name, t.code_column);
  END LOOP;
  ANALYZE chat_live;
END $$;
COMMENT ON FUNCTION public._chat_change_open(uuid) IS 'One run of entering or taking back: temporary lists, with the car''s live rows read in.';

-- Carries out chat_plan. An entry has an old row (it steps back), a new row (it comes in), both, or the same row twice (it is written in place).
-- Returns what stands in the way; then nothing of that table has been written.
CREATE FUNCTION public._chat_change_apply() RETURNS text[]
LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t agent_chat_change_targets%ROWTYPE; col text; names text; lib_code text; g record; bad text[]; n int;
BEGIN
  FOR t IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way IN ('in_place', 'copy', 'insert') ORDER BY x.place LOOP
    -- a live row that names a replaced row comes along, and so does one that names that row
    IF t.way = 'copy' THEN
      LOOP
        INSERT INTO chat_plan (table_name, act, stands_for, old_id, new_id, code, doc)
        SELECT t.table_name, 'follow', l.id, l.id, gen_random_uuid(), l.code,
               l.doc || coalesce((SELECT jsonb_object_agg(k, NULL::text) FROM jsonb_array_elements_text(t.clears->'*') k), '{}')
        FROM chat_live l
        WHERE l.table_name = t.table_name
          AND NOT EXISTS (SELECT 1 FROM chat_plan p WHERE p.table_name = t.table_name AND p.old_id = l.id)
          AND EXISTS (SELECT 1 FROM jsonb_each_text(t.refs) f JOIN chat_plan p ON p.table_name = f.value AND p.old_id = (l.doc->>f.key)::uuid AND p.new_id IS DISTINCT FROM p.old_id);
        GET DIAGNOSTICS n = ROW_COUNT;
        EXIT WHEN n = 0;
      END LOOP;
    END IF;

    INSERT INTO chat_now
    SELECT l.table_name, l.id, l.code FROM chat_live l
    WHERE l.table_name = t.table_name AND NOT EXISTS (SELECT 1 FROM chat_plan p WHERE p.table_name = t.table_name AND p.old_id = l.id)
    UNION ALL
    SELECT p.table_name, p.new_id, coalesce(p.doc->>t.code_column, p.code) FROM chat_plan p WHERE p.table_name = t.table_name AND p.new_id IS NOT NULL;

    -- what a row names: a code from a line, or the id it had before
    FOR col, names, lib_code IN SELECT f.key, f.value, l.code_column FROM jsonb_each_text(t.refs) f LEFT JOIN agent_chat_change_targets l ON l.table_name = f.value AND l.way = 'library' ORDER BY f.key LOOP
      IF lib_code IS NOT NULL THEN  -- a part: by its id, or by its number when the library holds that number once
        EXECUTE format('INSERT INTO chat_now SELECT %1$L, o.id, NULL FROM public.%1$I o WHERE o.id IN (SELECT (p.doc->>%3$L)::uuid FROM chat_plan p WHERE p.table_name = %4$L AND jsonb_typeof(p.doc->%3$L) = ''string'') '
          'UNION ALL SELECT %1$L, min(o.id::text)::uuid, o.%2$I FROM public.%1$I o WHERE o.%2$I IN (SELECT p.doc->%3$L->>''code'' FROM chat_plan p WHERE p.table_name = %4$L AND jsonb_typeof(p.doc->%3$L) = ''object'') '
          'GROUP BY o.%2$I HAVING count(*) = 1', names, lib_code, col, t.table_name);
      END IF;
      UPDATE chat_plan p SET doc = jsonb_set(p.doc, ARRAY[col], to_jsonb(x.id)) FROM chat_now x
      WHERE p.table_name = t.table_name AND jsonb_typeof(p.doc->col) = 'object' AND x.table_name = names AND x.code = p.doc->col->>'code';
      UPDATE chat_plan p SET doc = jsonb_set(p.doc, ARRAY[col], to_jsonb(x.new_id)) FROM chat_plan x
      WHERE p.table_name = t.table_name AND jsonb_typeof(p.doc->col) = 'string' AND x.table_name = names AND x.new_id IS NOT NULL
        AND (p.doc->>col)::uuid IN (x.stands_for, x.old_id);
      SELECT array_agg(format('%s %s names %s in %s: there is no such row, or more than one', t.table_name, coalesce(p.code, p.old_id::text),
               coalesce(p.doc->col->>'code', (SELECT coalesce(l.code, l.id::text) FROM chat_live l WHERE l.table_name = names AND l.id::text = p.doc->>col), p.doc->>col), col) ORDER BY p.code)
        INTO bad
      FROM chat_plan p
      WHERE p.table_name = t.table_name AND p.new_id IS NOT NULL AND jsonb_typeof(p.doc->col) IN ('object', 'string')
        AND (jsonb_typeof(p.doc->col) = 'object' OR NOT EXISTS (SELECT 1 FROM chat_now x WHERE x.table_name = names AND x.id = (p.doc->>col)::uuid));
      IF bad IS NOT NULL THEN RETURN bad; END IF;
    END LOOP;
    SELECT array_agg(format('%s %s goes over to %s, which is not in the design', t.table_name, coalesce(p.code, p.old_id::text), h) ORDER BY p.code, h) INTO bad
    FROM chat_plan p CROSS JOIN LATERAL unnest(p.heirs) h WHERE p.table_name = t.table_name AND NOT EXISTS (SELECT 1 FROM chat_now x WHERE x.table_name = t.table_name AND x.code = h);
    IF bad IS NOT NULL THEN RETURN bad; END IF;

    -- the old rows step back first (a live code is unique), then the new ones come in, one statement per set of columns so that defaults apply
    IF t.history THEN
      EXECUTE format('UPDATE public.%I r SET is_superseded = true FROM chat_plan p WHERE p.table_name = %L AND r.id = p.old_id AND p.new_id IS DISTINCT FROM p.old_id', t.table_name, t.table_name);
    END IF;
    FOR g IN
      SELECT x.at_once, string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum) AS cols, string_agg(format('v.%I', a.attname), ', ' ORDER BY a.attnum) AS vals,
             x.keys, x.line_kind
      FROM (SELECT DISTINCT (p.new_id = p.old_id) IS TRUE AS at_once, ARRAY(SELECT k FROM jsonb_object_keys(p.doc) k ORDER BY k) AS keys,
                   CASE WHEN (p.new_id = p.old_id) IS TRUE THEN 'here' ELSE 'new' END AS line_kind
            FROM chat_plan p WHERE p.table_name = t.table_name AND p.new_id IS NOT NULL) x
      JOIN pg_attribute a ON a.attrelid = to_regclass('public.' || quote_ident(t.table_name)) AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = '' AND a.attname = ANY (x.keys)
       AND a.attname <> 'id' AND a.attname <> ALL (CASE WHEN x.at_once THEN ARRAY['created_at'] ELSE ARRAY['created_at', 'updated_at', 'is_superseded', 'superseded_by'] END)
       AND NOT (NOT x.at_once AND coalesce(t.refs->>a.attname::text, '') = t.table_name)
      GROUP BY x.at_once, x.keys, x.line_kind
    LOOP
      IF g.at_once THEN
        EXECUTE format('UPDATE public.%1$I r SET (%2$s) = ROW(%3$s) FROM chat_plan p CROSS JOIN LATERAL jsonb_populate_record(NULL::public.%1$I, p.doc) v '
          'WHERE p.table_name = %1$L AND p.new_id = p.old_id AND r.id = p.new_id AND ARRAY(SELECT k FROM jsonb_object_keys(p.doc) k ORDER BY k) = $1', t.table_name, g.cols, g.vals) USING g.keys;
      ELSE
        EXECUTE format('INSERT INTO public.%1$I (id, %2$s) SELECT p.new_id, %3$s FROM chat_plan p CROSS JOIN LATERAL jsonb_populate_record(NULL::public.%1$I, p.doc) v '
          'WHERE p.table_name = %1$L AND p.new_id IS NOT NULL AND p.new_id IS DISTINCT FROM p.old_id AND ARRAY(SELECT k FROM jsonb_object_keys(p.doc) k ORDER BY k) = $1', t.table_name, g.cols, g.vals) USING g.keys;
      END IF;
    END LOOP;
    -- rows of one table that name each other, once all of them are there
    FOR col IN SELECT f.key FROM jsonb_each_text(t.refs) f WHERE f.value = t.table_name LOOP
      EXECUTE format('UPDATE public.%1$I r SET %2$I = (p.doc->>%2$L)::uuid FROM chat_plan p WHERE p.table_name = %1$L AND r.id = p.new_id AND p.new_id IS DISTINCT FROM p.old_id AND p.doc->>%2$L IS NOT NULL',
                     t.table_name, col);
    END LOOP;
    IF t.history THEN
      EXECUTE format('UPDATE public.%1$I r SET superseded_by = coalesce(p.new_id, (SELECT x.id FROM chat_now x WHERE x.table_name = %1$L AND x.code = p.heirs[1] LIMIT 1)) FROM chat_plan p '
        'WHERE p.table_name = %1$L AND r.id = coalesce(p.old_id, p.stands_for) AND p.new_id IS DISTINCT FROM p.old_id AND (p.new_id IS NOT NULL OR cardinality(p.heirs) = 1)', t.table_name);
    END IF;
  END LOOP;
  RETURN NULL;
END $$;
COMMENT ON FUNCTION public._chat_change_apply() IS 'Carries out the plan of one run, table by table in the order of agent_chat_change_targets. Returns what stands in the way, or null.';

-- What got worse between two looks at the harness.
CREATE FUNCTION public._harness_worse(p_before jsonb, p_after jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT array_agg(x.said ORDER BY x.said) FROM (
    SELECT format('%s: %s, was %s', a.key, a.value->>0, coalesce(p_before->'board'->a.key->>0, '0')) AS said
    FROM jsonb_each(p_after->'board') a WHERE a.key LIKE '%(must be 0)%' AND (a.value->>0)::numeric > coalesce((p_before->'board'->a.key->>0)::numeric, 0)
    UNION ALL
    SELECT format('live rows in %s that name a row which stepped back: %s, was %s', a.key, a.value, coalesce(p_before->'names_an_old_row'->>a.key, '0'))
    FROM jsonb_each_text(p_after->'names_an_old_row') a WHERE a.value::bigint > coalesce((p_before->'names_an_old_row'->>a.key)::bigint, 0)) x;
$$;
COMMENT ON FUNCTION public._harness_worse(jsonb, jsonb) IS 'The "must be 0" counts and the counts of live rows on old rows that rose between two answers of _harness_stands.';

-- 6. The computer's side.
CREATE FUNCTION public.chat_changes_land(p_chat uuid, p_vehicle uuid, p_lines jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' AS $$
DECLARE bad text; landed int; waiting int;
BEGIN
  PERFORM _chat_may_change(p_chat, p_vehicle);
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'The lines are a JSON array' USING ERRCODE = '22023'; END IF;
  WITH l AS (
    SELECT x.ord, x.v, x.v->>'table' AS tab, x.v->>'act' AS act, x.v->>'field' AS field, coalesce(x.v->>'row', x.v->>'code') AS who, t.*
    FROM jsonb_array_elements(p_lines) WITH ORDINALITY x(v, ord) LEFT JOIN agent_chat_change_targets t ON t.table_name = x.v->>'table'),
  emptied AS (SELECT DISTINCT l.tab, l.who, k.field FROM l CROSS JOIN LATERAL jsonb_array_elements_text(l.clears->l.field) k(field) WHERE l.act = 'set'),
  said AS (
    SELECT l.ord, CASE
      WHEN l.table_name IS NULL THEN 'a chat cannot change ' || coalesce(l.tab, 'a line without a table')
      WHEN l.act IS NULL OR l.act <> ALL (l.acts) THEN format('%s: no "%s" here', l.tab, coalesce(l.act, ''))
      WHEN btrim(coalesce(l.v->>'source', '')) = '' THEN format('%s %s: no source', l.tab, l.who)
      WHEN l.act <> 'add' AND l.way <> 'list' AND l.who IS NULL THEN format('%s: a line without a row', l.tab)
      WHEN l.act = 'set' AND (l.field IS NULL OR l.field <> ALL (l.may_set)) THEN format('%s.%s is not open to a chat', l.tab, l.field)
      WHEN l.act = 'set' AND l.way <> 'list' AND nullif(l.v->'was', 'null') IS NOT DISTINCT FROM nullif(l.v->'becomes', 'null')
           AND NOT EXISTS (SELECT 1 FROM emptied e WHERE e.tab = l.tab AND e.who = l.who AND e.field = l.field) THEN format('%s %s %s changes nothing', l.tab, l.who, l.field)
      WHEN l.act = 'add' AND jsonb_typeof(l.v->'becomes') IS DISTINCT FROM 'object' THEN format('%s %s: an added row is an object', l.tab, l.who)
      WHEN l.act = 'add' AND (l.v->'becomes') - l.may_set <> '{}' THEN format('%s %s: not open to a chat: %s', l.tab, l.who, (SELECT string_agg(k, ', ') FROM jsonb_object_keys((l.v->'becomes') - l.may_set) k))
      WHEN l.act = 'retire' AND jsonb_typeof(coalesce(l.v->'becomes', 'null')) NOT IN ('null', 'string', 'array') THEN format('%s %s: a retired row names the code or codes that take over, or nothing', l.tab, l.who)
      WHEN l.act <> 'add' AND count(*) OVER (PARTITION BY l.tab, l.who, l.act, l.field) > 1 THEN format('%s %s %s is there twice', l.tab, l.who, l.field)
      WHEN l.act = 'set' AND bool_or(l.act = 'retire') OVER (PARTITION BY l.tab, l.who) THEN format('%s %s is changed and retired', l.tab, l.who) END AS what
    FROM l)
  SELECT string_agg(s.what, '; ' ORDER BY s.ord) INTO bad FROM (SELECT * FROM said WHERE what IS NOT NULL ORDER BY ord LIMIT 20) s;
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Nothing landed. %', bad USING ERRCODE = '23514'; END IF;

  DELETE FROM agent_chat_changes c WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'proposed';
  INSERT INTO agent_chat_changes (chat_id, vehicle_id, n, piece, table_name, act, row_code, field, was, becomes, source, why, witness, needs, old_row_id)
  SELECT p_chat, p_vehicle, x.ord, left(x.v->>'piece', 60), x.v->>'table', x.v->>'act', x.v->>'code', x.v->>'field', nullif(x.v->'was', 'null'), nullif(x.v->'becomes', 'null'),
         btrim(x.v->>'source'), nullif(btrim(coalesce(x.v->>'why', '')), ''), (x.v->>'witness')::uuid, nullif(btrim(coalesce(x.v->>'needs', '')), ''), (x.v->>'row')::uuid
  FROM jsonb_array_elements(p_lines) WITH ORDINALITY x(v, ord);
  GET DIAGNOSTICS landed = ROW_COUNT;

  -- bought, installed or proven: only with a paper, a receipt, a photo or an observation of this car.
  -- a decision at T1 is the person's own: to add one, or to change or retire one that is decided, takes one of those or the message in which the person said so
  UPDATE agent_chat_changes c SET needs = CASE WHEN c.table_name = 'wiring_decisions' THEN 'the message in which the person said so, or a paper, a photo or an observation of this car'
                                               ELSE 'a paper, a receipt or a photo of this car that shows it' END
  WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'proposed' AND c.needs IS NULL
    AND (EXISTS (SELECT 1 FROM (SELECT c.field AS k, c.becomes AS v WHERE c.act = 'set' UNION ALL SELECT e.key, e.value FROM jsonb_each(CASE WHEN c.act = 'add' THEN c.becomes ELSE '{}' END) e) f
                 WHERE CASE c.table_name WHEN 'vehicle_build_manifest' THEN (f.k = 'purchased' AND f.v = 'true') OR (f.k = 'status' AND f.v #>> '{}' NOT IN ('identified', 'sourced')) OR (f.k = 'evidence_level' AND f.v #>> '{}' <> 'assumed')
                                         WHEN 'wiring_decisions' THEN f.k = 'trust' AND f.v #>> '{}' = 'T1' END)
         OR (c.table_name = 'wiring_decisions' AND (c.act = 'retire' OR c.field IN ('chosen', 'status', 'work_status', 'trust'))
             AND EXISTS (SELECT 1 FROM wiring_decisions d WHERE d.vehicle_id = p_vehicle AND NOT d.is_superseded AND d.trust = 'T1' AND 'decided' IN (d.status, d.work_status) AND (d.id = c.old_row_id OR d.slug = c.row_code))))
    AND NOT EXISTS (SELECT 1 FROM vehicle_documents w WHERE w.id = c.witness AND w.vehicle_id = p_vehicle)
    AND NOT EXISTS (SELECT 1 FROM vehicle_images w WHERE w.id = c.witness AND w.vehicle_id = p_vehicle)
    AND NOT EXISTS (SELECT 1 FROM receipts w WHERE w.id = c.witness AND w.vehicle_id = p_vehicle)
    AND NOT EXISTS (SELECT 1 FROM vehicle_observations w WHERE w.id = c.witness AND w.vehicle_id = p_vehicle)
    AND NOT (c.table_name = 'wiring_decisions' AND EXISTS (SELECT 1 FROM agent_chat_turns w JOIN agent_chats k ON k.id = w.chat_id JOIN agent_chat_cars a ON a.chat_id = k.id
                                                           WHERE w.id = c.witness AND w.who = 'person' AND a.vehicle_id = p_vehicle AND vehicle_user_has_access(p_vehicle, k.user_id)));
  SELECT count(*) INTO waiting FROM agent_chat_changes c WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'proposed' AND c.needs IS NOT NULL;
  RETURN jsonb_build_object('lines', landed, 'waiting', waiting);
END $$;
COMMENT ON FUNCTION public.chat_changes_land(uuid, uuid, jsonb) IS 'Brings a chat''s list of changes for one car, in place of the list that was not entered yet. Lines: piece, table, act, row (id), code, field, was, becomes, source, why, witness, needs. Refuses the whole list when a line cannot be entered as written.';

CREATE FUNCTION public.chat_changes_enter(p_chat uuid, p_vehicle uuid, p_rehearse boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' SET timezone TO 'UTC' AS $$
DECLARE before_ jsonb; after_ jsonb; report jsonb := '{}'; not_ jsonb := '[]'; bad text[]; started timestamptz := clock_timestamp(); list jsonb; lib agent_chat_change_targets%ROWTYPE;
        old_list jsonb; old_marks jsonb; list_line uuid; entered boolean := false; n int;
BEGIN
  PERFORM _chat_may_change(p_chat, p_vehicle);
  PERFORM pg_advisory_xact_lock(hashtextextended('harness changes ' || p_vehicle::text, 0));
  before_ := _harness_stands(p_vehicle);
  BEGIN
    PERFORM set_config('nuke.chat_changes', 'on', true);
    PERFORM _chat_change_open(p_vehicle);
    CREATE TEMP TABLE chat_said (line uuid PRIMARY KEY, row_id uuid, said text) ON COMMIT DROP;

    -- a row renewed since the list was written goes on as the row that took its place: under the same code for a changed value, with the same content for the rest
    FOR lib IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way = 'copy' ORDER BY x.place LOOP
      EXECUTE format('WITH RECURSIVE w AS (SELECT r.id AS named, to_jsonb(r) AS was, r.superseded_by AS next FROM public.%1$I r WHERE r.is_superseded AND r.id IN ('
          'SELECT c.old_row_id FROM agent_chat_changes c WHERE c.chat_id = $1 AND c.vehicle_id = $2 AND c.table_name = %1$L AND c.state = ''proposed'' AND c.needs IS NULL) '
          'UNION SELECT w.named, w.was, n.superseded_by FROM w JOIN public.%1$I n ON n.id = w.next AND n.is_superseded) '
        'UPDATE agent_chat_changes c SET old_row_id = l.id FROM w JOIN chat_live l ON l.table_name = %1$L AND l.id = w.next '
        'WHERE c.chat_id = $1 AND c.vehicle_id = $2 AND c.table_name = %1$L AND c.state = ''proposed'' AND c.needs IS NULL AND c.old_row_id = w.named '
        'AND CASE WHEN c.act = ''set'' AND l.code IS NOT NULL THEN l.code = w.was->>%2$L ELSE w.was - $3 = l.doc - $3 END', lib.table_name, coalesce(lib.code_column, ''))
      USING p_chat, p_vehicle, ARRAY(SELECT a.attname::text FROM pg_attribute a WHERE a.attrelid = to_regclass('public.' || quote_ident(lib.table_name)) AND a.attnum > 0 AND NOT a.attisdropped
                                     AND (a.attname <> ALL (lib.may_set) OR lib.refs ? a.attname::text OR a.attname IN ('source', 'method', 'observed_at', 'trust')));
    END LOOP;

    -- 1. each line against the record as it is now
    INSERT INTO chat_said
    SELECT c.id, l.id, CASE
        WHEN t.way IN ('library', 'list') THEN NULL
        WHEN c.act IN ('set', 'retire') AND l.id IS NULL THEN 'the car has no such live row: it left the design, or was changed since'
        WHEN c.act = 'set' AND (v.now_ IS NOT DISTINCT FROM c.becomes OR v.code_ = c.becomes) THEN 'already'
        WHEN c.act = 'set' AND v.now_ IS DISTINCT FROM c.was AND v.code_ IS DISTINCT FROM c.was THEN 'the record says ' || left(coalesce(v.code_, v.now_, '"nothing"')::text, 200)
        WHEN c.act = 'add' AND EXISTS (SELECT 1 FROM chat_live x WHERE x.table_name = c.table_name AND x.code = c.becomes->>t.code_column
               AND NOT EXISTS (SELECT 1 FROM agent_chat_changes o WHERE o.chat_id = p_chat AND o.vehicle_id = p_vehicle AND o.state = 'proposed' AND o.needs IS NULL AND o.act = 'retire' AND o.old_row_id = x.id))
          THEN 'a live row has this code' END
    FROM agent_chat_changes c JOIN agent_chat_change_targets t ON t.table_name = c.table_name
    LEFT JOIN chat_live l ON l.table_name = c.table_name AND c.act <> 'add' AND CASE WHEN c.old_row_id IS NOT NULL THEN l.id = c.old_row_id ELSE l.code = c.row_code END
    CROSS JOIN LATERAL (SELECT nullif(l.doc->c.field, 'null') AS now_, CASE WHEN t.refs ? c.field THEN
      (SELECT to_jsonb(r.code) FROM chat_live r WHERE r.table_name = t.refs->>c.field AND r.id = (l.doc->>c.field)::uuid AND r.code IS NOT NULL) END AS code_) v
    WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'proposed' AND c.needs IS NULL;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n = 0 THEN RAISE EXCEPTION 'This chat has no line for this car that can be entered' USING ERRCODE = 'P0002'; END IF;
    -- a code is taken for good in a table that is written in place, unless this chat added the row itself and it was taken back
    FOR lib IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way = 'in_place' AND x.history LOOP
      EXECUTE format('UPDATE chat_said s SET said = ''an earlier row had this code; it needs one of its own'' FROM agent_chat_changes c WHERE c.id = s.line AND s.said IS NULL AND c.act = ''add'' AND c.table_name = %1$L '
        'AND EXISTS (SELECT 1 FROM public.%1$I r WHERE r.%2$I = $1 AND r.is_superseded AND r.%3$I = c.becomes->>%3$L AND NOT EXISTS ('
        'SELECT 1 FROM agent_chat_changes o WHERE o.new_row_id = r.id AND o.chat_id = $2 AND o.act = ''add'' AND o.state = ''taken_back''))', lib.table_name, lib.car_column, lib.code_column) USING p_vehicle, p_chat;
    END LOOP;
    -- a value the row already has, which another line on the row is about to empty, is written again
    UPDATE chat_said s SET said = NULL
    FROM agent_chat_changes c, agent_chat_changes o, chat_said e, agent_chat_change_targets t
    WHERE s.said = 'already' AND c.id = s.line AND o.id = e.line AND e.said IS NULL AND e.row_id = s.row_id AND o.table_name = c.table_name AND o.act = 'set'
      AND t.table_name = c.table_name AND t.clears->o.field ? c.field;
    SELECT coalesce(jsonb_agg(jsonb_build_object('line', s.line, 'why', s.said)), '[]') INTO not_ FROM chat_said s WHERE s.said <> 'already';
    IF not_ <> '[]' THEN RAISE EXCEPTION USING ERRCODE = 'CC000'; END IF;

    -- 2. the library: added where it is absent
    FOR lib IN SELECT x.* FROM agent_chat_change_targets x WHERE x.way = 'library' ORDER BY x.place LOOP
      EXECUTE format('INSERT INTO public.%1$I (%2$s) SELECT %3$s FROM (SELECT DISTINCT ON (%4$s) v.* FROM agent_chat_changes c CROSS JOIN LATERAL jsonb_populate_record(NULL::public.%1$I, c.becomes) v '
        'WHERE c.table_name = %1$L AND c.id IN (SELECT s.line FROM chat_said s) ORDER BY %4$s, c.n) v WHERE NOT EXISTS (SELECT 1 FROM public.%1$I o WHERE (%5$s) IS NOT DISTINCT FROM (%4$s))', lib.table_name,
        (SELECT string_agg(format('%I', m), ', ') FROM unnest(lib.may_set) m), (SELECT string_agg(format('v.%I', m), ', ') FROM unnest(lib.may_set) m),
        (SELECT string_agg(format('v.%I', m), ', ') FROM unnest(lib.one_of) m), (SELECT string_agg(format('o.%I', m), ', ') FROM unnest(lib.one_of) m));
    END LOOP;

    -- 3. what happens to which row
    INSERT INTO chat_plan (table_name, act, stands_for, old_id, new_id, code, doc)
    SELECT f.table_name, 'set', l.id, l.id, CASE WHEN f.way = 'copy' THEN gen_random_uuid() ELSE l.id END, l.code,
           CASE WHEN f.way = 'copy' THEN l.doc || jsonb_build_object('source', left(f.sources, 700) || '. The rest as before: ' || left(coalesce(l.doc->>'source', 'no source'), 300),
                                                                     'method', 'changed in a chat', 'observed_at', now()) ELSE '{}' END
           || coalesce((SELECT jsonb_object_agg(k.col, NULL::text) FROM jsonb_each(f.clears) z CROSS JOIN LATERAL jsonb_array_elements_text(z.value) k(col)
                        WHERE f.way = 'copy' AND (z.key = '*' OR f.fields ? z.key)), '{}')
           || f.fields || jsonb_build_object('chat_id', p_chat)
    FROM (SELECT c.table_name, s.row_id, t.way, t.clears, string_agg(DISTINCT c.source, '; ') AS sources,
                 jsonb_object_agg(c.field, CASE WHEN t.refs ? c.field AND c.becomes #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN jsonb_build_object('code', c.becomes) ELSE c.becomes END) AS fields
          FROM chat_said s JOIN agent_chat_changes c ON c.id = s.line JOIN agent_chat_change_targets t ON t.table_name = c.table_name
          WHERE c.act = 'set' AND s.said IS NULL AND t.way <> 'list' GROUP BY 1, 2, 3, 4) f
    JOIN chat_live l ON l.table_name = f.table_name AND l.id = f.row_id;

    INSERT INTO chat_plan (table_name, act, old_id, new_id, code, doc, line)
    SELECT c.table_name, 'add', again.id, coalesce(again.id, gen_random_uuid()), coalesce(c.becomes->>t.code_column, c.row_code), again.doc ||
           CASE WHEN t.car_table IS NULL THEN jsonb_build_object(t.car_column, p_vehicle)
                WHEN NOT c.becomes ? t.car_column THEN jsonb_build_object(t.car_column, _chat_change_parent(t.car_table, p_vehicle)) ELSE '{}' END
           || CASE WHEN t.way = 'copy' THEN jsonb_build_object('source', c.source, 'method', 'added in a chat', 'observed_at', now(), 'trust', 'T3') ELSE '{}' END
           || c.becomes
           || coalesce((SELECT jsonb_object_agg(r.key, jsonb_build_object('code', c.becomes->r.key)) FROM jsonb_each_text(t.refs) r
                        WHERE jsonb_typeof(c.becomes->r.key) = 'string' AND c.becomes->>r.key !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'), '{}')
           || jsonb_build_object('chat_id', p_chat), c.id
    FROM chat_said s JOIN agent_chat_changes c ON c.id = s.line JOIN agent_chat_change_targets t ON t.table_name = c.table_name
    LEFT JOIN LATERAL (  -- a row this chat added before and took back, in a table that is written in place, comes back as itself
      SELECT o.new_row_id AS id, coalesce((SELECT jsonb_object_agg(k, NULL::text) FROM jsonb_object_keys(o.becomes) k), '{}') || '{"is_superseded": false, "superseded_by": null}' AS doc
      FROM agent_chat_changes o WHERE t.way = 'in_place' AND t.history AND o.chat_id = p_chat AND o.vehicle_id = p_vehicle AND o.table_name = c.table_name AND o.act = 'add'
       AND o.state = 'taken_back' AND o.becomes->>t.code_column = c.becomes->>t.code_column ORDER BY o.taken_back_at DESC LIMIT 1) again_ ON true
    CROSS JOIN LATERAL (SELECT again_.id, coalesce(again_.doc, '{}') AS doc) again
    WHERE c.act = 'add' AND t.way <> 'library';

    INSERT INTO chat_plan (table_name, act, stands_for, old_id, code, heirs, line)
    SELECT c.table_name, 'retire', l.id, l.id, l.code, CASE jsonb_typeof(c.becomes) WHEN 'array' THEN ARRAY(SELECT jsonb_array_elements_text(c.becomes)) WHEN 'string' THEN ARRAY[c.becomes #>> '{}'] END, c.id
    FROM chat_said s JOIN agent_chat_changes c ON c.id = s.line JOIN chat_live l ON l.table_name = c.table_name AND l.id = s.row_id WHERE c.act = 'retire';
    ANALYZE chat_plan;

    -- 4. the rows, then everything derived from them
    old_list := harness_splice_list(p_vehicle);
    old_marks := harness_piece_marks(p_vehicle);
    bad := _chat_change_apply();
    IF bad IS NOT NULL THEN
      not_ := to_jsonb(bad); RAISE EXCEPTION USING ERRCODE = 'CC000';
    END IF;
    SELECT c.id, c.becomes INTO list_line, list FROM chat_said s JOIN agent_chat_changes c ON c.id = s.line WHERE c.table_name = 'harness_splices';
    report := jsonb_build_object('rows', (SELECT jsonb_object_agg(x.table_name, x.acts) FROM (
                SELECT y.table_name, jsonb_object_agg(y.act, y.n) AS acts FROM (SELECT p.table_name, p.act, count(*) AS n FROM chat_plan p GROUP BY 1, 2) y GROUP BY 1) x),
              'written_ms', round(extract(epoch FROM clock_timestamp() - started) * 1000));
    report := report || jsonb_build_object('steps', harness_refold(p_vehicle, list, (SELECT c.source FROM agent_chat_changes c WHERE c.id = list_line)));

    -- 5. better or worse
    after_ := _harness_stands(p_vehicle);
    report := report || jsonb_build_object('before', before_, 'after', after_);
    bad := _harness_worse(before_, after_);
    IF bad IS NOT NULL THEN
      not_ := to_jsonb(bad); RAISE EXCEPTION USING ERRCODE = 'CC000';
    END IF;

    -- 6. the lines say what became of them
    UPDATE agent_chat_changes c SET state = CASE WHEN s.said = 'already' THEN 'already' ELSE 'entered' END, refused = NULL, entered_at = now(),
           old_row_id = coalesce(s.row_id, c.old_row_id), row_code = coalesce(p.code, c.row_code),
           new_row_id = coalesce(p.new_id, (SELECT x.id FROM chat_now x WHERE cardinality(p.heirs) = 1 AND x.table_name = c.table_name AND x.code = p.heirs[1] LIMIT 1))
    FROM chat_said s LEFT JOIN chat_plan p ON p.line = s.line OR (p.act = 'set' AND p.old_id = s.row_id) WHERE c.id = s.line;
    INSERT INTO agent_chat_changes (chat_id, vehicle_id, table_name, act, row_code, state, old_row_id, new_row_id, entered_at)
    SELECT p_chat, p_vehicle, p.table_name, 'follow', p.code, 'entered', p.old_id, p.new_id, now() FROM chat_plan p WHERE p.act = 'follow';
    -- the splices as they were before, for the way back
    UPDATE agent_chat_changes c SET was = old_list WHERE c.id = list_line;
    IF list_line IS NULL AND old_list IS DISTINCT FROM harness_splice_list(p_vehicle) THEN
      INSERT INTO agent_chat_changes (chat_id, vehicle_id, table_name, act, row_code, was, becomes, state, entered_at)
      VALUES (p_chat, p_vehicle, 'harness_splices', 'follow', 'splices', old_list, harness_splice_list(p_vehicle), 'entered', now());
    END IF;
    IF old_marks IS DISTINCT FROM harness_piece_marks(p_vehicle) THEN
      INSERT INTO agent_chat_changes (chat_id, vehicle_id, table_name, act, row_code, was, becomes, state, entered_at)
      VALUES (p_chat, p_vehicle, 'harness_segments', 'follow', 'conflict marks', old_marks, harness_piece_marks(p_vehicle), 'entered', now());
    END IF;
    IF p_rehearse THEN RAISE EXCEPTION USING ERRCODE = 'CC000'; END IF;
    entered := true;
  EXCEPTION WHEN SQLSTATE 'CC000' THEN NULL;  -- everything since BEGIN is undone; the report stays
  END;
  PERFORM set_config('nuke.chat_changes', '', true);
  IF NOT entered THEN
    UPDATE agent_chat_changes c SET refused = x.v->>'why'
    FROM (SELECT c2.id, (SELECT v FROM jsonb_array_elements(not_) v WHERE jsonb_typeof(v) = 'object' AND v->>'line' = c2.id::text) AS v
          FROM agent_chat_changes c2 WHERE c2.chat_id = p_chat AND c2.vehicle_id = p_vehicle AND c2.state = 'proposed') x
    WHERE c.id = x.id AND c.refused IS DISTINCT FROM x.v->>'why';
  END IF;
  RETURN jsonb_build_object('entered', entered, 'rehearsed', p_rehearse, 'stands_in_the_way', (SELECT coalesce(jsonb_agg(v), '[]') FROM (SELECT v FROM jsonb_array_elements(not_) v LIMIT 40) q),
    'in_the_way', jsonb_array_length(not_), 'ms', round(extract(epoch FROM clock_timestamp() - started) * 1000)) || report;
END $$;
COMMENT ON FUNCTION public.chat_changes_enter(uuid, uuid, boolean) IS 'Enters a chat''s waiting-for-nothing lines on a car as one step: rows, everything derived from them, and a look at whether the harness stands as well as before. All or nothing. A rehearsal, the default, does the same and undoes it. Says what stands in the way.';

CREATE FUNCTION public.chat_changes_take_back(p_chat uuid, p_vehicle uuid, p_rehearse boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '5s' SET timezone TO 'UTC' AS $$
DECLARE last_ timestamptz; before_ jsonb; report jsonb := '{}'; bad text[]; not_ text[]; started timestamptz := clock_timestamp(); list jsonb; done_ boolean := false;
        old_table text;
BEGIN
  PERFORM _chat_may_change(p_chat, p_vehicle);
  PERFORM pg_advisory_xact_lock(hashtextextended('harness changes ' || p_vehicle::text, 0));
  SELECT max(c.entered_at) INTO last_ FROM agent_chat_changes c WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'entered';
  IF last_ IS NULL THEN RAISE EXCEPTION 'Nothing of this chat is entered on this car' USING ERRCODE = 'P0002'; END IF;
  before_ := _harness_stands(p_vehicle);
  BEGIN
    PERFORM set_config('nuke.chat_changes', 'on', true);
    PERFORM _chat_change_open(p_vehicle);
    CREATE TEMP TABLE chat_back ON COMMIT DROP AS
      SELECT c.*, t.way, t.history, t.code_column FROM agent_chat_changes c JOIN agent_chat_change_targets t ON t.table_name = c.table_name
      WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'entered' AND c.entered_at = last_ AND t.way <> 'library';

    -- 1. does anything stand on it by now?
    SELECT array_agg(DISTINCT x.said) INTO not_ FROM (
      SELECT CASE
          WHEN b.act = 'retire' AND EXISTS (SELECT 1 FROM chat_live l WHERE l.table_name = b.table_name AND l.code = b.row_code) THEN format('%s %s is in the design again', b.table_name, b.row_code)
          WHEN b.act = 'retire' OR b.way IN ('list', 'insert') THEN NULL
          WHEN l.id IS NULL THEN format('%s %s was changed again since', b.table_name, b.row_code)
          WHEN b.act = 'set' AND b.way = 'in_place' AND nullif(l.doc->b.field, 'null') IS DISTINCT FROM b.becomes THEN format('%s %s: %s was changed again since', b.table_name, b.row_code, b.field) END AS said
      FROM chat_back b LEFT JOIN chat_live l ON l.table_name = b.table_name AND l.id = b.new_row_id) x WHERE x.said IS NOT NULL;
    IF not_ IS NOT NULL THEN RAISE EXCEPTION USING ERRCODE = 'CC000'; END IF;

    -- 2. the way back: a fresh copy of the old row for a replaced or retired one, the old value where a row was written in place
    CREATE TEMP TABLE chat_old (table_name text, id uuid, doc jsonb, PRIMARY KEY (table_name, id)) ON COMMIT DROP;
    FOR old_table IN SELECT x.table_name FROM agent_chat_change_targets x WHERE x.way = 'copy' LOOP
      EXECUTE format('INSERT INTO chat_old SELECT %1$L, r.id, to_jsonb(r) FROM public.%1$I r WHERE r.id IN (SELECT b.old_row_id FROM chat_back b WHERE b.table_name = %1$L)', old_table);
    END LOOP;
    INSERT INTO chat_plan (table_name, act, stands_for, old_id, new_id, code, doc)
    SELECT DISTINCT ON (b.table_name, b.old_row_id) b.table_name, 'back', b.old_row_id, CASE WHEN b.act <> 'retire' THEN b.new_row_id END, gen_random_uuid(), o.doc->>b.code_column, o.doc
    FROM chat_back b JOIN chat_old o ON o.table_name = b.table_name AND o.id = b.old_row_id WHERE b.way = 'copy' AND b.act <> 'add';
    INSERT INTO chat_plan (table_name, act, old_id, code)
    SELECT b.table_name, 'out', b.new_row_id, b.row_code FROM chat_back b WHERE b.act = 'add' AND b.history;
    INSERT INTO chat_plan (table_name, act, stands_for, old_id, new_id, code, doc)
    SELECT b.table_name, 'back', b.old_row_id, b.old_row_id, b.old_row_id, b.row_code,
           coalesce(jsonb_object_agg(b.field, b.was) FILTER (WHERE b.act = 'set'), '{}') || CASE WHEN bool_or(b.act = 'retire') THEN '{"is_superseded": false, "superseded_by": null}'::jsonb ELSE '{}' END
           || jsonb_build_object('chat_id', (SELECT e.chat_id FROM agent_chat_changes e WHERE e.new_row_id = b.old_row_id AND e.state = 'entered' AND e.entered_at < last_ ORDER BY e.entered_at DESC LIMIT 1))
    FROM chat_back b WHERE b.way = 'in_place' AND b.act IN ('set', 'retire') GROUP BY b.table_name, b.old_row_id, b.row_code;
    ANALYZE chat_plan;
    bad := _chat_change_apply();
    IF bad IS NOT NULL THEN
      not_ := bad; RAISE EXCEPTION USING ERRCODE = 'CC000';
    END IF;
    -- what came back, and what came along, are fresh copies; another change that made such a row goes on with the copy
    UPDATE agent_chat_changes e SET new_row_id = p.new_id FROM chat_plan p
    WHERE e.vehicle_id = p_vehicle AND e.state = 'entered' AND e.table_name = p.table_name AND e.new_row_id = p.stands_for AND p.new_id <> p.stands_for AND e.id NOT IN (SELECT b.id FROM chat_back b);
    SELECT b.was INTO list FROM chat_back b WHERE b.table_name = 'harness_splices';
    report := jsonb_build_object('steps', harness_refold(p_vehicle, list, CASE WHEN list IS NOT NULL THEN 'the list before a chat''s change, which was taken back' END,
                (SELECT b.was FROM chat_back b WHERE b.table_name = 'harness_segments')));

    -- 3. rows the chat added to a table without history: an open point is closed; an output, a box or a part goes, its content stays in the line
    UPDATE wiring_design_issues i SET resolved = true, resolution = 'Taken back with the changes it belonged to.' FROM chat_back b WHERE b.table_name = 'wiring_design_issues' AND i.id = b.new_row_id;
    UPDATE harness_nets x SET protection_pdm_channel_id = NULL FROM chat_back b
    WHERE b.table_name = 'pdm_channels' AND b.act = 'add' AND x.is_superseded AND x.protection_pdm_channel_id = b.new_row_id;
    DELETE FROM pdm_channels x USING chat_back b WHERE b.table_name = 'pdm_channels' AND b.act = 'add' AND x.id = b.new_row_id;
    DELETE FROM pdm_units x USING chat_back b WHERE b.table_name = 'pdm_units' AND b.act = 'add' AND x.id = b.new_row_id;
    DELETE FROM vehicle_build_manifest x USING chat_back b WHERE b.table_name = 'vehicle_build_manifest' AND b.act = 'add' AND x.id = b.new_row_id;

    report := report || jsonb_build_object('before', before_, 'after', _harness_stands(p_vehicle));
    UPDATE agent_chat_changes c SET state = 'taken_back', taken_back_at = now() WHERE c.chat_id = p_chat AND c.vehicle_id = p_vehicle AND c.state = 'entered' AND c.entered_at = last_;
    IF p_rehearse THEN RAISE EXCEPTION USING ERRCODE = 'CC000'; END IF;
    done_ := true;
  EXCEPTION WHEN SQLSTATE 'CC000' THEN NULL;
  END;
  PERFORM set_config('nuke.chat_changes', '', true);
  RETURN jsonb_build_object('taken_back', done_, 'rehearsed', p_rehearse, 'entered_at', last_, 'stands_in_the_way', to_jsonb(coalesce(not_[1:40], '{}')), 'in_the_way', coalesce(cardinality(not_), 0),
    'ms', round(extract(epoch FROM clock_timestamp() - started) * 1000)) || report;
END $$;
COMMENT ON FUNCTION public.chat_changes_take_back(uuid, uuid, boolean) IS 'Undoes the chat''s last entering on a car, forwards: fresh copies of the rows as they were, old values put back, everything derived done again. Refused when a later change stands on it. A rehearsal, the default, does the same and undoes it.';

-- The car's design or overlay an added row belongs to.
CREATE FUNCTION public._chat_change_parent(p_table text, p_vehicle uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE ids uuid[];
BEGIN
  EXECUTE format('SELECT array_agg(o.id) FROM public.%I o WHERE o.vehicle_id = $1', p_table) INTO ids USING p_vehicle;
  IF cardinality(ids) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'The car has % rows in %; an added row has to name the one it belongs to', coalesce(cardinality(ids), 0), p_table USING ERRCODE = '21000'; END IF;
  RETURN ids[1];
END $$;
COMMENT ON FUNCTION public._chat_change_parent(text, uuid) IS 'The car''s only row in a parent table (its harness design, its wiring overlay, its power box).';

-- 7. A loader that works from an older list does not undo a chat.
CREATE FUNCTION public.harness_chat_rows_stand() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE code_ text; car uuid;
BEGIN
  IF current_setting('nuke.chat_changes', true) = 'on' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION '% row % came from chat %; only chat_changes_enter and chat_changes_take_back put it aside', TG_TABLE_NAME, OLD.id, OLD.chat_id USING ERRCODE = '55000';
  END IF;
  IF TG_TABLE_NAME = 'harness_endpoints' THEN
    code_ := to_jsonb(NEW)->>'code'; SELECT d.vehicle_id INTO car FROM harness_designs d WHERE d.id = (to_jsonb(NEW)->>'design_id')::uuid;
  ELSE
    code_ := to_jsonb(NEW)->>'circuit_code'; SELECT o.vehicle_id INTO car FROM vehicle_wiring_overlays o WHERE o.id = (to_jsonb(NEW)->>'overlay_id')::uuid;
  END IF;
  IF EXISTS (SELECT 1 FROM agent_chat_changes c WHERE c.vehicle_id = car AND c.table_name = TG_TABLE_NAME AND c.row_code = code_ AND c.act = 'retire' AND c.state = 'entered') THEN
    RAISE EXCEPTION '% % left the design in a chat; bring it back with a change of its own', TG_TABLE_NAME, code_ USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END $$;
COMMENT ON FUNCTION public.harness_chat_rows_stand() IS 'Trigger: outside chat_changes_enter and chat_changes_take_back, a row a chat made cannot be put aside, and a plug or wire a chat retired cannot come in again.';
CREATE TRIGGER chat_rows_stand BEFORE UPDATE OF is_superseded ON public.harness_endpoints FOR EACH ROW
  WHEN (NEW.is_superseded AND NOT OLD.is_superseded AND OLD.chat_id IS NOT NULL) EXECUTE FUNCTION public.harness_chat_rows_stand();
CREATE TRIGGER chat_rows_stand BEFORE UPDATE OF is_superseded ON public.vehicle_custom_circuits FOR EACH ROW
  WHEN (NEW.is_superseded AND NOT OLD.is_superseded AND OLD.chat_id IS NOT NULL) EXECUTE FUNCTION public.harness_chat_rows_stand();
CREATE TRIGGER chat_rows_stand BEFORE UPDATE OF is_superseded ON public.wire_termination_specs FOR EACH ROW
  WHEN (NEW.is_superseded AND NOT OLD.is_superseded AND OLD.chat_id IS NOT NULL) EXECUTE FUNCTION public.harness_chat_rows_stand();
CREATE TRIGGER chat_retired_stays_out BEFORE INSERT ON public.harness_endpoints FOR EACH ROW
  WHEN (NOT NEW.is_superseded AND NEW.chat_id IS NULL) EXECUTE FUNCTION public.harness_chat_rows_stand();
CREATE TRIGGER chat_retired_stays_out BEFORE INSERT ON public.vehicle_custom_circuits FOR EACH ROW
  WHEN (NOT NEW.is_superseded AND NEW.chat_id IS NULL) EXECUTE FUNCTION public.harness_chat_rows_stand();

-- 8. For the person.
CREATE FUNCTION public.chat_changes(p_chat uuid, p_after integer DEFAULT 0, p_limit integer DEFAULT 200) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM agent_chats k WHERE k.id = p_chat AND k.user_id = auth.uid()) THEN
    RAISE EXCEPTION 'This chat is not yours' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_build_object('chat', p_chat,
    'counts', coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.vehicle_id, x.place, x.act, x.state) FROM (
        SELECT c.vehicle_id, t.place, c.table_name, c.act, c.state, count(*) AS lines, count(DISTINCT coalesce(c.new_row_id, c.old_row_id, c.id)) AS rows,
               count(*) FILTER (WHERE c.needs IS NOT NULL) AS waiting, count(*) FILTER (WHERE c.refused IS NOT NULL) AS refused, max(c.entered_at) AS entered_at, max(c.taken_back_at) AS taken_back_at
        FROM agent_chat_changes c JOIN agent_chat_change_targets t ON t.table_name = c.table_name WHERE c.chat_id = p_chat GROUP BY 1, 2, 3, 4, 5) x), '[]'),
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('n', c.n, 'car', c.vehicle_id, 'piece', c.piece, 'table', c.table_name, 'act', c.act, 'row', c.row_code, 'field', c.field, 'was', c.was,
                         'becomes', c.becomes, 'source', c.source, 'why', c.why, 'needs', c.needs, 'refused', c.refused, 'state', c.state) ORDER BY c.n)
      FROM (SELECT x.* FROM agent_chat_changes x WHERE x.chat_id = p_chat AND x.n > coalesce(p_after, 0) ORDER BY x.n LIMIT least(greatest(coalesce(p_limit, 200), 1), 500)) c), '[]'));
END $$;
COMMENT ON FUNCTION public.chat_changes(uuid, integer, integer) IS 'The signed-in person reads what their chat changed, wants to change, or took back: counts per table, and the lines after line p_after, at most 500 at a time.';

REVOKE ALL ON FUNCTION public._chat_may_change(uuid, uuid), public.harness_splice_list(uuid), public.harness_piece_marks(uuid), public.harness_refold(uuid, jsonb, text, jsonb), public._harness_stands(uuid), public._chat_change_open(uuid),
  public._chat_change_apply(), public._harness_worse(jsonb, jsonb), public._chat_change_parent(text, uuid), public.chat_changes_land(uuid, uuid, jsonb), public.chat_changes_enter(uuid, uuid, boolean),
  public.chat_changes_take_back(uuid, uuid, boolean), public.harness_chat_rows_stand(), public.chat_changes(uuid, integer, integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.harness_splice_list(uuid), public.harness_piece_marks(uuid), public.harness_refold(uuid, jsonb, text, jsonb), public.chat_changes_land(uuid, uuid, jsonb), public.chat_changes_enter(uuid, uuid, boolean),
  public.chat_changes_take_back(uuid, uuid, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.chat_changes(uuid, integer, integer) TO authenticated;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES (
  'chat-wire-ends-cited',
  'A wire end a chat gave a contact has a citation that names this contact',
  $sql$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.harness_evidence e JOIN public.vehicle_observations o ON o.id = e.observation_id
          WHERE e.row_kind = 'termination' AND e.row_id = t.id AND e.relation = 'supports' AND position(t.terminal_contact_pn IN o.content_text) > 0)) AS left_n, count(*) AS of_n
        FROM public.wire_termination_specs t WHERE t.chat_id IS NOT NULL AND NOT t.is_superseded AND t.terminal_contact_pn IS NOT NULL$sql$,
  'supabase/migrations/20261231143500_agent_chat_changes.sql')
ON CONFLICT (key) DO NOTHING;
COMMIT;
