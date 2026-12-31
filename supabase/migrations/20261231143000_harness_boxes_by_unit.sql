-- A harness knows its power box by the car's own unit, not by two names in the code.
--
-- WHY. A wire end (wire_termination_specs) sits on a plug (harness_endpoints.code, 'PDM30-A') and a contact (cavity, 'A05'). Whether that contact is an
-- output, and which one, is in the box's pin library (device_pin_maps); which box the car has is in pdm_units; the output's limit is in pdm_channels.
-- Four places joined those on their own and named the two boxes one harness had in September: fold_harness_net_protection (a pattern for the
-- plugs, two more for the output a wire's design names), v_harness_pdm_protection_check (the same two), and the short-circuit measure of
-- v_harness_coverage. A design with any other box would read "no protection", and its supplies could join a ground without the measure seeing it.
-- They also compared contacts in capitals. That is right for a plug numbered A05. It is wrong for a round one, where contact B is an output and
-- contact b is the battery's minus.
--
-- WHAT CHANGES
--   v_harness_box_outputs          new: one row per live wire end on an output contact of a power box, with the car's channel. The one place that joins them.
--   fold_harness_net_protection    reads that view; an output named in a wire's design may name any box.
--   v_harness_pdm_protection_check the same.
--   v_harness_coverage             the short-circuit measure reads that view.
--   carry_harness_termination_evidence   a citation that names a terminal, a seal, a wedge or a gauge the new wire end no longer has is not carried to
--                                  it. It copied every citation by plug, wire and cavity, so an end given another terminal kept the proof of the old one.
--   route_harness_segments         a route over a branch that left the design steps back when no other path took its place, and so does the route of a piece that left
--                                  it. Both kept their route.
--   conform_harness_segments       a piece of wire (harness_segments) takes after its wire: decided when the wire is and none of its ends is on a plug the piece's
--                                  note names, and, while it is not cut, the wire's size and colour. Those stayed as they were when the piece was made.
--                                  An end that left the design is unknown again, and a concept wire that has no piece gets one.
--   refold_harness_nets            a net that no live wire belongs to steps back. A net takes the name its wires give it now: it kept the name of a joint they had left, and
--                                  the fold failed when the joint came back and wanted its name.
--   key_harness_segments           a piece of wire carries the open options of the plugs it lands on, and only those. A link it had from a plug it has left stayed:
--                                  139 of 1,183 (read 2026-12-31).
--   carry_harness_plug_facts       new: citations and open questions of a replaced plug also hang on the plug that took its place. The loader wrote them once,
--                                  for the plug of the day: 132 of 177 plug citations sit on plugs that were replaced since (read 2026-12-31).
--   wiring_decisions.work_status   also 'deferred': a question put off on purpose, neither open nor decided.
-- For the harness that exists the answers stay the same: 39 nets protected from a pin, 0 wires that disagree with the design. Its next rebuild tidies up once:
-- one net without a wire steps back, five nets take the name of their wires, one piece takes its wire's size, 117 stale option links go and 20 come, 132 plug
-- citations and 8 open questions move to the plugs that took over (rehearsed 2026-12-31 on a copy of its rows; a second rebuild changes nothing).
-- Contract: supabase/sql/test_harness_boxes_by_unit.sql. Undo: supabase/rollbacks/20261231143000_harness_boxes_by_unit_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.carry_harness_termination_evidence(uuid)', '2fff1b67741c765e674ed6da23ffd0b1'),
    ('public.conform_harness_segments(uuid)', '94b09dbda2e98b4b4df22ea57e9292d7'),
    ('public.fold_harness_net_protection(uuid)', 'c881d555d1a94dd21cb87c8ad83bd94d'),
    ('public.key_harness_segments(uuid)', '72121caf44d5e1c635053ae9a7a34833'),
    ('public.refold_harness_nets(uuid)', 'c0cebdbdf6878d504366279b9fa022eb'),
    ('public.route_harness_segments(uuid)', '4fbc8d1f3ce747b111240cb614bcbd26')) v(fn, was)
  LOOP
    IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure(r.fn)) IS DISTINCT FROM r.was THEN
      RAISE EXCEPTION '% is not the body this starts from; read it again and carry the change over', r.fn USING ERRCODE = '55000';
    END IF;
  END LOOP;
END $guard$;

-- 1. Which output a wire end lands on.
CREATE VIEW public.v_harness_box_outputs WITH (security_invoker = true) AS
SELECT t.vehicle_id, t.id AS termination_id, t.circuit_id AS wire_id, e.code AS plug, t.cavity, p.device_model AS box, p.pin_number, p.pin_function,
       o.n AS output_number, ch.id AS pdm_channel_id
FROM public.wire_termination_specs t
JOIN public.harness_endpoints e ON e.id = t.endpoint_id
JOIN public.device_pin_maps p ON p.device_family = 'pdm' AND p.firmware_version IS NULL
     AND p.device_model = split_part(e.code, '-', 1) AND p.connector_name = 'Connector_' || split_part(e.code, '-', 2)
     AND CASE WHEN p.pin_number LIKE split_part(e.code, '-', 2) || '-%'            -- a round plug: 'D-A' is contact A of plug D, case kept
              THEN p.pin_number = split_part(e.code, '-', 2) || '-' || btrim(t.cavity)
              ELSE regexp_replace(upper(p.pin_number), '^([A-Z]+)0*([0-9]+)$', '\1\2') = regexp_replace(upper(btrim(t.cavity)), '^([A-Z]+)0*([0-9]+)$', '\1\2') END
CROSS JOIN LATERAL (SELECT coalesce(substring(p.pin_function FROM '^OUT([0-9]+)'), substring(p.pin_function FROM '^Output ([0-9]+)'))::int AS n) o
LEFT JOIN public.pdm_units u ON u.vehicle_id = t.vehicle_id AND u.model = 'MoTeC ' || p.device_model
LEFT JOIN public.pdm_channels ch ON ch.pdm_unit_id = u.id AND ch.channel_number = o.n
WHERE NOT coalesce(t.is_superseded, false) AND o.n IS NOT NULL;
COMMENT ON VIEW public.v_harness_box_outputs IS 'One row per live wire end on an output contact of a power box: the plug and contact, the box''s own pin from device_pin_maps, the output''s number, and the car''s pdm_channels row for it (null when the car has no such unit). Read by the protection fold, its check and the short-circuit measure.';
REVOKE ALL ON public.v_harness_box_outputs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_harness_box_outputs TO anon, authenticated, service_role;

-- 2. What protects a net: the outputs its wires land on, for whichever box the car has.
CREATE OR REPLACE FUNCTION public.fold_harness_net_protection(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE added int; repointed int; cleared int; from_pin int; from_design int; conflicts int; limited int; sets int; paralleled int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS fold_protection_pins (net_id uuid, channel_id uuid, fuse numeric, channel_number int, basis text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS fold_protection_target (net_id uuid PRIMARY KEY, channel_id uuid, channel_ids uuid[], basis text, by_pin boolean) ON COMMIT DROP;
  TRUNCATE fold_protection_pins, fold_protection_target;

  -- Every PDM output pin a live segment of the net lands on.
  INSERT INTO fold_protection_pins
  SELECT DISTINCT s.net_id, ch.id, ch.fuse_rating_amps, ch.channel_number, b.plug || ' ' || b.cavity || ' = ' || b.pin_function
  FROM public.harness_segments s
  JOIN public.harness_nets n ON n.id = s.net_id AND NOT n.is_superseded
  JOIN public.v_harness_box_outputs b ON b.termination_id IN (s.from_termination_id, s.to_termination_id)
  JOIN public.pdm_channels ch ON ch.id = b.pdm_channel_id
  WHERE s.vehicle_id = p_vehicle_id AND n.vehicle_id = p_vehicle_id AND NOT s.is_superseded;

  WITH nets AS (SELECT id FROM public.harness_nets WHERE vehicle_id = p_vehicle_id AND NOT is_superseded),
  pin AS (
    SELECT q.net_id,
           (array_agg(q.channel_id ORDER BY q.fuse DESC NULLS LAST, q.channel_number))[1] AS channel_id,
           array_agg(q.channel_id ORDER BY q.fuse DESC NULLS LAST, q.channel_number) AS channel_ids,
           string_agg(q.basis, '; ' ORDER BY q.fuse DESC NULLS LAST, q.channel_number) AS basis
    FROM (SELECT DISTINCT ON (net_id, channel_id) * FROM fold_protection_pins ORDER BY net_id, channel_id, basis) q
    GROUP BY q.net_id),
  design AS (
    SELECT s.net_id, min(ch.id::text)::uuid AS channel_id, count(DISTINCT ch.id) AS n_outputs,
           string_agg(DISTINCT c.circuit_code || ' from ' || d.box || ':OUT' || d.n, ', ') AS basis
    FROM public.harness_segments s
    JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
    CROSS JOIN LATERAL (SELECT coalesce(substring(c.from_component FROM '(PDM[0-9]+):OUT[0-9]+'), substring(c.from_component FROM 'SPL-(PDM[0-9]+)-OUT[0-9]+')) AS box,
                               coalesce(substring(c.from_component FROM 'PDM[0-9]+:OUT([0-9]+)'), substring(c.from_component FROM 'SPL-PDM[0-9]+-OUT([0-9]+)'))::int AS n) d
    JOIN public.pdm_units u ON u.vehicle_id = s.vehicle_id AND u.model = 'MoTeC ' || d.box
    JOIN public.pdm_channels ch ON ch.pdm_unit_id = u.id AND ch.channel_number = d.n
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.net_id IN (SELECT id FROM nets) AND d.box IS NOT NULL
    GROUP BY s.net_id)
  INSERT INTO fold_protection_target (net_id, channel_id, channel_ids, basis, by_pin)
  SELECT n.id,
         coalesce(pin.channel_id, CASE WHEN design.n_outputs = 1 THEN design.channel_id END),
         coalesce(pin.channel_ids, CASE WHEN design.n_outputs = 1 THEN ARRAY[design.channel_id] END),
         CASE WHEN pin.channel_id IS NOT NULL AND cardinality(pin.channel_ids) > 1
                THEN 'paralleled PDM output pins (' || pin.basis || ')'
              WHEN pin.channel_id IS NOT NULL THEN 'the PDM output pin (' || pin.basis || ')'
              WHEN design.n_outputs = 1 THEN 'the output the design names (' || design.basis || '); no wire end lands on a PDM pin' END,
         pin.channel_id IS NOT NULL
  FROM nets n LEFT JOIN pin ON pin.net_id = n.id LEFT JOIN design ON design.net_id = n.id;

  SELECT count(*) FILTER (WHERE by_pin), count(*) FILTER (WHERE channel_id IS NOT NULL AND NOT by_pin),
         count(*) FILTER (WHERE cardinality(channel_ids) > 1)
    INTO from_pin, from_design, paralleled
  FROM fold_protection_target;

  UPDATE public.harness_nets n SET protection_pdm_channel_id = f.channel_id,
         method = n.method || '; protection (RSI pass 13 fold): ' || f.basis
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NOT NULL AND n.protection_pdm_channel_id IS NULL;
  GET DIAGNOSTICS added = ROW_COUNT;
  UPDATE public.harness_nets n SET protection_pdm_channel_id = f.channel_id,
         method = n.method || '; protection re-pointed (RSI pass 13 fold): ' || f.basis
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NOT NULL AND n.protection_pdm_channel_id IS DISTINCT FROM f.channel_id;
  GET DIAGNOSTICS repointed = ROW_COUNT;
  UPDATE public.harness_nets n SET protection_pdm_channel_id = NULL,
         method = n.method || '; protection cleared (RSI pass 13 fold): no wire end on a PDM output pin and no output named by its wires'
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NULL AND n.protection_pdm_channel_id IS NOT NULL;
  GET DIAGNOSTICS cleared = ROW_COUNT;
  -- RSI pass 27: the whole set of outputs on the net.
  UPDATE public.harness_nets n SET protection_pdm_channel_ids = f.channel_ids,
         method = n.method || CASE WHEN cardinality(f.channel_ids) > 1 THEN '; paralleled outputs (RSI pass 27): ' || f.basis ELSE '' END
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND n.protection_pdm_channel_ids IS DISTINCT FROM f.channel_ids;
  GET DIAGNOSTICS sets = ROW_COUNT;

  -- Limit and load from the protecting outputs (RSI pass 15, summed over paralleled outputs since pass 27): the sum of
  -- the programmed limits when every output in the set is set; the sum of the outputs' distinct cited loads when each
  -- output's every load sits in this net (a load split over several nets is not divided).
  UPDATE public.harness_nets n
  SET protection_setting_a = x.setting,
      nominal_current_a = coalesce(x.load, CASE WHEN n.method LIKE '%limit and load (RSI pass 15)%' THEN NULL ELSE n.nominal_current_a END),
      method = n.method || '; limit and load (RSI pass 15): ' || x.basis
  FROM (
    SELECT n2.id,
           CASE WHEN bool_and(ch.setting_status = 'set') THEN sum(ch.max_current_setting_a) END AS setting,
           CASE WHEN bool_and(ch.load_a IS NOT NULL AND cardinality(ch.setting_loads) > 0
                              AND NOT EXISTS (SELECT 1 FROM unnest(ch.setting_loads) lw(code)
                                              WHERE NOT EXISTS (SELECT 1 FROM public.harness_segments s
                                                                JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
                                                                WHERE s.net_id = n2.id AND NOT s.is_superseded AND c.circuit_code = lw.code)))
                THEN (SELECT sum(dl.load_a) FROM (SELECT DISTINCT ch2.load_a, ch2.setting_loads FROM public.pdm_channels ch2
                                                   WHERE ch2.id = ANY (n2.protection_pdm_channel_ids)) dl) END AS load,
           string_agg(replace(u.model, 'MoTeC ', '') || ' OUT' || ch.channel_number || ' ' || coalesce(ch.setting_status, 'not in the design''s settings')
                        || coalesce(', limit ' || ch.max_current_setting_a || ' A', '') || coalesce(', load ' || ch.load_a || ' A', ''),
                      ' + ' ORDER BY array_position(n2.protection_pdm_channel_ids, ch.id))
             || CASE WHEN count(*) > 1 THEN ' (paralleled: the limits add)' ELSE '' END AS basis
    FROM public.harness_nets n2
    JOIN public.pdm_channels ch ON ch.id = ANY (coalesce(n2.protection_pdm_channel_ids, ARRAY[n2.protection_pdm_channel_id]))
    JOIN public.pdm_units u ON u.id = ch.pdm_unit_id
    WHERE n2.vehicle_id = p_vehicle_id AND NOT n2.is_superseded AND n2.protection_pdm_channel_id IS NOT NULL
    GROUP BY n2.id) x
  WHERE n.id = x.id
    AND (n.protection_setting_a IS DISTINCT FROM x.setting
         OR (x.load IS NOT NULL AND n.nominal_current_a IS DISTINCT FROM x.load)
         OR (x.load IS NULL AND n.method LIKE '%limit and load (RSI pass 15)%' AND n.nominal_current_a IS NOT NULL));
  GET DIAGNOSTICS limited = ROW_COUNT;

  SELECT count(*) INTO conflicts FROM public.v_harness_pdm_protection_check
  WHERE vehicle_id = p_vehicle_id AND NOT agrees;
  RETURN jsonb_build_object('nets_protected_from_a_pin', from_pin, 'nets_protected_from_the_design', from_design,
                            'nets_with_paralleled_outputs', paralleled, 'protection_added', added,
                            'protection_repointed', repointed, 'protection_cleared', cleared, 'output_sets_written', sets,
                            'nets_given_limit_or_load', limited, 'wires_disagreeing_with_the_design', conflicts);
END $function$;

CREATE OR REPLACE VIEW public.v_harness_pdm_protection_check AS
 WITH w AS (
         SELECT o.vehicle_id,
            c.id AS wire_id,
            c.circuit_code,
            ((COALESCE("substring"(c.from_component, '(PDM[0-9]+):OUT[0-9]+'::text), "substring"(c.from_component, 'SPL-(PDM[0-9]+)-OUT[0-9]+'::text)) || ' OUT'::text) || COALESCE("substring"(c.from_component, 'PDM[0-9]+:OUT([0-9]+)'::text), "substring"(c.from_component, 'SPL-PDM[0-9]+-OUT([0-9]+)'::text))) AS declared_output
           FROM ((vehicle_custom_circuits c
             JOIN vehicle_wiring_overlays o ON ((o.id = c.overlay_id)))
             JOIN vehicles v ON (((v.id = o.vehicle_id) AND (v.is_public IS TRUE))))
          WHERE ((NOT COALESCE(c.is_superseded, false)) AND (c.design_status = 'decided'::text) AND (c.from_component ~ '(PDM[0-9]+):OUT[0-9]+|SPL-(PDM[0-9]+)-OUT[0-9]+'::text))
        )
 SELECT w.vehicle_id,
    w.wire_id,
    w.circuit_code,
    w.declared_output,
    p.protected_by,
    COALESCE((w.declared_output = ANY (p.outputs)), false) AS agrees
   FROM (w
     LEFT JOIN LATERAL ( SELECT string_agg(DISTINCT ((replace(u.model, 'MoTeC '::text, ''::text) || ' OUT'::text) || ch.channel_number), ', '::text) AS protected_by,
            array_agg(DISTINCT ((replace(u.model, 'MoTeC '::text, ''::text) || ' OUT'::text) || ch.channel_number)) AS outputs
           FROM (((harness_segments s
             JOIN harness_nets n ON (((n.id = s.net_id) AND (NOT n.is_superseded))))
             JOIN pdm_channels ch ON ((ch.id = ANY (COALESCE(n.protection_pdm_channel_ids, ARRAY[n.protection_pdm_channel_id])))))
             JOIN pdm_units u ON ((u.id = ch.pdm_unit_id)))
          WHERE ((s.vehicle_custom_circuit_id = w.wire_id) AND (NOT s.is_superseded))) p ON (true));

-- 3. The scoreboard's short-circuit check reads the same view. Its text is 29 KB, so only this clause is exchanged, and only if it is there once.
DO $scoreboard$
DECLARE d text := pg_get_viewdef('public.v_harness_coverage'::regclass, true); a int; z int; old_ text;
BEGIN
  a := position('e.code ~ ''^PDM(15|30)-[AB]$''::text AND (EXISTS (' IN d);
  IF a = 0 THEN RAISE EXCEPTION 'v_harness_coverage no longer has the clause this exchanges; read it again' USING ERRCODE = '55000'; END IF;
  z := position('IS NOT NULL))' IN substr(d, a));
  old_ := substr(d, a, z + length('IS NOT NULL))') - 1);
  IF length(old_) - length(replace(old_, 'device_pin_maps', '')) <> length('device_pin_maps') OR position(old_ IN substr(d, a + length(old_))) > 0 THEN
    RAISE EXCEPTION 'the clause in v_harness_coverage is not the one this was written for: %', left(old_, 900) USING ERRCODE = '55000';
  END IF;
  EXECUTE 'CREATE OR REPLACE VIEW public.v_harness_coverage AS ' || replace(d, old_, 'EXISTS (SELECT 1 FROM public.v_harness_box_outputs b WHERE b.termination_id = t.id)');
END $scoreboard$;

-- 4. Evidence follows a replaced wire end only for what the end still has.
CREATE OR REPLACE FUNCTION public.carry_harness_termination_evidence(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_links int; n_ends int;
BEGIN
  WITH src AS (
    SELECT DISTINCT h.vehicle_id, h.observation_id, h.field, h.relation, s.id AS live_end
    FROM public.harness_evidence h
    JOIN public.wire_termination_specs p ON p.id = h.row_id AND p.is_superseded IS TRUE AND p.vehicle_id = p_vehicle_id
    JOIN public.harness_endpoints pe ON pe.id = p.endpoint_id
    JOIN public.vehicle_custom_circuits pc ON pc.id = p.circuit_id
    JOIN public.wire_termination_specs s ON s.vehicle_id = p.vehicle_id AND NOT coalesce(s.is_superseded, false)
         AND coalesce(btrim(s.cavity), '') = coalesce(btrim(p.cavity), '')
    JOIN public.harness_endpoints se ON se.id = s.endpoint_id AND se.code = pe.code AND se.design_id = pe.design_id
    JOIN public.vehicle_custom_circuits sc ON sc.id = s.circuit_id AND sc.overlay_id = pc.overlay_id
         AND sc.circuit_code = pc.circuit_code AND NOT coalesce(sc.is_superseded, false)
    JOIN public.vehicle_observations o ON o.id = h.observation_id
    WHERE h.row_kind = 'termination' AND h.vehicle_id = p_vehicle_id
      -- What a citation says about a part or a gauge this end no longer has stays with the row it was said of.
      AND NOT EXISTS (SELECT 1 FROM (VALUES (p.terminal_contact_pn, s.terminal_contact_pn), (p.pin_seal_pn, s.pin_seal_pn), (p.wedge_lock_pn, s.wedge_lock_pn),
                                            (pc.wire_gauge_awg || ' AWG', sc.wire_gauge_awg || ' AWG')) v(was, is_now)
                      WHERE length(btrim(v.was)) >= 4 AND v.was IS DISTINCT FROM v.is_now AND position(v.was IN coalesce(o.content_text, '')) > 0)),
  ins AS (
    INSERT INTO public.harness_evidence (vehicle_id, observation_id, row_kind, row_id, field, relation)
    SELECT x.vehicle_id, x.observation_id, 'termination', x.live_end, x.field, x.relation
    FROM src x
    WHERE NOT EXISTS (SELECT 1 FROM public.harness_evidence e2
                      WHERE e2.row_kind = 'termination' AND e2.row_id = x.live_end AND e2.observation_id = x.observation_id
                        AND e2.relation = x.relation AND e2.field IS NOT DISTINCT FROM x.field)
    RETURNING row_id)
  SELECT count(*), count(DISTINCT row_id) INTO n_links, n_ends FROM ins;
  RETURN jsonb_build_object('links_carried', n_links, 'ends_given_links', n_ends);
END $function$;

-- 5. A route never runs over a branch that left the design.
CREATE OR REPLACE FUNCTION public.route_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_changed int; n_iter int := 0; n_routed int; n_rerouted int; n_kept int; n_same int; n_unjoined int; n_unplaced int; n_lost int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS rt_edge (a text, b text, landmark_id uuid, w numeric) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_seg (seg_id uuid PRIMARY KEY, a text, b text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_dist (src text, node text, d numeric, prev_node text, prev_lm uuid, PRIMARY KEY (src, node)) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_path (seg_id uuid, seq int, landmark_id uuid) ON COMMIT DROP;
  TRUNCATE rt_edge, rt_seg, rt_dist, rt_path;

  -- the graph: live branches between live points, both ways, on point codes
  INSERT INTO rt_edge
  SELECT x.a, x.b, l.id, l.distance_in
  FROM public.vehicle_harness_landmarks l
  JOIN public.harness_topology_nodes f ON f.id = l.from_node_id
  JOIN public.harness_topology_nodes t ON t.id = l.to_node_id
  CROSS JOIN LATERAL (VALUES (f.node_code, t.node_code), (t.node_code, f.node_code)) x(a, b)
  WHERE l.vehicle_id = p_vehicle_id AND NOT l.is_superseded AND l.distance_in > 0 AND f.node_code <> t.node_code
    AND EXISTS (SELECT 1 FROM public.harness_topology_nodes lf WHERE lf.vehicle_id = p_vehicle_id AND lf.node_code = f.node_code AND NOT lf.is_superseded AND lf.pos_x_m IS NOT NULL)
    AND EXISTS (SELECT 1 FROM public.harness_topology_nodes lt WHERE lt.vehicle_id = p_vehicle_id AND lt.node_code = t.node_code AND NOT lt.is_superseded AND lt.pos_x_m IS NOT NULL);

  -- each live segment's two plugs' standing points
  INSERT INTO rt_seg
  SELECT s.id, na.node_code, nb.node_code
  FROM public.harness_segments s
  JOIN public.wire_termination_specs ta ON ta.id = s.from_termination_id
  JOIN public.harness_endpoints ea ON ea.id = ta.endpoint_id
  JOIN public.wire_termination_specs tb ON tb.id = s.to_termination_id
  JOIN public.harness_endpoints eb ON eb.id = tb.endpoint_id
  LEFT JOIN public.harness_topology_nodes na ON na.id = ea.topology_node_id AND NOT na.is_superseded AND na.pos_x_m IS NOT NULL
  LEFT JOIN public.harness_topology_nodes nb ON nb.id = eb.topology_node_id AND NOT nb.is_superseded AND nb.pos_x_m IS NOT NULL
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;
  SELECT count(*) FILTER (WHERE a IS NULL OR b IS NULL), count(*) FILTER (WHERE a = b) INTO n_unplaced, n_same FROM rt_seg;

  -- shortest paths from every source point a segment needs, by repeated relaxation
  INSERT INTO rt_dist SELECT DISTINCT a, a, 0::numeric, NULL::text, NULL::uuid FROM rt_seg WHERE a IS NOT NULL AND b IS NOT NULL AND a <> b;
  LOOP
    n_iter := n_iter + 1;
    INSERT INTO rt_dist (src, node, d, prev_node, prev_lm)
    SELECT DISTINCT ON (d.src, e.b) d.src, e.b, d.d + e.w, d.node, e.landmark_id
    FROM rt_dist d JOIN rt_edge e ON e.a = d.node
    ORDER BY d.src, e.b, d.d + e.w, e.landmark_id
    ON CONFLICT (src, node) DO UPDATE SET d = EXCLUDED.d, prev_node = EXCLUDED.prev_node, prev_lm = EXCLUDED.prev_lm
    WHERE EXCLUDED.d < rt_dist.d - 0.0001;
    GET DIAGNOSTICS n_changed = ROW_COUNT;
    EXIT WHEN n_changed = 0 OR n_iter > 200;
  END LOOP;

  -- each segment's path, walked back from its far point
  WITH RECURSIVE walk(seg_id, src, node, lm, depth) AS (
    SELECT s.seg_id, s.a, d.prev_node, d.prev_lm, 1
    FROM rt_seg s JOIN rt_dist d ON d.src = s.a AND d.node = s.b
    WHERE s.a <> s.b AND d.prev_lm IS NOT NULL
    UNION ALL
    SELECT w.seg_id, w.src, d.prev_node, d.prev_lm, w.depth + 1
    FROM walk w JOIN rt_dist d ON d.src = w.src AND d.node = w.node
    WHERE d.prev_lm IS NOT NULL AND w.depth < 100)
  INSERT INTO rt_path
  SELECT seg_id, row_number() OVER (PARTITION BY seg_id ORDER BY depth DESC), lm FROM walk;
  SELECT count(*) INTO n_unjoined FROM rt_seg s
  WHERE s.a IS NOT NULL AND s.b IS NOT NULL AND s.a <> s.b AND NOT EXISTS (SELECT 1 FROM rt_path p WHERE p.seg_id = s.seg_id);

  -- write where the path is new or changed
  CREATE TEMP TABLE IF NOT EXISTS rt_change (seg_id uuid PRIMARY KEY, had boolean) ON COMMIT DROP;
  TRUNCATE rt_change;
  INSERT INTO rt_change
  SELECT p.seg_id, EXISTS (SELECT 1 FROM public.harness_routings r WHERE r.segment_id = p.seg_id AND NOT r.is_superseded)
  FROM (SELECT DISTINCT seg_id FROM rt_path) p
  WHERE (SELECT array_agg(landmark_id ORDER BY seq) FROM rt_path q WHERE q.seg_id = p.seg_id)
        IS DISTINCT FROM (SELECT array_agg(r.landmark_id ORDER BY r.seq) FROM public.harness_routings r WHERE r.segment_id = p.seg_id AND NOT r.is_superseded);
  SELECT count(*) FILTER (WHERE NOT had), count(*) FILTER (WHERE had) INTO n_routed, n_rerouted FROM rt_change;
  SELECT count(DISTINCT seg_id) - n_routed - n_rerouted INTO n_kept FROM rt_path;

  UPDATE public.harness_routings r SET is_superseded = true
  FROM rt_change c WHERE r.segment_id = c.seg_id AND NOT r.is_superseded;
  INSERT INTO public.harness_routings (segment_id, landmark_id, seq, source, observed_at, trust)
  SELECT p.seg_id, p.landmark_id, p.seq, 'route_harness_segments: the shortest chain of live branches between the plugs'' standing points (RSI pass 33)',
         now(), 'T3'
  FROM rt_path p JOIN rt_change c ON c.seg_id = p.seg_id;

  -- a route over a branch that left the design steps back whole when no other path took its place; so does the route of a piece that left it
  UPDATE public.harness_routings r SET is_superseded = true
  WHERE NOT r.is_superseded AND (r.segment_id IN (
    SELECT o.segment_id FROM public.harness_routings o JOIN public.vehicle_harness_landmarks l ON l.id = o.landmark_id
    WHERE l.vehicle_id = p_vehicle_id AND l.is_superseded AND NOT o.is_superseded)
    OR r.segment_id IN (SELECT s.id FROM public.harness_segments s WHERE s.vehicle_id = p_vehicle_id AND s.is_superseded));
  GET DIAGNOSTICS n_lost = ROW_COUNT;

  RETURN jsonb_build_object('segments_routed', n_routed, 'branches_of_lost_routes', n_lost, 'segments_rerouted', n_rerouted, 'segments_unchanged', n_kept,
                            'segments_plugs_share_a_point', n_same, 'segments_points_not_joined', n_unjoined,
                            'segments_with_an_unplaced_plug', n_unplaced, 'relaxation_rounds', n_iter);
END $function$;

-- 6. A piece of wire takes after its wire, and a net has at least one.
CREATE OR REPLACE FUNCTION public.conform_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_todo int; n_nets int; n_updated int; n_inserted int; n_retired int; n_skipped int; n_settled int; n_resized int; n_concept int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS conf_w (wire_id uuid PRIMARY KEY, code text, from_endpoint_id uuid, to_endpoint_id uuid, gauge int,
    colour text, wire_type text, planned numeric, source text, observed_at timestamptz, trust text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_hop (wire_id uuid, n int, hops int, from_term uuid, to_term uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_seg (seg_id uuid PRIMARY KEY, wire_id uuid, from_term uuid, to_term uuid, created_at timestamptz) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_match (seg_id uuid PRIMARY KEY, wire_id uuid, hop_n int) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_pair (seg_id uuid, wire_id uuid, hop_n int) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_net (wire_id uuid PRIMARY KEY, net_id uuid, signal_id uuid, net_code text) ON COMMIT DROP;
  TRUNCATE conf_w, conf_hop, conf_seg, conf_match, conf_pair, conf_net;

  INSERT INTO conf_w
  SELECT c.id, c.circuit_code, c.from_endpoint_id, c.to_endpoint_id, c.wire_gauge_awg, c.wire_color, c.wire_type, c.planned_length_ft,
         coalesce(c.source, 'vehicle_custom_circuits ' || c.circuit_code), coalesce(c.observed_at, c.created_at), coalesce(c.trust, 'T3')
  FROM public.vehicle_custom_circuits c JOIN public.vehicle_wiring_overlays o ON o.id = c.overlay_id
  WHERE o.vehicle_id = p_vehicle_id AND NOT coalesce(c.is_superseded, false) AND c.design_status = 'decided';

  -- The reshape's segmentation of each wire's live ends (20261014101500; the rule pass 19 applies).
  INSERT INTO conf_hop
  WITH e AS (
    SELECT w.wire_id, t.id AS term_id, h.code,
           (h.code ILIKE '%GROMMET%' OR h.code IN ('AMP-PASS', 'Firewall')) AS is_grommet,
           CASE WHEN t.endpoint_id = w.from_endpoint_id THEN 'F' WHEN t.endpoint_id = w.to_endpoint_id THEN 'T' ELSE 'M' END AS role,
           coalesce((SELECT fe.location_zone IN ('engine', 'chassis') FROM public.harness_endpoints fe WHERE fe.id = w.from_endpoint_id), false) AS from_engine
    FROM conf_w w
    JOIN public.wire_termination_specs t ON t.circuit_id = w.wire_id AND NOT coalesce(t.is_superseded, false)
    LEFT JOIN public.harness_endpoints h ON h.id = t.endpoint_id),
  ends AS (
    SELECT wire_id, term_id, code, role,
           CASE WHEN role = 'F' THEN 0 WHEN role = 'T' THEN 100
                WHEN code = 'FIREWALL-CABIN' THEN CASE WHEN from_engine THEN 60 ELSE 40 END
                WHEN code = 'FIREWALL-ENGINE' THEN CASE WHEN from_engine THEN 40 ELSE 60 END
                ELSE 50 END AS ord
    FROM e WHERE NOT coalesce(is_grommet, false)),
  wired AS (SELECT DISTINCT wire_id FROM ends),
  bounds AS (
    SELECT w.wire_id, NULL::uuid AS term_id, NULL::text AS code, 'F'::text AS role, -1 AS ord
    FROM wired w WHERE NOT EXISTS (SELECT 1 FROM ends x WHERE x.wire_id = w.wire_id AND x.role = 'F')
    UNION ALL
    SELECT w.wire_id, NULL::uuid, NULL::text, 'T', 101
    FROM wired w WHERE NOT EXISTS (SELECT 1 FROM ends x WHERE x.wire_id = w.wire_id AND x.role = 'T')),
  all_ends AS (SELECT wire_id, term_id, code, role, ord FROM ends UNION ALL SELECT wire_id, term_id, code, role, ord FROM bounds),
  seq AS (
    SELECT wire_id, term_id, code, ord,
           lead(term_id) OVER w AS next_term, lead(code) OVER w AS next_code, lead(ord) OVER w AS next_ord,
           row_number() OVER w AS pos
    FROM all_ends WINDOW w AS (PARTITION BY wire_id ORDER BY ord, code NULLS FIRST, term_id)),
  hops AS (
    SELECT wire_id, pos, term_id AS from_term, next_term AS to_term
    FROM seq
    WHERE next_ord IS NOT NULL AND (term_id IS NOT NULL OR next_term IS NOT NULL)
      AND NOT (coalesce(code, '') IN ('FIREWALL-CABIN', 'FIREWALL-ENGINE')
               AND coalesce(next_code, '') IN ('FIREWALL-CABIN', 'FIREWALL-ENGINE') AND code <> next_code))
  SELECT wire_id, row_number() OVER (PARTITION BY wire_id ORDER BY pos)::int, count(*) OVER (PARTITION BY wire_id)::int, from_term, to_term
  FROM hops;

  -- Two live ends of one wire on one plug is an ambiguity the rule cannot order (pass 11 leaves it in place): skip the wire.
  DELETE FROM conf_hop h
  WHERE h.wire_id IN (SELECT t.circuit_id FROM public.wire_termination_specs t
                      JOIN conf_w w ON w.wire_id = t.circuit_id
                      JOIN public.harness_endpoints e ON e.id = t.endpoint_id
                      WHERE NOT coalesce(t.is_superseded, false) AND NOT (e.code ILIKE '%GROMMET%' OR e.code IN ('AMP-PASS', 'Firewall'))
                      GROUP BY t.circuit_id, t.endpoint_id HAVING count(*) > 1);
  GET DIAGNOSTICS n_skipped = ROW_COUNT;

  INSERT INTO conf_seg
  SELECT s.id, s.vehicle_custom_circuit_id, s.from_termination_id, s.to_termination_id, s.created_at
  FROM public.harness_segments s JOIN conf_w w ON w.wire_id = s.vehicle_custom_circuit_id
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;   -- every live segment, whatever its design status

  -- Segments that already are a desired hop stay as they are.
  INSERT INTO conf_match
  SELECT DISTINCT ON (s.seg_id) s.seg_id, s.wire_id, h.n
  FROM conf_seg s JOIN conf_hop h ON h.wire_id = s.wire_id
       AND h.from_term IS NOT DISTINCT FROM s.from_term AND h.to_term IS NOT DISTINCT FROM s.to_term
  ORDER BY s.seg_id, h.n;
  DELETE FROM conf_match m USING conf_match m2
  WHERE m.wire_id = m2.wire_id AND m.hop_n = m2.hop_n AND m.seg_id > m2.seg_id;   -- one segment per hop

  -- Unmatched segments take unmatched hops in order; what is left over is inserted or superseded.
  INSERT INTO conf_pair
  WITH us AS (
    SELECT s.seg_id, s.wire_id, row_number() OVER (PARTITION BY s.wire_id ORDER BY s.created_at, s.seg_id) AS k
    FROM conf_seg s WHERE s.seg_id NOT IN (SELECT seg_id FROM conf_match)
      AND s.wire_id IN (SELECT wire_id FROM conf_hop)),
  uh AS (
    SELECT h.wire_id, h.n, row_number() OVER (PARTITION BY h.wire_id ORDER BY h.n) AS k
    FROM conf_hop h WHERE NOT EXISTS (SELECT 1 FROM conf_match m WHERE m.wire_id = h.wire_id AND m.hop_n = h.n))
  SELECT us.seg_id, coalesce(us.wire_id, uh.wire_id), uh.n
  FROM us FULL JOIN uh ON uh.wire_id = us.wire_id AND uh.k = us.k;
  SELECT count(DISTINCT wire_id) INTO n_todo FROM conf_pair;

  -- A wire with no segment at all gets a net of its own; the net refold joins it to its node.
  INSERT INTO conf_net
  SELECT w.wire_id, gen_random_uuid(), gen_random_uuid(), 'wire ' || w.code
  FROM conf_w w
  WHERE w.wire_id IN (SELECT wire_id FROM conf_hop)
    AND NOT EXISTS (SELECT 1 FROM conf_seg s WHERE s.wire_id = w.wire_id)
    AND NOT EXISTS (SELECT 1 FROM public.harness_nets n WHERE n.vehicle_id = p_vehicle_id AND NOT n.is_superseded AND n.net_code = 'wire ' || w.code);
  INSERT INTO public.harness_signals (id, vehicle_id, signal_key, name, signal_type, source, method, observed_at, trust)
  SELECT c.signal_id, p_vehicle_id, c.net_code, w.code, NULL, w.source,
         'segment fold (RSI pass 25): a net for a wire with no segment, until the net refold joins it', w.observed_at, w.trust
  FROM conf_net c JOIN conf_w w ON w.wire_id = c.wire_id;
  INSERT INTO public.harness_nets (id, vehicle_id, net_code, signal_id, function, source, method, observed_at, trust)
  SELECT c.net_id, p_vehicle_id, c.net_code, c.signal_id, w.code, w.source,
         'segment fold (RSI pass 25): a net for a wire with no segment, until the net refold joins it', w.observed_at, w.trust
  FROM conf_net c JOIN conf_w w ON w.wire_id = c.wire_id;
  GET DIAGNOSTICS n_nets = ROW_COUNT;

  -- Segments left over are superseded, pointing at a segment the wire keeps.
  UPDATE public.harness_segments s
  SET is_superseded = true,
      superseded_by = (SELECT min(x.seg_id::text)::uuid
                       FROM (SELECT m.seg_id FROM conf_match m WHERE m.wire_id = p.wire_id
                             UNION ALL
                             SELECT p2.seg_id FROM conf_pair p2 WHERE p2.wire_id = p.wire_id AND p2.hop_n IS NOT NULL AND p2.seg_id IS NOT NULL) x),
      method = s.method || '; superseded by the segment fold (RSI pass 25): the wire''s live ends make fewer hops'
  FROM conf_pair p
  WHERE s.id = p.seg_id AND p.hop_n IS NULL;
  GET DIAGNOSTICS n_retired = ROW_COUNT;

  -- Unmatched segments take their hop in place.
  UPDATE public.harness_segments s
  SET from_termination_id = h.from_term, to_termination_id = h.to_term,
      planned_length_ft = CASE WHEN h.hops = 1 THEN coalesce(s.planned_length_ft, CASE WHEN w.planned > 0 THEN w.planned END) END,
      planned_length_method = CASE WHEN h.hops = 1 THEN coalesce(s.planned_length_method, 'whole-wire estimate from the wire row')
                                   ELSE 'unknown: the whole-wire estimate (' || coalesce(w.planned::text, 'none') || ' ft) was never split at its junctions' END,
      method = s.method || '; ends conformed to the wire''s live ends, hop ' || h.n || ' of ' || h.hops || ' (RSI pass 25)'
  FROM conf_pair p JOIN conf_hop h ON h.wire_id = p.wire_id AND h.n = p.hop_n JOIN conf_w w ON w.wire_id = p.wire_id
  WHERE s.id = p.seg_id AND p.seg_id IS NOT NULL;
  GET DIAGNOSTICS n_updated = ROW_COUNT;

  -- Hops left over become segments: copied from a segment the wire keeps, or new on the wire's own net.
  INSERT INTO public.harness_segments (vehicle_id, net_id, from_termination_id, to_termination_id, wire_part_id, gauge_awg, colour,
    planned_length_ft, planned_length_method, build_state, source, method, observed_at, trust, vehicle_custom_circuit_id, design_status)
  SELECT p_vehicle_id, coalesce(k.net_id, cn.net_id), h.from_term, h.to_term, k.wire_part_id, coalesce(k.gauge_awg, w.gauge),
         coalesce(k.colour, w.colour),
         CASE WHEN h.hops = 1 AND w.planned > 0 THEN w.planned END,
         CASE WHEN h.hops = 1 THEN 'whole-wire estimate from the wire row'
              ELSE 'unknown: the whole-wire estimate (' || coalesce(w.planned::text, 'none') || ' ft) was never split at its junctions' END,
         coalesce(k.build_state, 'uncut'), w.source,
         'hop ' || h.n || ' of ' || h.hops || ' of the wire, from its live ends (RSI pass 25, the reshape v1 rule)', w.observed_at, w.trust,
         w.wire_id, coalesce(k.design_status, 'decided')
  FROM conf_pair p
  JOIN conf_hop h ON h.wire_id = p.wire_id AND h.n = p.hop_n
  JOIN conf_w w ON w.wire_id = p.wire_id
  LEFT JOIN LATERAL (SELECT s.* FROM public.harness_segments s
                     WHERE s.vehicle_custom_circuit_id = p.wire_id AND NOT s.is_superseded ORDER BY s.created_at, s.id LIMIT 1) k ON true
  LEFT JOIN conf_net cn ON cn.wire_id = p.wire_id
  WHERE p.seg_id IS NULL AND coalesce(k.net_id, cn.net_id) IS NOT NULL;
  GET DIAGNOSTICS n_inserted = ROW_COUNT;

  -- A piece takes after its wire. It is decided when the wire is, unless the wire still lands on a plug the piece's note names; a piece not cut yet has the
  -- wire's size and colour.
  UPDATE public.harness_segments s
  SET design_status = 'decided', design_note = NULL, method = s.method || '; settled: the wire is decided and lands on no plug its note named'
  FROM public.vehicle_custom_circuits c
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND c.id = s.vehicle_custom_circuit_id AND NOT coalesce(c.is_superseded, false) AND c.design_status = 'decided'
    AND (s.design_status = 'candidate' OR (s.design_status = 'contradicted' AND NOT EXISTS (
      SELECT 1 FROM public.wire_termination_specs t JOIN public.harness_endpoints e ON e.id = t.endpoint_id
      WHERE t.circuit_id = c.id AND NOT coalesce(t.is_superseded, false) AND position(e.code IN coalesce(s.design_note, e.code)) > 0)));
  GET DIAGNOSTICS n_settled = ROW_COUNT;
  UPDATE public.harness_segments s SET gauge_awg = c.wire_gauge_awg, colour = c.wire_color
  FROM public.vehicle_custom_circuits c
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND c.id = s.vehicle_custom_circuit_id AND NOT coalesce(c.is_superseded, false)
    AND s.build_state = 'uncut' AND s.measured_length_ft IS NULL AND s.measured_at IS NULL
    AND (s.gauge_awg IS DISTINCT FROM c.wire_gauge_awg OR s.colour IS DISTINCT FROM c.wire_color);
  GET DIAGNOSTICS n_resized = ROW_COUNT;
  -- An end that left the design and has no successor is unknown again.
  UPDATE public.harness_segments s
  SET from_termination_id = (SELECT t.id FROM public.wire_termination_specs t WHERE t.id = s.from_termination_id AND NOT coalesce(t.is_superseded, false)),
      to_termination_id = (SELECT t.id FROM public.wire_termination_specs t WHERE t.id = s.to_termination_id AND NOT coalesce(t.is_superseded, false))
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
    AND EXISTS (SELECT 1 FROM public.wire_termination_specs t WHERE t.id IN (s.from_termination_id, s.to_termination_id) AND coalesce(t.is_superseded, false));
  -- A wire that is only a concept has one piece, a candidate with both ends unknown, on a net of its own.
  WITH bare AS (
    SELECT c.id, c.circuit_code, coalesce(c.circuit_name, c.circuit_code) AS name, c.wire_gauge_awg, c.wire_color, CASE WHEN c.planned_length_ft > 0 THEN c.planned_length_ft END AS ft,
           coalesce(c.source, 'vehicle_custom_circuits') AS source, coalesce(c.observed_at, c.created_at) AS observed_at, coalesce(c.trust, 'T3') AS trust,
           gen_random_uuid() AS signal_id, gen_random_uuid() AS net_id
    FROM public.vehicle_custom_circuits c JOIN public.vehicle_wiring_overlays o ON o.id = c.overlay_id
    WHERE o.vehicle_id = p_vehicle_id AND NOT coalesce(c.is_superseded, false) AND c.design_status = 'concept'
      AND NOT EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.vehicle_custom_circuit_id = c.id AND NOT s.is_superseded)
      AND NOT EXISTS (SELECT 1 FROM public.harness_nets n WHERE n.vehicle_id = p_vehicle_id AND NOT n.is_superseded AND n.net_code = c.circuit_code)),
  sig AS (INSERT INTO public.harness_signals (id, vehicle_id, signal_key, name, source, method, observed_at, trust)
          SELECT b.signal_id, p_vehicle_id, b.circuit_code, b.name, b.source, 'segment fold: a concept wire', b.observed_at, b.trust FROM bare b),
  net AS (INSERT INTO public.harness_nets (id, vehicle_id, net_code, signal_id, function, source, method, observed_at, trust)
          SELECT b.net_id, p_vehicle_id, b.circuit_code, b.signal_id, b.name, b.source, 'segment fold: a concept wire', b.observed_at, b.trust FROM bare b)
  INSERT INTO public.harness_segments (vehicle_id, net_id, gauge_awg, colour, planned_length_ft, planned_length_method, build_state, design_status, design_note, source, method,
    observed_at, trust, vehicle_custom_circuit_id)
  SELECT p_vehicle_id, b.net_id, b.wire_gauge_awg, b.wire_color, b.ft, 'the concept wire''s own estimate', 'uncut', 'candidate', 'a concept wire: no wire ends recorded', b.source,
         'segment fold: a concept wire has one piece', b.observed_at, b.trust, b.id
  FROM bare b;
  GET DIAGNOSTICS n_concept = ROW_COUNT;

  RETURN jsonb_build_object('wires_conformed', n_todo, 'pieces_settled', n_settled, 'pieces_resized', n_resized, 'concept_pieces_added', n_concept, 'segments_updated', n_updated, 'segments_added', n_inserted,
                            'segments_superseded', n_retired, 'nets_for_new_wires', n_nets, 'hops_skipped_two_ends_on_one_plug', n_skipped);
END $function$;

CREATE OR REPLACE FUNCTION public.refold_harness_nets(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_comp int; n_changed int; n_old int; n_new int; n_seg int; n_empty int; prot jsonb;
BEGIN
  -- A net that no live wire belongs to steps back, with its signal.
  UPDATE public.harness_nets n SET is_superseded = true, method = n.method || '; no live wire belongs to it any more'
  WHERE n.vehicle_id = p_vehicle_id AND NOT n.is_superseded AND NOT EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.net_id = n.id AND NOT s.is_superseded);
  GET DIAGNOSTICS n_empty = ROW_COUNT;
  UPDATE public.harness_signals g SET is_superseded = true
  WHERE n_empty > 0 AND g.vehicle_id = p_vehicle_id AND NOT g.is_superseded
    AND NOT EXISTS (SELECT 1 FROM public.harness_nets n WHERE n.signal_id = g.id AND NOT n.is_superseded);

  CREATE TEMP TABLE IF NOT EXISTS refold_w (id uuid PRIMARY KEY, circuit_code text, circuit_name text, fuse_rating_amps numeric,
    source text, observed_at timestamptz, from_endpoint_id uuid, to_endpoint_id uuid, design_status text, created_at timestamptz) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_link (wire_id uuid, node text, label text, is_bus boolean, is_ground boolean, is_stud boolean) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_comp (wire_id uuid PRIMARY KEY, comp uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_now (wire_id uuid, net_id uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_changed (comp uuid PRIMARY KEY) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_net (comp uuid PRIMARY KEY, net_code text, name text, fuse_a numeric, source text,
    observed_at timestamptz, is_ground boolean, is_stud boolean, net_id uuid, signal_id uuid) ON COMMIT DROP;
  TRUNCATE refold_w, refold_link, refold_comp, refold_now, refold_changed, refold_net;

  INSERT INTO refold_w
  SELECT DISTINCT ON (c.id) c.id, c.circuit_code, c.circuit_name, c.fuse_rating_amps, c.source, c.observed_at,
         c.from_endpoint_id, c.to_endpoint_id, c.design_status, c.created_at
  FROM public.vehicle_custom_circuits c
  JOIN public.harness_segments s ON s.vehicle_custom_circuit_id = c.id AND NOT s.is_superseded AND s.design_status <> 'candidate'
  WHERE s.vehicle_id = p_vehicle_id;

  -- Bus plugs: every end on one is one node (net fold v2's rule).
  INSERT INTO refold_link
  SELECT DISTINCT w.id, 'bus:' || e.id, e.code, true, e.endpoint_type = 'ground', e.code LIKE '%-STUD'
  FROM refold_w w JOIN public.harness_endpoints e ON e.id IN (w.from_endpoint_id, w.to_endpoint_id)
  WHERE NOT coalesce(e.is_superseded, false) AND e.node_kind = 'bus'
  UNION
  SELECT DISTINCT w.id, 'bus:' || e.id, e.code, true, e.endpoint_type = 'ground', e.code LIKE '%-STUD'
  FROM refold_w w JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
  JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'bus';
  -- Shared pins: decided wires whose live ends land in the same cavity of a terminals plug.
  INSERT INTO refold_link
  SELECT x.wire_id, x.node, x.label, false, false, false
  FROM (SELECT DISTINCT w.id AS wire_id,
               'pin:' || e.id || ':' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS node,
               e.code || ' ' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS label
        FROM refold_w w
        JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
        JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'terminals'
        WHERE w.design_status = 'decided' AND btrim(coalesce(t.cavity, '')) <> '' AND t.cavity !~* '(stud|lug|post|ring|eyelet)'
          AND EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.vehicle_custom_circuit_id = w.id AND NOT s.is_superseded
                        AND t.id IN (s.from_termination_id, s.to_termination_id))) x
  WHERE x.node IN (SELECT node FROM (SELECT DISTINCT w.id, 'pin:' || e.id || ':' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS node
                                    FROM refold_w w
                                    JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
                                    JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'terminals'
                                    WHERE w.design_status = 'decided' AND btrim(coalesce(t.cavity, '')) <> '' AND t.cavity !~* '(stud|lug|post|ring|eyelet)'
                                      AND EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.vehicle_custom_circuit_id = w.id AND NOT s.is_superseded
                                                    AND t.id IN (s.from_termination_id, s.to_termination_id))) y
                   GROUP BY node HAVING count(*) > 1);

  -- The design's splices (RSI pass 16): decided wires that share a live splice are one node.
  INSERT INTO refold_link
  SELECT DISTINCT w.id, 'splice:' || h.id, h.splice_code, false, false, false
  FROM public.harness_splices h
  JOIN public.harness_splice_members m ON m.splice_id = h.id
  JOIN refold_w w ON w.id = m.circuit_id AND w.design_status = 'decided'
  WHERE h.vehicle_id = p_vehicle_id AND NOT h.is_superseded
    AND (SELECT count(DISTINCT m2.circuit_id) FROM public.harness_splice_members m2
         JOIN refold_w w2 ON w2.id = m2.circuit_id AND w2.design_status = 'decided' WHERE m2.splice_id = h.id) > 1;

  INSERT INTO refold_comp
  WITH RECURSIVE pairs AS (SELECT DISTINCT a.wire_id AS x, b.wire_id AS y FROM refold_link a JOIN refold_link b ON a.node = b.node),
  reach(root, wire) AS (SELECT id, id FROM refold_w UNION SELECT r.root, p.y FROM reach r JOIN pairs p ON p.x = r.wire)
  SELECT wire, min(root::text)::uuid FROM reach GROUP BY wire;
  SELECT count(DISTINCT comp) INTO n_comp FROM refold_comp;

  INSERT INTO refold_now
  SELECT DISTINCT s.vehicle_custom_circuit_id, s.net_id FROM public.harness_segments s JOIN refold_w w ON w.id = s.vehicle_custom_circuit_id
  WHERE NOT s.is_superseded AND s.design_status <> 'candidate';

  -- A component changes when its wires sit on more than one net, or its net also holds wires outside it.
  INSERT INTO refold_changed
  SELECT k.comp FROM refold_comp k JOIN refold_now n ON n.wire_id = k.wire_id
  GROUP BY k.comp
  HAVING count(DISTINCT n.net_id) <> 1
      OR count(DISTINCT k.wire_id) <> (SELECT count(DISTINCT n2.wire_id) FROM refold_now n2 WHERE n2.net_id = min(n.net_id::text)::uuid)
      -- or its net still has the name of a joint its wires left, which another component may need by now
      OR (SELECT o.net_code FROM public.harness_nets o WHERE o.id = min(n.net_id::text)::uuid) IS DISTINCT FROM (
           SELECT coalesce(min(l.label) FILTER (WHERE l.is_bus), min(l.label) FILTER (WHERE NOT l.is_bus), min(w.circuit_code))
           FROM refold_comp m JOIN refold_w w ON w.id = m.wire_id LEFT JOIN refold_link l ON l.wire_id = m.wire_id WHERE m.comp = k.comp);
  SELECT count(*) INTO n_changed FROM refold_changed;
  IF n_changed = 0 THEN
    prot := public.fold_harness_net_protection(p_vehicle_id);
    RETURN jsonb_build_object('nodes', n_comp, 'nets_without_a_wire', n_empty, 'nets_superseded', 0, 'nets_created', 0, 'segments_repointed', 0, 'protection', prot);
  END IF;

  INSERT INTO refold_net
  SELECT k.comp,
         coalesce(min(l.label) FILTER (WHERE l.is_bus), min(l.label) FILTER (WHERE NOT l.is_bus), min(w.circuit_code)),
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN min(w.circuit_name)
              ELSE coalesce(min(l.label) FILTER (WHERE l.is_bus), min(l.label) FILTER (WHERE NOT l.is_bus), min(w.circuit_name)) END,
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN min(w.fuse_rating_amps) END,
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN coalesce(min(w.source), 'vehicle_custom_circuits ' || min(w.circuit_code))
              ELSE 'vehicle_custom_circuits (' || count(DISTINCT k.wire_id) || ' wires)' END,
         coalesce(min(w.observed_at), min(w.created_at)), coalesce(bool_or(l.is_ground), false), coalesce(bool_or(l.is_stud), false),
         gen_random_uuid(), gen_random_uuid()
  FROM refold_comp k JOIN refold_changed c ON c.comp = k.comp JOIN refold_w w ON w.id = k.wire_id
  LEFT JOIN refold_link l ON l.wire_id = k.wire_id
  GROUP BY k.comp;

  -- Supersede first (live codes are unique), then insert, then link each old net to the net its wires moved to.
  UPDATE public.harness_signals g SET is_superseded = true
  FROM public.harness_nets n
  WHERE n.id IN (SELECT DISTINCT x.net_id FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id JOIN refold_changed c ON c.comp = k.comp)
    AND g.id = n.signal_id AND NOT g.is_superseded;
  UPDATE public.harness_nets n SET is_superseded = true,
         method = n.method || '; superseded by the net refold (RSI pass 14): its wires now fold into '
                  || (SELECT count(DISTINCT k.comp) FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id WHERE x.net_id = n.id) || ' net(s)'
  WHERE n.id IN (SELECT DISTINCT x.net_id FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id JOIN refold_changed c ON c.comp = k.comp)
    AND NOT n.is_superseded;
  GET DIAGNOSTICS n_old = ROW_COUNT;

  INSERT INTO public.harness_signals (id, vehicle_id, signal_key, name, signal_type, source, method, observed_at, trust)
  SELECT r.signal_id, p_vehicle_id, r.net_code, r.name, CASE WHEN r.is_ground THEN 'ground' WHEN r.is_stud THEN 'power' END,
         r.source, 'net refold (RSI pass 14) from vehicle_custom_circuits; one signal per net', r.observed_at, 'T3'
  FROM refold_net r;
  INSERT INTO public.harness_nets (id, vehicle_id, net_code, signal_id, function, protection_setting_a, source, method, observed_at, trust)
  SELECT r.net_id, p_vehicle_id, r.net_code, r.signal_id, r.name, r.fuse_a, r.source,
         'net refold (RSI pass 16): wires joined through bus plugs, shared pin cavities and the design''s splices', r.observed_at, 'T3'
  FROM refold_net r;
  GET DIAGNOSTICS n_new = ROW_COUNT;

  UPDATE public.harness_nets o SET superseded_by = m.net_id
  FROM (SELECT x.net_id AS old_id, min(r.net_id::text)::uuid AS net_id, count(DISTINCT r.net_id) AS k
        FROM refold_now x JOIN refold_comp c ON c.wire_id = x.wire_id JOIN refold_net r ON r.comp = c.comp GROUP BY x.net_id) m
  WHERE o.id = m.old_id AND m.k = 1 AND o.superseded_by IS NULL AND o.is_superseded;
  UPDATE public.harness_signals g SET superseded_by = nn.signal_id
  FROM public.harness_nets o JOIN public.harness_nets nn ON nn.id = o.superseded_by
  WHERE g.id = o.signal_id AND g.superseded_by IS NULL AND g.is_superseded AND nn.id IN (SELECT net_id FROM refold_net);

  UPDATE public.harness_segments s SET net_id = r.net_id
  FROM refold_comp k JOIN refold_net r ON r.comp = k.comp
  WHERE s.vehicle_custom_circuit_id = k.wire_id AND NOT s.is_superseded AND s.design_status <> 'candidate' AND s.net_id IS DISTINCT FROM r.net_id;
  GET DIAGNOSTICS n_seg = ROW_COUNT;

  -- Loads from the physics sizing on the wires (net fold v2's rule), on the new nets.
  UPDATE public.harness_nets n
  SET nominal_current_a = x.load_a, peak_current_a = x.peak_a,
      method = n.method || '; load: the largest physics-sized design load among its wires (' || x.wires || '; vehicle_custom_circuits notes, cable_sizing_v5.py)'
  FROM (SELECT s.net_id, max(substring(c.notes FROM 'load ([0-9.]+) A')::numeric) AS load_a,
               max(substring(c.notes FROM 'cranking ([0-9.]+) A')::numeric) AS peak_a,
               string_agg(DISTINCT c.circuit_code || ' ' || substring(c.notes FROM 'load ([0-9.]+) A') || ' A', ', ') AS wires
        FROM public.harness_segments s JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
        WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND c.notes ~ '^sized from physics [0-9-]+: load [0-9.]+ A'
          AND s.net_id IN (SELECT net_id FROM refold_net)
        GROUP BY s.net_id) x
  WHERE n.id = x.net_id;

  prot := public.fold_harness_net_protection(p_vehicle_id);
  RETURN jsonb_build_object('nodes', n_comp, 'nets_without_a_wire', n_empty, 'nets_superseded', n_old, 'nets_created', n_new, 'segments_repointed', n_seg, 'protection', prot);
END $function$;

CREATE OR REPLACE FUNCTION public.key_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_keyed int; n_rekeyed int; n_links int; n_linked_segments int; n_gone int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS segkey_part (seg_id uuid PRIMARY KEY, old_part uuid, part_id uuid) ON COMMIT DROP;
  TRUNCATE segkey_part;

  -- The reshape's rule: the catalog's exact M22759/16 or /32 part for the wire's spec, gauge and colour digits.
  INSERT INTO segkey_part
  SELECT s.id, s.wire_part_id, p.id
  FROM public.harness_segments s
  JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
  JOIN public.vehicle_wiring_overlays o ON o.id=c.overlay_id AND o.vehicle_id=s.vehicle_id
  CROSS JOIN LATERAL (
    SELECT cp.id FROM public.catalog_parts cp
    WHERE c.wire_type ~ '^M22759/(16|32)$'
      AND cp.part_number = c.wire_type || '-' || (CASE WHEN c.wire_gauge_awg>0 THEN c.wire_gauge_awg::text
        WHEN c.wire_type='M22759/16' AND c.wire_gauge_awg=0 THEN '01'
        WHEN c.wire_type='M22759/16' AND c.wire_gauge_awg=-1 THEN '02' END) || '-' || (
        SELECT CASE WHEN count(*)=count(digit) THEN string_agg(digit, '' ORDER BY ord) END
        FROM unnest(string_to_array(lower(c.wire_color), '/')) WITH ORDINALITY AS u(x, ord)
        CROSS JOIN LATERAL(SELECT CASE btrim(x) WHEN 'black' THEN '0' WHEN 'brown' THEN '1' WHEN 'red' THEN '2' WHEN 'orange' THEN '3'
                                   WHEN 'yellow' THEN '4' WHEN 'green' THEN '5' WHEN 'blue' THEN '6' WHEN 'violet' THEN '7'
                                   WHEN 'gray' THEN '8' WHEN 'white' THEN '9' END AS digit) colours)
    ORDER BY cp.id LIMIT 1) p
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.wire_part_id IS DISTINCT FROM p.id
    -- Key a design plan, never reinterpret material already cut, measured or
    -- progressed on its circuit, including newly recognized colours/sizes.
    AND NOT coalesce(c.is_superseded,false)
    AND s.build_state='uncut' AND s.measured_length_ft IS NULL AND s.measured_at IS NULL
      AND c.build_state='uncut' AND to_jsonb(c)->>'measured_length_ft' IS NULL
      AND NOT EXISTS(SELECT FROM public.harness_build_events b
       WHERE b.vehicle_id=p_vehicle_id AND b.circuit_id=c.id AND b.to_state<>'uncut');

  SELECT count(*) FILTER (WHERE old_part IS NULL), count(*) FILTER (WHERE old_part IS NOT NULL) INTO n_keyed, n_rekeyed FROM segkey_part;
  UPDATE public.harness_segments s SET wire_part_id = k.part_id
  FROM segkey_part k
  WHERE s.id = k.seg_id;

  -- Pass 1's rule: a segment carries the option couplings of its wire-end plugs, and only those: one it had from a plug it has left goes.
  DELETE FROM public.wiring_decision_links l USING public.harness_segments s
  WHERE s.id = l.segment_id AND s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND l.relation = 'coupled_with'
    AND l.source LIKE 'wiring_decision_links (endpoint couplings)%'
    AND NOT EXISTS (SELECT 1 FROM public.wire_termination_specs t JOIN public.wiring_decision_links e ON e.endpoint_id = t.endpoint_id
                    WHERE t.id IN (s.from_termination_id, s.to_termination_id) AND e.relation = 'coupled_with' AND e.decision_id = l.decision_id);
  GET DIAGNOSTICS n_gone = ROW_COUNT;
  WITH ins AS (
    INSERT INTO public.wiring_decision_links (decision_id, relation, segment_id, note, source, trust)
    SELECT DISTINCT l.decision_id, 'coupled_with', s.id,
           'derived from the coupling of the segment''s wire-end plugs (RSI pass 1 rule, re-run by key_harness_segments, pass 30)',
           'wiring_decision_links (endpoint couplings)', 'T3'
    FROM public.harness_segments s
    JOIN public.wire_termination_specs t ON t.id IN (s.from_termination_id, s.to_termination_id)
    JOIN public.wiring_decision_links l ON l.endpoint_id = t.endpoint_id AND l.relation = 'coupled_with'
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
      AND NOT EXISTS (SELECT 1 FROM public.wiring_decision_links x
                      WHERE x.segment_id = s.id AND x.decision_id = l.decision_id AND x.relation = 'coupled_with')
    RETURNING segment_id)
  SELECT count(*), count(DISTINCT segment_id) INTO n_links, n_linked_segments FROM ins;

  RETURN jsonb_build_object('segments_keyed_to_a_part', n_keyed, 'segments_rekeyed', n_rekeyed,
                            'option_links_added', n_links, 'option_links_gone', n_gone, 'segments_given_links', n_linked_segments);
END $function$;

-- 7. A replaced plug hands on what was said of it: its citations while it is still the same part under the same code, and the open questions about it.
CREATE FUNCTION public.carry_harness_plug_facts(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE n_evidence int; n_links int;
BEGIN
  WITH RECURSIVE chain AS (
    SELECT e.id AS old_id, e.code AS old_code, e.part_number AS old_part, e.id, e.superseded_by, e.is_superseded
    FROM public.harness_endpoints e JOIN public.harness_designs d ON d.id = e.design_id
    WHERE d.vehicle_id = p_vehicle_id AND e.is_superseded AND e.superseded_by IS NOT NULL
    UNION
    SELECT c.old_id, c.old_code, c.old_part, n.id, n.superseded_by, n.is_superseded
    FROM chain c JOIN public.harness_endpoints n ON n.id = c.superseded_by WHERE c.is_superseded),
  now_at AS (SELECT c.old_id, n.id FROM chain c JOIN public.harness_endpoints n ON n.id = c.id
             WHERE NOT c.is_superseded AND n.code IS NOT DISTINCT FROM c.old_code AND n.part_number IS NOT DISTINCT FROM c.old_part),
  ev AS (
    INSERT INTO public.harness_evidence (vehicle_id, observation_id, row_kind, row_id, field, relation)
    SELECT DISTINCT h.vehicle_id, h.observation_id, 'endpoint', a.id, h.field, h.relation
    FROM now_at a JOIN public.harness_evidence h ON h.row_kind = 'endpoint' AND h.row_id = a.old_id
    ON CONFLICT DO NOTHING RETURNING 1),
  ln AS (
    INSERT INTO public.wiring_decision_links (decision_id, relation, endpoint_id, note, source, trust)
    SELECT DISTINCT ON (l.decision_id, l.relation, c.id) l.decision_id, l.relation, c.id, l.note, l.source, l.trust
    FROM chain c JOIN public.wiring_decision_links l ON l.endpoint_id = c.old_id
    JOIN public.wiring_decisions w ON w.id = l.decision_id AND NOT w.is_superseded
    WHERE NOT c.is_superseded ORDER BY l.decision_id, l.relation, c.id, l.created_at DESC
    ON CONFLICT DO NOTHING RETURNING 1)
  SELECT (SELECT count(*) FROM ev), (SELECT count(*) FROM ln) INTO n_evidence, n_links;
  RETURN jsonb_build_object('citations_carried', n_evidence, 'questions_carried', n_links);
END $$;
COMMENT ON FUNCTION public.carry_harness_plug_facts(uuid) IS 'What was said of a replaced plug also hangs on the plug that took its place: citations (harness_evidence) when code and part number are the same, open questions (wiring_decision_links) always. The old rows stay where they are.';
REVOKE ALL ON FUNCTION public.carry_harness_plug_facts(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.carry_harness_plug_facts(uuid) TO service_role;

-- 8. A question may be put off.
ALTER TABLE public.wiring_decisions DROP CONSTRAINT wiring_decisions_work_status_check;
ALTER TABLE public.wiring_decisions ADD CONSTRAINT wiring_decisions_work_status_check
  CHECK (work_status = ANY (ARRAY['open'::text, 'in_progress'::text, 'needs_owner'::text, 'decided'::text, 'deferred'::text]));

COMMIT;
