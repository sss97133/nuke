import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { admit, cohorts, main, inBuildLog, plan, queryFor } from './project-components.mjs';

const id = n => 'cccccccc-1111-4111-8111-' + String(n).padStart(12, '0');
const scope = { user: id(1), vehicle: id(2) };
const row = { image_id: id(3), vehicle_id: scope.vehicle, subject_id: id(4), id: id(5),
  source_url: 'https://images.example/file.jpg', observed_at: '2026-01-02T03:04:05.001Z',
  subject_key: 'engine.alternator', display_name: 'Alternator', label: 'alternator',
  score: 0.96, box: [0, 50, 900, 999], pos: 4, names: 1, regions: 1, prior: 0 };
const fixture = { allowed: true, registered: 1, fetched: 1, labels: 5, eligible: 1,
  matches: [row], fold_rows: 0 };

test('bounded SQL accepts only explicit UUIDs and the configured scope', async () => {
  for (const key of ['user', 'vehicle', 'after']) {
    assert.throws(() => queryFor({ ...scope, [key]: id(1) + "' OR true --" }));
  }
  assert.throws(() => queryFor({ vehicle: scope.vehicle }));
  assert.ok(queryFor({ ...scope, after: id(7) }).includes(id(7)));
  for (const bad of [{ registered: 0 }, { registered: 2 }, { allowed: false }, { fetched: 51 }]) {
    await assert.rejects(plan(scope, { ...fixture, ...bad }));
  }
  const cursor = { ...fixture, fetched: 51, last_id: id(9), matches: [] };
  assert.equal((await plan(scope, cursor)).summary.next, id(9));
});

test('one sighting keeps the original selector and quote without asserting an install or purchase', async () => {
  const { candidates: [c], summary } = await plan(scope, fixture);
  const x = c.input;
  assert.equal(summary.next, null);
  assert.equal(x.component_key, row.subject_key);
  assert.equal(x.agent_inferred, true);
  assert.equal(x.defer_analysis, true);
  assert.deepEqual(x.structured_data, { component_visible_present: true });
  assert.equal(x.observed_at, undefined);
  assert.deepEqual(x.component_reading, {
    source_observation_id: row.id, image_id: row.image_id, source_url: row.source_url,
    path: ['components_seen','4','label'], quote: row.label,
    value_sha256: createHash('sha256').update(row.label).digest('hex'),
  });
  assert.doesNotMatch(JSON.stringify(summary), /https|alternator|cccccccc/);
  const token = async patch => (await plan(scope, { ...fixture, matches: [{ ...row, ...patch }] })).candidates[0].token;
  assert.equal(await token({}), c.token);
  for (const patch of [{ id: id(9) }, { box: [1,2,3,4] }, { label: 'ALTERNATOR' },
    { pos: 0 }, { source_url: 'https://images.example/b.jpg' }, { subject_id: id(8) }]) {
    assert.notEqual(await token(patch), c.token);
  }
});

test('decline weak, competing, withdrawn, malformed and contextual evidence', async () => {
  const matches = [{ label: 'No alternator' }, { label: 'Upper hose behind alternator' },
    { label: 'Alternator housing' }, { label: 'Alternator and belt' }, { names: 2 }, { regions: 2 },
    { box: [1,2,1,4] }, { box: [0,0,1000,999] }, { score: 0.1 }, { pos: 1000 },
    { label: 3 }, { source_url: 'https://example.com/image?token=hidden' },
    { prior: 1 }, { vehicle_id: id(99) }, { observed_at: null }].map(patch => ({ ...row, ...patch }));
  const r = await plan(scope, { ...fixture, matches });
  assert.equal(r.candidates.length, 0);
  assert.equal(Object.values(r.summary.held).reduce((a,b) => a+b, 0), matches.length);
  assert.equal((await plan(scope, { ...fixture, fold_rows: 400 })).summary.held.fold_capacity, 1);
});

test('one frame can carry two subjects, and every admitted link must reach the same reader region', async () => {
  const { candidates } = await plan(scope, { ...fixture, matches: [row, { ...row, subject_key: 'fluid.battery',
    subject_id: id(7), pos: 1, label: 'Battery', display_name: 'Battery', box: [1,2,3,4] }] });
  assert.equal(candidates.length, 2);
  const [a,b] = candidates;
  const selector = a.input.component_reading;
  const receipt = { success: true, duplicate: false, writes: 1, model_calls: 0,
    observation_id: id(6), source_observation_id: row.id, component_subject_id: row.subject_id,
    current_source_verified: true, installation_status: 'unestablished',
    source_role: 'attributed_retained_image_reading', vehicle_id: scope.vehicle };
  const entry = { value: 'present', agreement_status: 'not_established', physical_unit_identity: 'unestablished',
    observation_ids: [id(6)], source_observation_ids: [row.id], value_sha256: selector.value_sha256,
    selector: selector.path, quote: row.label, images: [{ image_id: row.image_id, source_observation_id: row.id, bbox: row.box }] };
  const log = { component_evidence: { coverage: { truncated: false }, components: [
    { subject_id: row.subject_id, component_key: row.subject_key, identity_basis: 'position_only', presence: { readings: [entry] } }] } };
  const send = async input => { assert.deepEqual(input,a.input); return receipt; };
  assert.deepEqual(await admit(a, send, async () => log), { written: 1, duplicate: false, visible: true });
  assert.equal((await admit(a, () => ({ ...receipt, writes: 0, duplicate: true }), () => log)).written, 0);
  assert.equal(inBuildLog(log, b, id(6)), false);
  await assert.rejects(admit(a, () => ({ ...receipt, current_source_verified: false }), () => log), /unverified/);
  await assert.rejects(admit(a, send, () => null), /missing/);
  for (const patch of [{ observation_ids: [id(9)] }, { value: 'absent' }, { selector: [] },
    { images: [{ ...entry.images[0], bbox: [1,2,3,4] }] }, { source_observation_ids: [] }]) {
    const saved = { ...entry };
    Object.assign(entry, patch);
    await assert.rejects(admit(a, send, () => log), /missing/);
    Object.assign(entry, saved);
  }
});

test('overlapping frame groups keep parts separate, conflicts visible and sources private', async () => {
  const axis = value => ({ property: 'image_visible_rust_severity', value, observation: id(90) });
  const a = { frame:id(1), parent:id(2), observation:id(3), subject_key:'engine.alternator',
    frame_conditions:[axis('surface'),axis('surface')] };
  const b = { ...a, subject_key:'engine.belt', parent:id(4), observation:id(5), frame_conditions:[] };
  const c = { ...a, frame:id(6), observation:id(7), frame_conditions:[axis('surface'), axis('none')] };
  const input = { allowed:true, truncated:false, sightings:[a,b,c] };
  const report = cohorts(input);
  assert.equal(report.frames,2);
  assert.equal(report.positions[0].frames,2);
  assert.deepEqual(report.positions[0].shares_frame_with, { 'engine.belt':1 });
  assert.deepEqual(report.positions[0].frame_conditions.map(x => [x.value,x.conflict,x.frames]),
    [['surface',false,1],[null,true,1]]);
  assert.deepEqual(report.positions[1].frame_conditions,[]);
  assert.doesNotMatch(JSON.stringify(report), /cccccccc/);
  assert.deepEqual(cohorts(input,true).sightings,input.sightings);
  assert.equal(cohorts({...input,sightings:[]}).frames,0);
  assert.throws(() => cohorts({...input,truncated:true}));
  assert.throws(() => cohorts({...input,allowed:false}));
  for (const flag of ['--apply','--after','--journal']) {
    await assert.rejects(main(['--cohorts',flag,id(1)]),/read-only/);
  }
  const sql = queryFor({...scope,cohorts:true});
  assert.ok(sql.includes(scope.vehicle) && sql.includes(scope.user));
  assert.match(sql,/component_reading_current/);
});
