-- Each fuse stands on the wire it protects, and the protection rule asks what kind of cable it judges.
--
-- WHY   The rule "Protected" (20261231200000) reads the fuse from vehicle_custom_circuits.fuse_type and fuse_rating_amps. On the one harness that is recorded in full, every fuse stands
--       only in the words of a plug or a wire, so 42 wires on the battery side stay open. A chat could not put it right: the two columns are not open to change lines
--       (agent_chat_change_targets.may_set). With the fuses in place two more things would go wrong. Battery cables would be judged by the table of the power boxes' maker, which is for
--       Tefzel wire. And one unfused cable on a stud bar would leave every wire of the bar open, also those behind a fuse of their own, because the rule took the bar and all its feeds for one net.
-- SHAPE agent_chat_change_targets.may_set of vehicle_custom_circuits gains fuse_type and fuse_rating_amps.
--       harness_wire_facts cuts a net at every battery post, stud and fuse (part): each piece answers for the feeds that enter it. It gives 'cable' for a wire that is not M22759 or M27500; harness_wire_check leaves such a wire open and names the cable. harness_model_rules: wire_protection version 2.
--       Amps in a note lose a trailing zero (11.0 A reads 11 A).
-- RULES A cable without a figure on file is open, never wrong. fuse_type that begins with "none" gives the reason why no fuse belongs there. The lines themselves come in through
--       chat_changes_land and chat_changes_enter, each with its source.
-- Contract: supabase/sql/test_harness_wire_checks.sql. Undo: supabase/rollbacks/20261231213000_harness_wire_fuses_down.sql.
-- Receipt: docs/wiring/receipts/2026-12-31_feeds-within-the-wire.md.
DO $guard$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.harness_wire_facts(jsonb)'::regprocedure) <> 'a21271cc505af73a18dd8bac3a44683f' THEN RAISE EXCEPTION 'harness_wire_facts(jsonb) is not the body this was written on'; END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.harness_wire_check(text,jsonb)'::regprocedure) <> '41eb927b64b346276accf8d2f175d789' THEN RAISE EXCEPTION 'harness_wire_check(text,jsonb) is not the body this was written on'; END IF;
END $guard$;
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE public.agent_chat_change_targets SET may_set = may_set || ARRAY['fuse_type','fuse_rating_amps'] WHERE table_name = 'vehicle_custom_circuits' AND NOT may_set && ARRAY['fuse_type','fuse_rating_amps'];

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
 SELECT c.id, c.code AS circuit_code, c.name AS circuit_name, c.gauge_awg AS wire_gauge_awg, c.wire_type, c.from_endpoint_id, c.to_endpoint_id, r.run AS routing_description, r.fuse AS fuse_type, r.fuse_a AS fuse_rating_amps
 FROM jsonb_to_recordset(p_input#>'{model,circuits}') c(id uuid, code text, name text, gauge_awg integer, wire_type text, from_endpoint_id uuid, to_endpoint_id uuid)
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
-- Where a wire brings current in from the battery side: at a battery post, a stud or the far side of a fuse. A negative post, a ground bar and the near side of a fuse bring nothing in.
source_end AS MATERIALIZED (SELECT e.wire_id, e.code FROM wire_end e WHERE e.kind IN ('power_source', 'fuse') AND coalesce(e.contact, '') !~* '^-|ground|^line|^feed'),
-- There the net is cut, so that a wire answers for the fuse it hangs behind and not for whatever else hangs on the same stud. What the net joins without a shared contact keeps all of its net.
hot_net AS MATERIALIZED (SELECT DISTINCT n.net_id FROM source_end s JOIN net_wire n ON n.wire_id = s.wire_id),
spot AS MATERIALIZED (
 SELECT DISTINCT n.net_id, e.wire_id, e.plug_id, CASE WHEN e.node_kind = 'terminals' THEN coalesce(e.contact, e.id::text) ELSE '' END AS contact
 FROM hot_net h JOIN net_wire n ON n.net_id = h.net_id JOIN wire_end e ON e.wire_id = n.wire_id WHERE coalesce(e.kind, '') NOT IN ('power_source', 'fuse')),
joined AS (
 SELECT n.net_id, n.wire_id AS root, n.wire_id FROM hot_net h JOIN net_wire n ON n.net_id = h.net_id
 UNION SELECT j.net_id, j.root, b.wire_id FROM joined j JOIN spot a ON a.net_id = j.net_id AND a.wire_id = j.wire_id JOIN spot b ON b.net_id = a.net_id AND b.plug_id = a.plug_id AND b.contact = a.contact),
part AS MATERIALIZED (
 SELECT j.net_id::text || CASE WHEN bool_or(j.root IN (SELECT s.wire_id FROM source_end s)) THEN '/' || min(j.root::text) ELSE '' END AS net_id, j.wire_id FROM joined j GROUP BY j.net_id, j.wire_id
 UNION ALL SELECT n.net_id::text, n.wire_id FROM net_wire n WHERE n.net_id NOT IN (SELECT h.net_id FROM hot_net h)),
part_or_net AS MATERIALIZED (SELECT net_id, wire_id FROM part UNION SELECT net_id::text, wire_id FROM net_wire),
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
-- Every way current comes into such a part: an output of a power box with its limit, and each wire that brings it from the battery side, with the fuse recorded on that wire.
net_feed AS MATERIALIZED (
 SELECT DISTINCT nw.net_id, o.box || ' output ' || o.n AS what, o.n AS ord, o.limit_a AS amps, NULL::text AS side FROM own_output o JOIN part_or_net nw ON nw.wire_id = o.wire_id
 UNION ALL SELECT DISTINCT nw.net_id, coalesce(nullif(btrim(w.fuse_type), ''), 'the fuse of ' || w.circuit_code), 0, w.fuse_rating_amps, e.code
 FROM source_end e JOIN part_or_net nw ON nw.wire_id = e.wire_id JOIN wire w ON w.id = e.wire_id),
-- Together they let the sum through; one of them unknown leaves the whole unknown.
net_guard AS MATERIALIZED (
 SELECT net_id, CASE WHEN bool_and(amps IS NOT NULL) THEN sum(amps) END AS amps, bool_or(side IS NOT NULL AND amps IS NULL) AS battery,
        CASE WHEN bool_and(amps IS NOT NULL) THEN string_agg(what, ' and ' ORDER BY ord, what COLLATE "C")
         ELSE concat_ws(' and ', string_agg(what, ' and ' ORDER BY ord, what COLLATE "C") FILTER (WHERE amps IS NULL AND side IS NULL),
           'the battery side (' || string_agg(DISTINCT side COLLATE "C", ', ' ORDER BY side COLLATE "C") FILTER (WHERE amps IS NULL) || ')') END AS what
 FROM net_feed GROUP BY net_id),
-- A relay passes on what feeds it: the nets on its load contacts belong together, coils and grounds do not.
relay_net AS MATERIALIZED (
 SELECT DISTINCT e.plug_id, e.code, w.net_id FROM wire_end e JOIN part w ON w.wire_id = e.wire_id WHERE e.kind = 'relay' AND e.contact ~* 'contact|motor' AND e.contact !~* 'ground'),
behind AS (
 SELECT net_id AS root, net_id, 0 AS steps, NULL::text AS relay FROM part
 UNION SELECT b.root, r2.net_id, b.steps + 1, concat_ws(', then ', r2.code, b.relay) FROM behind b JOIN relay_net r1 ON r1.net_id = b.net_id JOIN relay_net r2 ON r2.plug_id = r1.plug_id AND r2.net_id <> b.net_id WHERE b.steps < 3),
-- What a wire hangs on, its own net first, then what a relay can put on it. The worst counts: an unknown one before any, then the largest.
way_in AS MATERIALIZED (
 SELECT DISTINCT ON (nw.wire_id) nw.wire_id, g.amps, g.battery, g.what, b.relay
 FROM part nw JOIN behind b ON b.root = nw.net_id JOIN net_guard g ON g.net_id = b.net_id ORDER BY nw.wire_id, (g.amps IS NOT NULL), g.amps DESC, b.steps, b.relay COLLATE "C", g.net_id COLLATE "C"),
-- What the maker's table says a gauge carries; for a gauge it does not list, the next thinner one is the least it carries.
rated AS MATERIALIZED (SELECT r.awg, r.amps_80c, r.amps_100c FROM jsonb_to_recordset(p_input#>'{wire_rows,gauges}') r(awg integer, amps_80c numeric, amps_100c numeric)),
carry AS MATERIALIZED (
 SELECT w.id AS wire_id, r.awg, CASE WHEN h.hot THEN r.amps_100c ELSE r.amps_80c END AS amps, h.hot
 FROM wire w CROSS JOIN LATERAL (SELECT coalesce(bool_or(e.zone = 'engine' OR (e.zone IS NULL AND e.kind IS DISTINCT FROM 'splice')), true) AS hot FROM wire_end e WHERE e.wire_id = w.id) h
 CROSS JOIN LATERAL (SELECT * FROM rated r WHERE r.awg >= w.wire_gauge_awg ORDER BY r.awg LIMIT 1) r)
SELECT coalesce(jsonb_agg(jsonb_build_object(
  'circuit_id', w.id, 'code', w.circuit_code, 'name', w.circuit_name, 'awg', w.wire_gauge_awg, 'run', w.routing_description,
  -- The maker's table is for Tefzel wire; any other cable is named, so that nothing judges it by that table.
  'cable', CASE WHEN w.wire_type ~ '^M(22759|27500)' THEN NULL ELSE coalesce(nullif(btrim(w.wire_type), ''), 'wire of a kind not recorded') END,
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
  SELECT string_agg(o->>'box' || ' output ' || (o->>'n') || CASE WHEN (o->>'load_a')::numeric > (o->>'limit_a')::numeric THEN ': its load of ' || (o->>'load_a')::float || ' A is over the limit of ' || (o->>'limit_a')::float || ' A'
     ELSE ': its limit of ' || (o->>'limit_a')::float || ' A is over the ' || (o->>'most_a')::float || ' A it can give' END, '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   FILTER (WHERE (o->>'load_a')::numeric > (o->>'limit_a')::numeric OR (o->>'limit_a')::numeric > (o->>'most_a')::numeric),
   string_agg(o->>'box' || ' output ' || (o->>'n') || CASE WHEN o->>'switched_by' IS NULL THEN ': what switches it is not recorded' WHEN o->>'limit_a' IS NULL THEN ': no limit set' ELSE ': limit ' || (o->>'limit_a')::float || ' A for now, its load is not known' END, '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
   FILTER (WHERE o->>'switched_by' IS NULL OR o->>'limit_a' IS NULL OR o->>'status' IS DISTINCT FROM 'set'),
   string_agg(o->>'box' || ' output ' || (o->>'n') || ', limit ' || (o->>'limit_a')::float || ' A' || coalesce(' for ' || (o->>'load_a')::float || ' A', '') || ', switched: ' || btrim(o->>'switched_by'), '; ' ORDER BY (o->>'box') COLLATE "C", (o->>'n')::int)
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
  IF carries IS NULL OR w->>'cable' IS NOT NULL THEN RETURN jsonb_build_object('result', 'hold', 'note', 'no rating on file for ' || size || coalesce(' ' || (w->>'cable'), '')); END IF;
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

UPDATE public.harness_model_rules SET is_current=false,superseded_at=clock_timestamp() WHERE rule_key='wire_protection' AND version='1' AND is_current;
INSERT INTO public.harness_model_rules(rule_key,version,subject_kind,display_name,attention_order,description,attention_action,implementation,citation) VALUES
 ('wire_protection','2','circuit','Protected',14,
  'What lets current into the wire lets through no more than the maker of the power boxes rates its gauge for: the wire''s own fuse, else the box outputs it lands on, else the fuse or output it hangs behind, through splices and relays; two feeds that meet count together, and what else hangs on the same stud does not count. The rating is the maker''s M22759/16 table at 100 °C when an end is in the engine bay or its place is not recorded, else at 80 °C; the maker calls it an indication only. It counts for Tefzel wire (M22759, M27500); any other cable stays open until its own maker''s figure is on file. A wire whose fuse says none, with the reason, passes. A gauge the table leaves out counts with the next thinner one and never fails. Returns and wires behind a load get no verdict. Voltage drop, bundling and ageing are not established.',
  'Lower the limit or the fuse, split the feed, take a thicker wire, or record the fuse the note asks for.',
  'public.harness_wire_check(text,jsonb)'::regprocedure,
  'supabase/migrations/20261231213000_harness_wire_fuses.sql: harness check wire_protection version 2 is defined in its INSERT; MoTeC PDM User Manual PN63029, October 2021, page 25 (the wire must carry the current set as the limit) and page 48 (table M22759/16, document_pages 5b962e61-ab64-44d3-855c-bd77c05997e9)');
COMMIT;
