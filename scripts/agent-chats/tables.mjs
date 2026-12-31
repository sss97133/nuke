// What a session may read of Nuke about its car, and how each table hangs on that car. A table that is not named here cannot be read.
//   car   the table has the car's id itself
//   via   it hangs on a parent that has it: [parent, the foreign key's name], because some have two keys to the same parent
//   {}    a reference table that is about no car
//   only  the columns that may be read, where a table also holds addresses, cards, places or raw papers
// Statements people made (vehicle_observations) are left out on purpose: only the speaker reads those, signed in.
const car = { car: 'vehicle_id' };
const via = (parent, key) => ({ via: [parent, key] });
const evaluation = (table) => via('harness_model_evaluations', `${table}_evaluation_id_fkey`);

export const TABLES = {
  // the wiring harness: designs, wires, ends, plugs, routes, decisions
  harness_designs: car, harness_nets: car, harness_signals: car, harness_segments: car, harness_splices: car, harness_topology_nodes: car, harness_evidence: car,
  harness_operating_cases: car, harness_operating_case_wires: car, harness_build_events: car, harness_bundle_definitions: car, harness_construction_materials: car,
  vehicle_harness_landmarks: car, vehicle_wiring_overlays: car, vehicle_custom_circuits: via('vehicle_wiring_overlays', 'fk_custom_circuits_overlay'), wire_termination_specs: car,
  harness_endpoints: via('harness_designs', 'harness_endpoints_design_id_fkey'), harness_sections: via('harness_designs', 'harness_sections_design_id_fkey'),
  harness_routings: via('harness_segments', 'harness_routings_segment_id_fkey'), harness_splice_members: via('harness_splices', 'harness_splice_members_splice_id_fkey'),
  wiring_decisions: car, wiring_decision_alternatives: via('wiring_decisions', 'wiring_decision_alternatives_decision_id_fkey'),
  wiring_decision_links: via('wiring_decisions', 'wiring_decision_links_decision_id_fkey'), wiring_design_issues: car,
  pdm_units: car, pdm_channels: via('pdm_units', 'pdm_channels_pdm_unit_id_fkey'),
  // what the checks made of it; one set of rows for each evaluation, the newest is harness_model_state.latest_evaluation_id
  harness_model_state: car, harness_model_evaluations: car, harness_model_dc_runs: car,
  ...Object.fromEntries(['harness_model_checks', 'harness_model_nodes', 'harness_model_segment_ends', 'harness_model_sheets', 'harness_model_component_requirements',
    'harness_model_wire_requirements'].map((t) => [t, evaluation(t)])),
  // the build: parts, engine, work, photos, papers
  vehicle_build_manifest: car, vehicle_nomenclature: car, engine_blocks: car, engine_camshafts: car, engine_carburetors: car, engine_crankshafts: car, engine_distributors: car,
  engine_heads: car, engine_intake_manifolds: car, engine_oil_systems: car, component_identifications: car, part_observation_evidence: car, image_descriptions: car,
  vehicle_images: { ...car, only: ['id', 'vehicle_id', 'taken_at', 'created_at', 'category', 'area', 'part', 'caption', 'labels', 'angle', 'materials', 'view_class', 'shot_type', 'vehicle_zone', 'components', 'is_document',
    'is_duplicate', 'is_superseded', 'superseded_by', 'pixel_width', 'pixel_height'] },
  work_sessions: { ...car, only: ['id', 'vehicle_id', 'session_date', 'start_time', 'end_time', 'duration_minutes', 'image_count', 'title', 'work_type', 'work_description', 'status', 'session_type', 'zones_touched', 'stages_observed'] },
  vehicle_documents: { ...car, only: ['id', 'vehicle_id', 'document_type', 'title', 'description', 'file_type', 'created_at'] },
  receipts: { ...car, only: ['id', 'vehicle_id', 'vendor_name', 'receipt_date', 'purchase_date', 'part_number', 'status', 'is_superseded', 'superseded_by', 'duplicate_of'] },
  receipt_items: via('receipts', 'receipt_items_receipt_id_fkey'),
  line_items: { ...via('receipts', 'line_items_receipt_id_fkey'), only: ['id', 'receipt_id', 'part_number', 'description', 'quantity', 'unit_price', 'total_price', 'brand', 'category', 'line_type', 'transaction_date'] },
  // reference, about no car
  harness_model_rules: {}, connector_cavity_layouts: {}, connector_specifications: {}, component_connectors: {}, catalog_parts: {},
};

const NAME = /^[a-z][a-z0-9_]*$/;
const TEST = /^(not\.)?(eq|neq|gt|gte|lt|lte|like|ilike|is|in|cs|cd|ov|fts|plfts)\./;
const list = (x) => (x ? String(x).split(',').map((c) => c.trim()).filter(Boolean) : []);

// The columns of a table a session may name. shape: { what, columns: { name: what it means } } as the database describes itself.
export const columnsOf = (table, shape) => Object.keys(shape.columns).filter((c) => !TABLES[table].only || TABLES[table].only.includes(c));

// The request for some rows of one table, or an error in words. It cannot reach another table: no embedding in select, no logic in where.
export function rowsPath(id, { table, select, where, order, limit, offset } = {}, shape) {
  if (!Object.hasOwn(TABLES, table)) throw new Error(`"${table}" is not a table you can read. car_tables lists them.`);
  const { car: key, via: parent } = TABLES[table]; const known = columnsOf(table, shape);
  const check = (c) => { if (!NAME.test(c) || !known.includes(c)) throw new Error(`${table} has no column "${c}" you can read. It has: ${known.join(', ')}`); return c; };
  const columns = list(select).filter((c) => c !== '*').map(check);
  const tests = Object.entries(where ?? {}).flatMap(([c, t]) => [t].flat().map((x) => [check(c), String(x)]));
  const wrong = tests.find(([, t]) => !TEST.test(t)); if (wrong) throw new Error(`"${wrong[1]}" is not a filter. Write it like eq.5, gte.10, ilike.*relay*, is.null, in.(a,b)`);
  // rows that were replaced stay in the table: they are left out unless asked for
  if (known.includes('is_superseded') && !tests.some(([c]) => c === 'is_superseded')) tests.push(['is_superseded', 'not.is.true']);
  const sort = list(order).map((o) => { const m = o.match(/^([a-z][a-z0-9_]*)((?:\.(?:asc|desc))?(?:\.nulls(?:first|last))?)$/); if (!m) throw new Error('order is written like name.asc or name.desc'); return check(m[1]) + m[2]; });
  const q = new URLSearchParams();
  q.set('select', [...(columns.length ? columns : known), ...(parent ? [`of_car:${parent[0]}!${parent[1]}!inner()`] : [])].join(','));
  if (key) q.append(key, `eq.${id}`); else if (parent) q.append('of_car.vehicle_id', `eq.${id}`);
  for (const [c, t] of tests) q.append(c, t);
  if (sort.length) q.set('order', sort.join(','));
  const whole = (x, d) => (Number.isInteger(Number(x)) && x !== null && x !== '' ? Number(x) : d);
  q.set('limit', String(Math.min(Math.max(whole(limit, 100), 1), 1000))); q.set('offset', String(Math.max(whole(offset, 0), 0)));
  return `${table}?${q}`;
}
