#!/usr/bin/env node
// Project one explicitly selected retained sighting through the existing component writer.
// No inference, pixels, filing, new aliases or receipt attribution. See README.md.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { closeSync, fsyncSync, lstatSync, openSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const zero = '00000000-0000-0000-0000-000000000000';
const hash = text => createHash('sha256').update(text).digest('hex');
const origin = 'https://qkgaybvrernstplzjaam.supabase.co';
const ensure = (ok, message) => { if (!ok) throw Error(message); };

export function queryFor({ user, vehicle, after = zero, cohorts = false }) {
  const values = { owner: user, vehicle, after };
  ensure(Object.values(values).every(x => typeof x === 'string' && uuid.test(x)), 'expected lowercase UUIDs');
  return readFileSync(new URL(cohorts ? './component-cohorts.sql' : './project-components.sql', import.meta.url), 'utf8')
    .replace(/:(owner|vehicle|after)::uuid/g, (_, key) => "'" + values[key] + "'::uuid");
}

function pageFor(scope) {
  const sql = queryFor(scope);
  let rows;
  try {
    rows = JSON.parse(execFileSync(fileURLToPath(new URL('../data/q.sh', import.meta.url)), [sql],
      { timeout: 65000, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }));
  } catch { throw Error('component source query unavailable'); }
  ensure(Array.isArray(rows) && rows.length === 1, 'component source query refused');
  return rows[0];
}

export async function plan(scope, page) {
  ensure(page.allowed === true, 'outside the configured reading scope');
  const { COMPONENT_PRESENCE_PROPERTY: property, prepareComponentEvidence } =
    await import('../../supabase/functions/ingest-observation/componentEvidence.ts');
  ensure(page.registered === 1 && Array.isArray(page.matches) && Number.isInteger(page.fetched)
    && page.fetched >= 0 && page.fetched <= 51 && Number.isSafeInteger(page.fold_rows)
    && page.fold_rows >= 0 && (page.fetched < 51 || uuid.test(page.last_id)), 'invalid component page or registry');
  const held = {}, candidates = [];
  const hold = why => { held[why] = (held[why] ?? 0) + 1; };
  for (const r of page.matches) {
    if (typeof r.display_name !== 'string' || typeof r.label !== 'string' || !r.label.trim()
      || r.display_name.toLowerCase() !== r.label.toLowerCase()) {
      hold('not_exact'); continue;
    }
    if (r.names !== 1 || r.regions !== 1) { hold('ambiguous'); continue; }
    // A withdrawn child is not an invitation to re-insert it.
    if (r.prior !== 0) { hold('prior_or_withdrawn'); continue; }
    if (page.fold_rows >= 400) { hold('fold_capacity'); continue; }
    if (!Number.isInteger(r.pos) || r.pos < 0 || r.pos > 999 || !Number.isFinite(r.score)
      || r.score < 0.6 || r.score > 1 || typeof r.source_url !== 'string'
      || !/^https:\/\/[^?#\s]+$/.test(r.source_url) || r.vehicle_id !== scope.vehicle
      || !uuid.test(r.subject_id) || !uuid.test(r.id) || !uuid.test(r.image_id)) { hold('unqualified'); continue; }
    const input = {
      source_slug: 'photo_pipeline', vehicle_id: r.vehicle_id, kind: 'condition',
      component_key: r.subject_key, property_key: property, agent_inferred: true, defer_analysis: true,
      structured_data: { [property]: true },
      component_reading: { source_observation_id: r.id, image_id: r.image_id, source_url: r.source_url,
        path: ['components_seen', String(r.pos), 'label'], value_sha256: hash(r.label), quote: r.label },
    };
    // Only the selected box and literal label leave PostgreSQL. Reuse the handler's shape checks.
    // The intake independently re-reads full originals, registry and witness at admission.
    const components_seen = [];
    components_seen[r.pos] = { label: r.label, bbox: r.box };
    const checked = await prepareComponentEvidence(input, {
      subject_id: r.subject_id, subject_key: r.subject_key, is_active: true,
    }, { id: r.id, vehicle_id: r.vehicle_id, observed_at: r.observed_at, source_url: r.source_url,
      structured_data: { components_seen }, extraction_method: 'reviewed_image_analysis_v1',
      is_superseded: false, superseded_by: null },
    { id: r.image_id, vehicle_id: r.vehicle_id, image_url: r.source_url, superseded_by: null }, true);
    if (!checked.ok) { hold(checked.reason); continue; }
    const token = hash(JSON.stringify([scope.user, input, r.subject_id, r.display_name, r.box, r.score, r.observed_at]));
    candidates.push({ token, input, subject: r.subject_id, box: r.box });
  }
  return { candidates, summary: { examined: Math.min(page.fetched, 50), eligible: page.eligible,
    labels: page.labels, proposed: candidates.length, held, next: page.fetched === 51 ? page.last_id : null } };
}

export function inBuildLog(log, item, id) {
  const { input, box, subject } = item;
  const s = input.component_reading;
  const evidence = log?.component_evidence;
  return evidence?.coverage?.truncated === false && evidence.components?.some(c =>
    c.subject_id === subject && c.component_key === input.component_key && c.identity_basis === 'position_only' &&
    c.presence?.readings?.some(r => r.value === 'present' && r.physical_unit_identity === 'unestablished' &&
      r.agreement_status === 'not_established' && r.observation_ids?.includes(id) &&
      r.source_observation_ids?.includes(s.source_observation_id) && r.quote === s.quote && r.value_sha256 === s.value_sha256 &&
      JSON.stringify(r.selector) === JSON.stringify(s.path) && r.images?.some(i => i.image_id === s.image_id &&
        i.source_observation_id === s.source_observation_id && JSON.stringify(i.bbox) === JSON.stringify(box)))) === true;
}

export async function admit(item, send, read) {
  const { input, subject } = item;
  const r = await send(input);
  ensure(r?.source_role === 'attributed_retained_image_reading' && r.success === true && r.current_source_verified === true && r.model_calls === 0 &&
    r.installation_status === 'unestablished' && uuid.test(r.observation_id) && r.vehicle_id === input.vehicle_id &&
    r.source_observation_id === input.component_reading.source_observation_id && r.component_subject_id === subject &&
    ((r.duplicate === true && r.writes === 0) || (r.duplicate === false && r.writes === 1)),
    'unverified intake result, reconcile before retry');
  ensure(inBuildLog(await read(input.vehicle_id), item, r.observation_id),
    'admitted but missing from the anonymous build log, reconcile before retry');
  return { written: r.writes, duplicate: r.duplicate, visible: true };
}

async function post(path, key, body) {
  let res;
  try {
    res = await fetch(origin + path, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(20000),
      headers: { apikey: key, ...(key.startsWith('sb_') ? {} : { Authorization: 'Bearer ' + key }),
        'Content-Type': 'application/json' },
      body: JSON.stringify(body) });
    if (res.ok) return await res.json();
  } catch { /* Do not print request material. */ }
  throw Error(path.split('/').pop() + ' HTTP ' + (res?.status ?? 'unknown') + ', reconcile before retry');
}

// Intersections count frames. Several positions can share one source reading.
// Preserve unresolved conditions separately from an explicit answer of "none".
export function cohorts(page, includeSources = false) {
  ensure(page.allowed === true && page.truncated === false && Array.isArray(page.sightings)
    && page.sightings.length <= 400, 'cohort scope unavailable or truncated');
  const frames = new Map(), groups = new Map();
  for (const r of page.sightings) {
    ensure(uuid.test(r.frame) && uuid.test(r.parent) && uuid.test(r.observation)
      && typeof r.subject_key === 'string' && Array.isArray(r.frame_conditions), 'invalid sighting');
    if (!frames.has(r.frame)) frames.set(r.frame, { parts: new Set(), axes: new Map() });
    const frame = frames.get(r.frame);
    frame.parts.add(r.subject_key);
    if (!frame.axes.has(r.subject_key)) frame.axes.set(r.subject_key, new Map());
    const axes = frame.axes.get(r.subject_key);
    for (const axis of r.frame_conditions) {
      ensure(uuid.test(axis.observation) && typeof axis.property === 'string'
        && typeof axis.value === 'string', 'invalid frame condition');
      if (!axes.has(axis.property)) axes.set(axis.property, new Set());
      axes.get(axis.property).add(axis.value);
    }
    if (!groups.has(r.subject_key)) groups.set(r.subject_key, new Set());
    groups.get(r.subject_key).add(r.frame);
  }
  const positions = [];
  for (const [position, ids] of groups) {
    const overlap = new Map(), withPosition = new Map();
    for (const id of ids) {
      const {parts, axes} = frames.get(id);
      for (const other of parts) {
        if (other !== position) withPosition.set(other, (withPosition.get(other) ?? 0) + 1);
      }
      for (const [property, values] of axes.get(position)) {
        const conflict = values.size > 1;
        const value = conflict ? null : [...values][0];
        const key = JSON.stringify([property,value]);
        if (!overlap.has(key)) overlap.set(key, { property, value, conflict, frames: 0 });
        overlap.get(key).frames++;
      }
    }
    positions.push({position, frames: ids.size, shares_frame_with: Object.fromEntries(withPosition),
      frame_conditions: [...overlap.values()]});
  }
  return { frames: frames.size, positions, ...(includeSources ? { sightings: page.sightings } : {}) };
}

export async function main(argv, env = process.env) {
  const { values } = parseArgs({ args: argv, options: {
    user: { type: 'string' }, vehicle: { type: 'string' }, after: { type: 'string' },
    private: { type: 'boolean' }, cohorts: { type: 'boolean' }, apply: { type: 'string' }, journal: { type: 'string' },
  } });
  if (values.cohorts) {
    ensure(values.apply === undefined && values.after === undefined && values.journal === undefined,
      'cohorts are read-only and use the whole bounded vehicle scope');
    return cohorts(pageFor(values), values.private);
  }
  const result = await plan(values, pageFor(values));
  if (values.apply === undefined) {
    if (values.private) result.summary.review = result.candidates.map(({ token, input, box }) =>
      ({ token, key: input.component_key, image: input.component_reading.image_id,
        reading: input.component_reading.source_observation_id, box }));
    return result.summary;
  }
  const picked = result.candidates.filter(c => c.token === values.apply);
  ensure(picked.length === 1, 'sighting changed, absent or previously processed');
  const service = env.SUPABASE_SERVICE_ROLE_KEY, anon = env.VITE_SUPABASE_ANON_KEY ?? env.SUPABASE_ANON_KEY;
  let publicKey = anon?.startsWith('sb_publishable_');
  if (anon && !publicKey) {
    try { publicKey = JSON.parse(Buffer.from(anon.split('.')[1], 'base64url')).role === 'anon'; }
    catch { publicKey = false; }
  }
  ensure(publicKey && env.NUKE_PHOTO_KEYS_APPLY === '1' && service && anon && service !== anon && env.SUPABASE_URL === origin,
    'explicit photo-key apply and matching database credentials required');
  ensure(values.journal?.startsWith('/'), 'provide a private absolute --journal directory');
  const journal = lstatSync(values.journal);
  ensure(journal.isDirectory() && journal.uid === process.getuid() && !(journal.mode & 0o077),
    'journal must be an owner-only directory');
  const log = body => post('/rest/v1/rpc/vehicle_build_log_public', anon,
    { p_vehicle_id: body, p_include_reported: false, p_include_visual: false });
  const before = await log(values.vehicle);
  ensure(before?.component_evidence?.coverage?.truncated === false, 'anonymous component reader unavailable');
  // Reserve the exact request before transmission. An ambiguous response is never an automatic retry.
  const fd = openSync(values.journal + '/' + values.apply + '.jsonl', 'wx', 0o600);
  const record = state => {
    writeFileSync(fd, JSON.stringify({ at: new Date().toISOString(), ...state }) + '\n');
    fsyncSync(fd);
  };
  try {
    record({ pending: values.apply });
    const receipt = await admit(picked[0], async body => {
      const r = await post('/functions/v1/ingest-observation', service, body);
      if (uuid.test(r?.observation_id)) record({ observation_id: r.observation_id });
      return r;
    }, log);
    record(receipt);
    return receipt;
  } finally { closeSync(fd); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main(process.argv.slice(2)).then(r => console.log(JSON.stringify(r))).catch(e => {
    console.error(e.message);
    process.exitCode = 1;
  });
}
