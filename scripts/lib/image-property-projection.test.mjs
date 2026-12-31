import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash } from 'node:crypto';
import { applyImagePropertyClaims as applyBatchClaims, projectImageProperties, childCarriesOnlyEnumAndPointers, PROJECTION_VERSION } from './image-property-projection.mjs';

const applyImagePropertyClaims = (sb, claims, options = {}) => applyBatchClaims(sb, claims, { ...options, mode: 'legacy' });

const IDS = {
  source: '11111111-1111-4111-8111-111111111111',
  image: '22222222-2222-4222-8222-222222222222',
  vehicle: '33333333-3333-4333-8333-333333333333',
  output: '44444444-4444-4444-8444-444444444444',
  property: '55555555-5555-4555-8555-555555555555',
  witness: '66666666-6666-4666-8666-666666666666',
};
function fixtures() {
  return {
    observation: {
      id: IDS.source, vehicle_id: IDS.vehicle, kind: 'condition', is_superseded: false,
      observed_at: '2026-05-01T08:00:00Z', ingested_at: '2026-05-03T09:00:00Z',
      agent_model: 'recorded-model-v1', agent_tier: 'recorded-tier',
      extraction_method: 'recorded-image-method-v1', confidence_score: 0.8, confidence: 'medium',
      structured_data: {
        analysis_kind: 'image_deep_byok', image_id: IDS.image,
        state_observations: { rust_severity: 'surface', paint_state: 'primer', completeness: 'partial' },
      },
    },
    image: { id: IDS.image, vehicle_id: IDS.vehicle, is_sensitive: false, is_superseded: false,
      is_duplicate: false, vision_gate_status: 'approved', image_vehicle_match_status: null },
  };
}

test('projects only supported scalar properties with source identity and honest clocks', () => {
  const { observation, image } = fixtures();
  const { claims, deferred } = projectImageProperties(observation, image);
  assert.equal(deferred, null);
  assert.equal(claims.length, 3);
  for (const claim of claims) {
    assert.equal(claim.source_slug, 'photo_pipeline');
    assert.equal(claim.kind, 'condition');
    assert.equal(claim.agent_inferred, true);
    assert.equal(claim.defer_analysis, true);
    assert.equal(claim.agent_model, observation.agent_model);
    assert.equal(claim.agent_cost_cents, 0);
    assert.equal(claim.observed_at, observation.ingested_at);
    assert.equal(claim.structured_data.source_observed_at, observation.observed_at);
    assert.equal(claim.structured_data.observed_at_basis, 'source_testimony_recorded_at');
    assert.equal(claim.structured_data.analyzed_at, null);
    assert.equal(claim.structured_data.capture_at, null);
    assert.equal(claim.structured_data.source_observation_id, observation.id);
    assert.match(claim.source_identifier, new RegExp(`^${PROJECTION_VERSION}:${observation.id}:`));
    assert.equal(claim.structured_data.source_extraction_method, observation.extraction_method);
    assert.equal(Object.hasOwn(claim, 'confidence_score'), false);
  }
});

test('exact replay and differently ordered source fields produce identical bytes', () => {
  const { observation, image } = fixtures();
  const first = projectImageProperties(observation, image);
  const reordered = structuredClone(observation);
  reordered.structured_data.state_observations = { completeness: 'partial', paint_state: 'primer', rust_severity: 'surface' };
  assert.deepEqual(projectImageProperties(reordered, image), first);
  assert.deepEqual(projectImageProperties(observation, image), first);
});

test('transport source proof preserves the existing v1 identity and includes only the immutable hash inputs', () => {
  const { observation, image } = fixtures();
  const { claims } = projectImageProperties(observation, image);
  const expectedHash = ['b94f4925ade0599a', '65510972c1e6f7a0', 'b775b6cfaca3f6d2', 'cf992c11485f20a1'].join('');
  for (const claim of claims) {
    assert.equal(claim.structured_data.source_result_hash, expectedHash);
    assert.equal(createHash('sha256').update(claim.source_result_json).digest('hex'), expectedHash);
    assert.equal(claim.source_identifier, `${PROJECTION_VERSION}:${observation.id}:${expectedHash}:${claim.property_key}`);
    assert.equal(Object.hasOwn(claim.structured_data, 'source_result_json'), false);
    assert.deepEqual(Object.keys(JSON.parse(claim.source_result_json)),
      ['observation_id', 'image_id', 'vehicle_id', 'model', 'method', 'recorded_at', 'state_observations']);
  }
});

test('a new source result keeps the old claim identity and creates a distinct new one', () => {
  const { observation, image } = fixtures();
  const old = projectImageProperties(observation, image).claims[0];
  const revised = structuredClone(observation);
  revised.id = IDS.output;
  revised.agent_model = 'recorded-model-v2';
  assert.notEqual(projectImageProperties(revised, image).claims[0].source_identifier, old.source_identifier);
  assert.deepEqual(projectImageProperties(observation, image).claims[0], old);
});

test('mutable image-cache provenance and private text never enter projected payloads', () => {
  const { observation, image } = fixtures();
  observation.structured_data.text_regions = ['private OCR'];
  observation.structured_data.narrative_one_line = 'private source narrative';
  image.ai_scan_metadata = { byok_deep_analysis: { agent_model: 'wrong-current-model', analyzed_at: new Date().toISOString() } };
  const serialized = JSON.stringify(projectImageProperties(observation, image));
  for (const privateText of ['private OCR', 'private source narrative', 'wrong-current-model']) {
    assert.equal(serialized.includes(privateText), false);
  }
});

test('missing provenance, invalid clocks and low/unknown confidence defer rather than fabricate', () => {
  for (const patch of [
    { agent_model: null }, { extraction_method: '' }, { ingested_at: null }, { ingested_at: 'invalid' },
    { confidence_score: null }, { confidence_score: NaN }, { confidence_score: '0.8' },
    { confidence_score: 0.59 }, { confidence_score: 1.1 },
  ]) {
    const { observation, image } = fixtures();
    const result = projectImageProperties({ ...observation, ...patch }, image);
    assert.deepEqual(result.claims, []);
    assert.ok(result.deferred);
  }
});

test('private, wrong-vehicle, superseded, duplicate and held images never project', () => {
  for (const patch of [
    { vehicle_id: IDS.output }, { id: IDS.output }, { is_sensitive: true },
    { is_superseded: true }, { is_duplicate: true }, { vision_gate_status: 'held' },
    { image_vehicle_match_status: 'mismatch' }, { image_vehicle_match_status: 'unrelated' },
  ]) {
    const { observation, image } = fixtures();
    assert.deepEqual(projectImageProperties(observation, { ...image, ...patch }).claims, []);
  }
});

test('review flags and legacy low-confidence qualification are honored', () => {
  for (const flag of ['needs_review', 'needs_clarification', 'attribution_doubt']) {
    const { observation, image } = fixtures();
    observation.structured_data[flag] = true;
    assert.deepEqual(projectImageProperties(observation, image).claims, []);
  }
  const { observation, image } = fixtures();
  observation.confidence = 'low'; // Existing raw BYOK writer stores needs_review here.
  assert.deepEqual(projectImageProperties(observation, image).claims, []);
});

test('unknown values and other analysis types never turn into defaults or specifications', () => {
  const { observation, image } = fixtures();
  observation.structured_data.state_observations = { rust_severity: 'unknown', paint_state: 'blue', completeness: 'running' };
  assert.deepEqual(projectImageProperties(observation, image).claims, []);
  observation.structured_data.analysis_kind = 'apple_labels';
  assert.deepEqual(projectImageProperties(observation, image).claims, []);
  observation.structured_data.analysis_kind = 'image_deep_byok';
  observation.is_superseded = true;
  assert.deepEqual(projectImageProperties(observation, image).claims, []);
});

function applyFixture(options = {}) {
  const { observation, image } = fixtures();
  const claims = projectImageProperties(observation, image).claims;
  const calls = [];
  const first = claims[0];
  const row = {
    id: IDS.output, vehicle_id: first.vehicle_id, property_id: IDS.property,
    property_key: first.property_key, observation_properties: { property_key: first.property_key },
    structured_data: first.structured_data, confidence_score: 0.6, observed_at: first.observed_at,
    ingested_at: '2026-05-03T09:00:01.123456Z', source_identifier: first.source_identifier,
    extraction_method: first.extraction_method, agent_model: first.agent_model,
    raw_source_ref: first.raw_source_ref, kind: first.kind, is_superseded: false,
    source_observation_id: first.structured_data.source_observation_id,
    source: { slug: first.source_slug },
    ...options.row,
  };
  const sb = {
    functions: { async invoke(name, argument) {
      calls.push({ name, argument });
      assert.equal(name, 'ingest-observation');
      if (options.invokeThrows) throw new Error('private invocation error');
      return options.invokeResponse ?? { data: { success: true, observation_id: IDS.output, duplicate: !!options.duplicate }, error: null };
    } },
    from(table) {
      const query = new Proxy({}, { get: (_, name) => {
        if (name === 'then') return (resolve, reject) => Promise.resolve().then(async () => {
          if (options.readThrows && table !== 'observation_properties') throw new Error('private readback error');
          if (table === 'vehicle_observations') return { data: row, error: options.rowError ?? null };
          if (table === 'observation_witnesses') return { data: options.witnesses ?? [{ id: IDS.witness }], error: options.witnessError ?? null };
          if (table === 'observation_properties') {
            if (options.registryDelayMs) await new Promise(resolve => setTimeout(resolve, options.registryDelayMs));
            if (options.registryThrows) throw new Error('private registry error');
            return { data: options.registryData ?? claims.map(claim => ({ id: IDS.property, property_key: claim.property_key })), error: options.registryError ?? null };
          }
          throw new Error(`unexpected read ${table}`);
        }).then(resolve, reject);
        return () => query;
      } });
      return query;
    },
  };
  return { sb, calls, claims };
}

test('canonical landing counts success only after typed property/witness readback', async () => {
  const { sb, claims, calls } = applyFixture();
  const result = await applyImagePropertyClaims(sb, claims.slice(0, 1));
  assert.equal(result.inserted, 1);
  assert.equal(result.verified, 1);
  assert.equal(result.failed, 0);
  assert.equal(calls[0].argument.body.defer_analysis, true);
});

test('exact replay reports a verified duplicate without inventing a new insertion', async () => {
  const { sb, claims } = applyFixture({ duplicate: true });
  const result = await applyImagePropertyClaims(sb, claims.slice(0, 1));
  assert.equal(result.inserted, 0);
  assert.equal(result.duplicates, 1);
  assert.equal(result.verified, 1);
});

for (const [name, options] of [
  ['invoke rejection', { invokeThrows: true }],
  ['HTTP success without persisted ID', { invokeResponse: { data: { success: true }, error: null } }],
  ['consumer failure', { invokeResponse: { data: { success: false }, error: null } }],
  ['invoke error with apparent success', { invokeResponse: { data: { success: true, observation_id: IDS.output }, error: {} } }],
  ['readback error', { rowError: {} }],
  ['readback rejection', { readThrows: true }],
  ['missing property link', { row: { property_id: null } }],
  ['wrong property identity', { row: { property_id: IDS.witness } }],
  ['wrong vehicle', { row: { vehicle_id: IDS.output } }],
  ['missing witness', { witnesses: [] }],
  ['multiple derived witnesses', { witnesses: [{ id: IDS.witness }, { id: IDS.output }] }],
  ['witness query error', { witnessError: {} }],
  ['null stored confidence', { row: { confidence_score: null } }],
  ['negative stored confidence', { row: { confidence_score: -0.1 } }],
  ['unqualified stored confidence', { row: { confidence_score: 0.8 } }],
  ['wrong event clock', { row: { observed_at: '2026-05-03T09:00:01Z' } }],
  ['microsecond event drift', { row: { observed_at: '2026-05-03T09:00:00.000001Z' } }],
  ['missing ingest clock', { row: { ingested_at: null } }],
  ['invalid ingest clock', { row: { ingested_at: 'unknown' } }],
  ['ingest before source record', { row: { ingested_at: '2026-05-03T08:59:59.999999Z' } }],
  ['wrong source identity', { row: { source_identifier: 'different-result' } }],
  ['wrong canonical source', { row: { source: { slug: 'other-source' } } }],
  ['wrong method', { row: { extraction_method: 'new-visual-inference' } }],
  ['wrong model', { row: { agent_model: 'unrecorded-model' } }],
  ['wrong source reference', { row: { raw_source_ref: 'different-parent' } }],
  ['wrong kind', { row: { kind: 'specification' } }],
  ['superseded output', { row: { is_superseded: true } }],
  ['source reading only in jsonb, not the typed key', { row: { source_observation_id: null } }],
  ['typed key names another reading', { row: { source_observation_id: IDS.witness } }],
]) {
  test(`${name} stops the bounded pass with failed persistence`, async () => {
    const { sb, claims, calls } = applyFixture(options);
    const result = await applyImagePropertyClaims(sb, claims);
    assert.equal(result.failed, 1);
    assert.equal(result.verified, 0);
    assert.equal(result.inserted, 0);
    assert.equal(calls.length, 1);
  });
}

test('equivalent timezone clocks and an old first-ingest receipt remain valid on replay', async () => {
  const { sb, claims } = applyFixture({ duplicate: true, row: {
    observed_at: '2026-05-03T02:00:00.000000-07:00',
    ingested_at: '2026-05-03T09:00:00.000001+00:00',
  } });
  const result = await applyImagePropertyClaims(sb, claims.slice(0, 1));
  assert.equal(result.failed, 0);
  assert.equal(result.duplicates, 1);
  assert.equal(result.verified, 1);
});

for (const [field, value] of [
  ['projection_version', 'different-version'], ['analysis_kind', 'new-analysis'],
  ['property_key', 'different-property'], ['source_extraction_method', 'different-source-method'],
  ['source_model_confidence', 0.99], ['source_observed_at', '2026-05-02T08:00:00Z'],
  ['observed_at_basis', 'photo_capture'], ['capture_at', '2026-05-01T08:00:00Z'],
  ['analyzed_at', '2026-05-01T08:00:00Z'],
]) {
  test(`altered ${field} cannot count as verified output`, async () => {
    const { observation, image } = fixtures();
    const first = projectImageProperties(observation, image).claims[0];
    const { sb, claims } = applyFixture({ row: {
      structured_data: { ...first.structured_data, [field]: value },
    } });
    const result = await applyImagePropertyClaims(sb, claims.slice(0, 1));
    assert.equal(result.failed, 1);
    assert.equal(result.verified, 0);
  });
}

test('wrong source-result identity cannot count as verified output', async () => {
  const { observation, image } = fixtures();
  const first = projectImageProperties(observation, image).claims[0];
  const { sb, claims } = applyFixture({ row: {
    structured_data: { ...first.structured_data, source_result_hash: 'different-result' },
  } });
  const result = await applyImagePropertyClaims(sb, claims.slice(0, 1));
  assert.equal(result.failed, 1);
  assert.equal(result.verified, 0);
});

for (const [name, options] of [
  ['registry error', { registryError: {} }],
  ['registry rejection', { registryThrows: true }],
  ['missing registered properties', { registryData: [] }],
]) {
  test(`${name} fails before any write attempt`, async () => {
    const { sb, claims, calls } = applyFixture(options);
    const result = await applyImagePropertyClaims(sb, claims);
    assert.equal(result.failed, 1);
    assert.equal(result.verified, 0);
    assert.equal(calls.length, 0);
    assert.equal(JSON.stringify(result).includes('private registry error'), false);
  });
}

test('invalid or exhausted run budgets stop before any write attempt', async () => {
  for (const runMs of [0, -1, 0.5, Infinity, NaN, 60001]) {
    const { sb, claims, calls } = applyFixture();
    const result = await applyImagePropertyClaims(sb, claims, { runMs });
    assert.equal(result.reason, 'invalid_budget');
    assert.equal(result.failed, 1);
    assert.equal(calls.length, 0);
  }
  const { sb, claims, calls } = applyFixture({ registryDelayMs: 10 });
  const result = await applyImagePropertyClaims(sb, claims, { runMs: 1 });
  assert.equal(result.reason, 'run_budget_exhausted');
  assert.equal(result.failed, 1);
  assert.equal(calls.length, 0);
});

function batchFixture(options = {}) {
  const { observation, image } = fixtures();
  const claims = projectImageProperties(observation, image).claims;
  const uuid = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  const registry = claims.map((claim, index) => ({ property_key: claim.property_key, id: uuid(10 + index) }));
  const calls = [];
  const sb = {
    from(table) {
      calls.push({ table });
      assert.equal(table, 'observation_properties');
      const q = { select() { return q; }, in() { return q; },
        async abortSignal() { return { data: registry, error: null }; } };
      return q;
    },
    functions: { async invoke(name, args) {
      calls.push({ name, args });
      assert.equal(name, 'ingest-observation-batch');
      if (options.reject) throw Error('private failed request');
      const results = claims.map((claim, index) => ({ index, success: true,
        observation_id: uuid(100 + index), duplicate: !!options.duplicate,
        vehicle_id: claim.vehicle_id, image_id: claim.structured_data.image_id,
        property_id: registry[index].id, property_key: claim.property_key,
        value: claim.structured_data[claim.property_key],
        source_observation_id: claim.structured_data.source_observation_id,
        source_result_hash: claim.structured_data.source_result_hash,
        source_recorded_at: claim.structured_data.source_recorded_at,
        confidence_score: 0.6, witness_id: uuid(200 + index) }));
      const data = { success: true, source_id: IDS.source, total: claims.length, ingested: options.duplicate ? 0 : claims.length,
        duplicates: options.duplicate ? claims.length : 0, failed: 0, results };
      options.change?.(data);
      return { data, error: options.error ?? null };
    } },
  };
  return { sb, claims, registry, calls };
}

test('default batch mode lands all claims with one canonical request and transaction proof', async () => {
  const f = batchFixture(); let requests = 0;
  const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry, onRequest: () => requests++ });
  assert.equal(result.verified, 3); assert.equal(result.inserted, 3); assert.equal(result.failed, 0);
  assert.equal(result.requests, 1); assert.equal(requests, 1); assert.equal(f.calls.length, 1);
  assert.equal(f.calls[0].args.body.mode, 'cached_image_property_projection_v1');
  assert.deepEqual(f.calls[0].args.body.observations, f.claims);
  assert.ok(f.calls[0].args.timeout > 10000 && f.calls[0].args.timeout <= 45000);
});

test('batch exact replay counts existing verified claims without new insertions', async () => {
  const f = batchFixture({ duplicate: true });
  const result = await applyBatchClaims(f.sb, f.claims);
  assert.equal(result.inserted, 0); assert.equal(result.duplicates, 3); assert.equal(result.verified, 3);
  assert.equal(result.requests, 2); assert.equal(f.calls.length, 2);
});

for (const [name, change] of [
  ['false success', d => { d.success = false; }],
  ['omitted success', d => { delete d.success; }],
  ['missing result', d => { d.results.pop(); }],
  ['duplicate index', d => { d.results[1].index = 0; }],
  ['string index', d => { d.results[0].index = '0'; }],
  ['negative index', d => { d.results[0].index = -1; }],
  ['out of range index', d => { d.results[0].index = 3; }],
  ['missing observation ID', d => { delete d.results[0].observation_id; }],
  ['same observation twice', d => { d.results[1].observation_id = d.results[0].observation_id; }],
  ['same witness twice', d => { d.results[1].witness_id = d.results[0].witness_id; }],
  ['missing witness', d => { delete d.results[0].witness_id; }],
  ['wrong property', d => { d.results[0].property_id = IDS.output; }],
  ['wrong key', d => { d.results[0].property_key = 'wrong'; }],
  ['wrong vehicle', d => { d.results[0].vehicle_id = IDS.output; }],
  ['wrong image', d => { d.results[0].image_id = IDS.output; }],
  ['wrong source', d => { d.results[0].source_observation_id = IDS.output; }],
  ['wrong source hash', d => { d.results[0].source_result_hash = 'wrong'; }],
  ['wrong source clock', d => { d.results[0].source_recorded_at = '2026-10-03T00:00:00Z'; }],
  ['missing source registry identity', d => { delete d.source_id; }],
  ['wrong value', d => { d.results[0].value = 'perforation'; }],
  ['truth confidence', d => { d.results[0].confidence_score = 1; }],
  ['unknown confidence', d => { d.results[0].confidence_score = null; }],
  ['missing duplicate classification', d => { delete d.results[0].duplicate; }],
  ['failed item', d => { d.results[0].success = false; }],
  ['failed aggregate', d => { d.failed = 1; }],
  ['wrong submitted total', d => { d.total = 4; }],
  ['wrong inserted aggregate', d => { d.ingested = 2; d.duplicates = 1; }],
]) test(`batch ${name} rejects all unproven completion and never falls back`, async () => {
  const f = batchFixture({ change });
  const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry });
  assert.equal(result.failed, 1); assert.equal(result.verified, 0); assert.equal(result.inserted, 0);
  assert.equal(f.calls.length, 1); assert.equal(result.reason, 'batch_receipt_invalid');
});

test('batch request rejection or error does not retry, fallback, or expose raw errors', async () => {
  for (const options of [{ reject: true }, { error: { message: 'private failed request' } }]) {
    const f = batchFixture(options);
    const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry });
    assert.equal(result.failed, 1); assert.equal(f.calls.length, 1);
    assert.equal(JSON.stringify(result).includes('private'), false);
  }
});

test('batch bounds reject duplicate identities, missing registry and oversized payload before invocation', async () => {
  for (const mutation of [
    f => { f.claims[1].source_identifier = f.claims[0].source_identifier; },
    f => { f.registry.pop(); },
    f => { f.claims[0].structured_data.unexpected = 'x'.repeat(8 * 1024 * 1024); },
  ]) {
    const f = batchFixture(); mutation(f);
    const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry });
    assert.equal(result.failed, 1); assert.equal(result.verified, 0); assert.equal(f.calls.length, 0);
  }
});

test('batch accepts shuffled complete receipts by explicit index and retains remaining time cap', async () => {
  const f = batchFixture({ change: d => d.results.reverse() });
  const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry, runMs: 500 });
  assert.equal(result.verified, 3); assert.equal(result.failed, 0);
  assert.ok(f.calls[0].args.timeout <= 500);
});

test('batch source registry mismatch fails even when the returned source ID is a valid UUID', async () => {
  const f = batchFixture();
  const result = await applyBatchClaims(f.sb, f.claims, { registry: f.registry, sourceId: IDS.output });
  assert.equal(result.failed, 1); assert.equal(result.verified, 0); assert.equal(f.calls.length, 1);
});

// ── project-cached: the walk over one vehicle's stored readings ─────────────────────────────────────────────────────
// A stand-in for the database client: made-up rows in memory, the same filters the walk sends, and the edge function's
// rule that the same claim is answered as a duplicate.
import { receiptForKeyedResult } from '../photo-pipeline/stage-queue.mjs';
import { projectCachedRun, currentReadingIds, readingIsPictureOfPicture, instantMicros, SINGLE_SLICE } from './image-property-projection.mjs';

const VEHICLE = '77777777-7777-4777-8777-777777777777';
const PROPERTY_IDS = { image_visible_rust_severity: 'aaaaaaaa-0000-4000-8000-000000000001',
  image_visible_paint_stage: 'aaaaaaaa-0000-4000-8000-000000000002', image_visible_assembly_state: 'aaaaaaaa-0000-4000-8000-000000000003' };
function standIn({ isPublic = () => true, failSourceQueryAt = 0, failInvokeAt = 0, failReadingsQueryAt = 0, failRelinkAt = 0, refuseRelink = () => false } = {}) {
  let n = 0;
  const id = prefix => `${prefix.repeat(8)}-0000-4000-8000-${String(++n).padStart(12, '0')}`;
  const db = { rows: [], images: new Map(), witnesses: [], calls: { source: 0, invoke: 0, rpc: 0, prior: 0, readings: 0, relink: 0 } };
  db.reading = (ingestedAt, { image = {}, data = {}, ...over } = {}) => {
    const imageId = id('c');
    db.images.set(imageId, { id: imageId, vehicle_id: VEHICLE, is_sensitive: false, is_superseded: false, is_duplicate: false,
      is_document: false, vision_gate_status: 'approved', image_vehicle_match_status: 'match', ...image });
    const row = { id: id('d'), vehicle_id: VEHICLE, kind: 'condition', is_superseded: false, observed_at: ingestedAt, ingested_at: ingestedAt,
      agent_model: 'made-up-model', agent_tier: null, extraction_method: 'made_up_reader_v1', confidence: 'medium', confidence_score: 0.8,
      structured_data: { analysis_kind: 'image_deep_byok', image_id: imageId,
        state_observations: { rust_severity: 'surface', paint_state: 'aged', completeness: 'assembled' }, ...data }, ...over };
    db.rows.push(row); db.images.get(imageId).current_observation_id = row.is_superseded ? null : row.id; return row;
  };
  const newestFirst = (a, b) => { const d = instantMicros(b.ingested_at) - instantMicros(a.ingested_at); return d > 0n ? 1 : d < 0n ? -1 : (a.id < b.id ? 1 : -1); };
  const builder = table => {
    const f = { eq: {}, in: null, limit: 1e9 };
    const run = () => {
      if (table === 'vehicle_images') return { data: f.in[1].map(key => db.images.get(key)).filter(Boolean), error: null };
      if (table === 'observation_properties') return { data: f.in[1].map(key => ({ id: PROPERTY_IDS[key], property_key: key })), error: null };
      if (table === 'observation_witnesses') return { data: db.witnesses.filter(w => w.observation_id === f.eq.observation_id && w.image_id === f.eq.image_id), error: null };
      if (f.eq.id) return { data: db.rows.find(row => row.id === f.eq.id) ?? null, error: null };
      if (f.eq['structured_data->>analysis_kind'] === 'image_property_projection') {
        db.calls.prior++;
        assert.equal(f.in[0], 'structured_data->>image_id');
        assert.equal(f.eq.vehicle_id, undefined, 'look up by photo and analysis kind, not vehicle');
        const prior = db.rows.filter(row => row.structured_data.analysis_kind === 'image_property_projection' &&
          f.in[1].includes(row.structured_data.image_id));
        return { count: prior.length, data: prior.slice(0, f.limit).map(row => {
          const key = Object.keys(PROPERTY_IDS).find(k => PROPERTY_IDS[k] === row.property_id);
          return { ...row, registry: key ? { id: row.property_id, property_key: key } : null,
            witnesses: db.witnesses.filter(w => w.observation_id === row.id) };
        }), error: null };
      }
      if (f.in?.[0] === 'structured_data->>image_id') {   // every deep reading naming the photos, whatever its vehicle or currency
        if (++db.calls.readings === failReadingsQueryAt) return { data: null, error: { message: 'made-up failure' } };
        return { data: db.rows.filter(row => row.structured_data?.analysis_kind === f.eq['structured_data->>analysis_kind'] && f.in[1].includes(row.structured_data.image_id))
          .map(row => ({ id: row.id, vehicle_id: row.vehicle_id, kind: row.kind, is_superseded: row.is_superseded, ingested_at: row.ingested_at, image_id: row.structured_data.image_id })), error: null };
      }
      if (++db.calls.source === failSourceQueryAt) return { data: null, error: { message: 'made-up failure' } };
      const keep = row => row.vehicle_id === f.eq.vehicle_id && row.kind === f.eq.kind &&
        row.structured_data.analysis_kind === f.eq['structured_data->>analysis_kind'] &&
        (!f.in || f.in[1].includes(row.id)) && (f.eq.is_superseded === undefined || row.is_superseded === f.eq.is_superseded) &&
        (f.lt ? instantMicros(row.ingested_at) < instantMicros(f.lt)
          : instantMicros(row.ingested_at) < instantMicros(f.or.at) || (instantMicros(row.ingested_at) === instantMicros(f.or.at) && row.id < f.or.id));
      return { data: db.rows.filter(keep).sort(newestFirst).slice(0, f.limit), error: null };
    };
    const b = { select: () => b, eq: (k, v) => { f.eq[k] = v; return b; }, lt: (k, v) => { f.lt = v; return b; }, in: (k, v) => { f.in = [k, v]; return b; },
      or: text => { const m = /^ingested_at\.lt\."([^"]+)",and\(ingested_at\.eq\."([^"]+)",id\.lt\.([0-9a-f-]{36})\)$/.exec(text);
        assert.ok(m && m[1] === m[2], `the keyset filter is well formed: ${text}`); f.or = { at: m[1], id: m[3] }; return b; },
      order: () => b, limit: v => { f.limit = v; return b; }, maybeSingle: () => b, abortSignal: () => b,
      then: (resolve, reject) => Promise.resolve().then(run).then(resolve, reject) };
    return b;
  };
  db.sb = { from: builder,
    rpc: (name, args) => ({ abortSignal: async () => {
      if (name === 'supersede_untyped_cached_image_properties') {
        // the database's re-landing: a successor with the typed key, the old row superseded by it
        if (++db.calls.relink === failRelinkAt) return { data: null, error: { message: 'made-up' } };
        assert.equal(args.p_vehicle_id, VEHICLE);
        const untyped = () => db.rows.filter(r => r.vehicle_id === args.p_vehicle_id && r.extraction_method === 'cached_byok_property_projection_v1' &&
          !r.is_superseded && !r.source_observation_id);
        const current = r => db.rows.some(p => p.id === r.structured_data.source_observation_id && !p.is_superseded);
        let succeeded = 0, refused = 0;
        for (const old of untyped().filter(current)) {
          if (succeeded >= args.p_limit) break;
          if (refuseRelink(old)) { refused++; continue; }
          const successor = { ...old, id: id('5'), source_observation_id: old.structured_data.source_observation_id };
          db.witnesses.push({ id: id('9'), observation_id: successor.id, image_id: successor.structured_data.image_id, witness_role: 'derived' });
          db.rows.push(successor); old.is_superseded = true; old.superseded_by = successor.id; succeeded++;
        }
        const left = untyped();
        return { data: { vehicle_id: args.p_vehicle_id, succeeded, refused, held_source_not_current: left.filter(r => !current(r)).length,
          remaining: left.filter(current).length }, error: null };
      }
      db.calls.rpc++; assert.equal(name, 'observation_is_public'); const answer = isPublic(args.p_data); return answer === 'error' ? { data: null, error: { message: 'made-up' } } : { data: answer, error: null }; } }),
    functions: { invoke: async (name, { body }) => {
      assert.equal(name, 'ingest-observation', 'the one-at-a-time route never calls the batch intake');
      if (++db.calls.invoke === failInvokeAt) return { data: null, error: { message: 'made-up 500' } };
      const prior = db.rows.find(row => row.source_identifier === body.source_identifier);
      if (prior) return { data: { success: true, observation_id: prior.id, duplicate: true }, error: null };
      const row = { id: id('f'), vehicle_id: body.vehicle_id, kind: body.kind, is_superseded: false, property_id: PROPERTY_IDS[body.property_key],
        structured_data: body.structured_data, confidence_score: 0.6, observed_at: body.observed_at, ingested_at: '2026-11-11T12:00:00.000000+00:00',
        source_identifier: body.source_identifier, extraction_method: body.extraction_method, agent_model: body.agent_model,
        raw_source_ref: body.raw_source_ref, source: { slug: body.source_slug },
        // ingest-observation's cachedImagePropertySourceId: the source reading as the typed key
        source_observation_id: body.extraction_method === 'cached_byok_property_projection_v1' ? body.structured_data.source_observation_id : null };
      db.rows.push(row); db.witnesses.push({ id: id('9'), observation_id: row.id, image_id: body.structured_data.image_id, witness_role: 'derived' });
      return { data: { success: true, observation_id: row.id, duplicate: false }, error: null };
    } } };
  return db;
}
const at = (second, micros = 0) => `2026-11-10T10:00:${String(second).padStart(2, '0')}.${String(micros).padStart(6, '0')}+00:00`;
const walk = (db, options) => projectCachedRun(db.sb, { vehicleId: VEHICLE, before: '2026-11-11T00:00:00.000Z', ...options });

test('project-cached: readings that share one instant across a window edge are all seen', async () => {
  const db = standIn();
  for (const second of [1, 2, 3, 3, 3, 4, 5]) db.reading(at(second));
  const { receipt, exitCode } = await walk(db, { limit: 3, pages: 9 });
  assert.deepEqual([receipt.source_rows, receipt.eligible_claims, receipt.pages_walked, receipt.reached_oldest_row, exitCode], [7, 21, 3, true, 0]);
  const short = await walk(db, { limit: 3, pages: 2 });
  assert.deepEqual([short.receipt.source_rows, short.receipt.reached_oldest_row], [6, false], 'pages that run out do not claim the oldest row');
});

test('project-cached: rows that are not deep readings do not fill a window', async () => {
  const db = standIn();
  db.reading(at(1));
  for (let i = 0; i < 5; i++) db.rows.push({ id: `eeeeeeee-0000-4000-8000-00000000000${i}`, vehicle_id: VEHICLE, kind: 'condition', ingested_at: at(9, i), structured_data: { analysis_kind: 'image_property_projection' } });
  const { receipt } = await walk(db, { limit: 1, pages: 1 });
  assert.deepEqual([receipt.source_rows, receipt.eligible_claims, receipt.reached_oldest_row], [1, 3, false]);
});

test('project-cached --single: lands one claim at a time, and a second run sends nothing', async () => {
  const db = standIn();
  for (let i = 0; i < 9; i++) db.reading(at(i));
  const first = await walk(db, { limit: 4, pages: 9, apply: true, single: true });
  assert.deepEqual([first.receipt.route, first.receipt.inserted, first.receipt.verified, first.receipt.failed, first.receipt.unattempted, first.exitCode], ['single', 27, 27, 0, 0, 0]);
  assert.equal(db.calls.invoke, 27);
  assert.ok(!JSON.stringify(first.receipt).includes('dddddddd') && !('observations' in first.receipt), 'the summed receipt holds no row id');
  const again = await walk(db, { limit: 4, pages: 9, apply: true, single: true });
  assert.deepEqual([again.receipt.eligible_claims, again.receipt.already_projected, again.receipt.inserted, again.receipt.duplicates, again.exitCode], [0, 27, 0, 0, 0]);
  assert.equal(db.calls.invoke, 27, 'a claim a row already holds is not sent again');
});

test('project-cached --single: a superseded projected row is left alone and counted', async () => {
  const db = standIn();
  db.reading(at(1));
  await walk(db, { apply: true, single: true });
  db.rows.find(row => row.structured_data.property_key === 'image_visible_paint_stage').is_superseded = true;
  const { receipt, exitCode } = await walk(db, { apply: true, single: true });
  assert.deepEqual([receipt.already_projected, receipt.already_projected_superseded, receipt.inserted, receipt.failed, exitCode], [3, 1, 0, 0, 0]);
});

test('a keyed replay verifies each live child and leaves retractions untouched', async () => {
  const db = standIn();
  const parent = db.reading(at(1));
  const options = { apply: true, single: true, imageIds: [parent.structured_data.image_id] };
  await walk(db, options);
  const children = db.rows.filter(r => r.source_observation_id === parent.id);
  children[0].is_superseded = true;
  const mixed = await walk(db, options);
  assert.deepEqual([mixed.receipt.already_projected_verified, mixed.receipt.already_projected_superseded], [2, 1]);
  const mixedReceipt = receiptForKeyedResult({ projection: mixed.receipt });
  assert.deepEqual([mixedReceipt.outcome, mixedReceipt.detail.values, mixedReceipt.detail.source_observation_id], ['succeeded', 2, parent.id]);
  for (const child of children) child.is_superseded = true;
  const retracted = await walk(db, options);
  assert.deepEqual([retracted.receipt.already_projected_verified, retracted.receipt.already_projected_superseded], [0, 3]);
  const hold = receiptForKeyedResult({ projection: retracted.receipt });
  assert.deepEqual([hold.outcome, hold.detail.skipped, hold.detail.values], ['policy_skip', 'projection_retracted', 0]);
  assert.equal(db.calls.invoke, 3, 'no replay can resurrect a withdrawn property');
});

test('a keyed replay refuses stale, ambiguous, untyped or unwitnessed prior rows without inserting again', async () => {
  for (const damage of [
    (db, c) => { c.source_observation_id = null; },
    (db, c) => { c.source_observation_id = c.id; },
    (db, c) => { c.structured_data.source_observation_id = c.id; },
    (db, c) => { c.structured_data.property_key = 'another_property'; },
    (db, c) => { c.property_id = PROPERTY_IDS.image_visible_assembly_state; },
    (db, c) => { c.structured_data.image_visible_rust_severity = 'pitting'; },
    (db, c) => { c.vehicle_id = c.id; },
    (db, c) => { db.rows.push({ ...c }); },
    db => { db.witnesses.shift(); },
    db => { db.witnesses[0].witness_role = 'support'; },
    db => { db.witnesses[0].image_id = VEHICLE; },
    db => { db.witnesses.push({ ...db.witnesses[0] }); },
  ]) {
    const db = standIn();
    const parent = db.reading(at(1));
    const options = { apply: true, single: true, imageIds: [parent.structured_data.image_id] };
    await walk(db, options);
    damage(db, db.rows.find(row => row.structured_data.property_key === 'image_visible_rust_severity'));
    await assert.rejects(walk(db, options), /prior readback mismatch/, damage.toString());
    assert.equal(db.calls.invoke, 3);
  }
});

test('a capped prior lookup cannot hide a retraction and trigger another insert', async () => {
  const db = standIn();
  const parent = db.reading(at(1));
  const options = { apply: true, single: true, imageIds: [parent.structured_data.image_id] };
  await walk(db, options);
  const child = db.rows.pop();
  db.rows.push(...Array(1000).fill({ ...child, is_superseded: true }));
  await assert.rejects(walk(db, options), /prior rows unavailable/);
  assert.equal(db.calls.invoke, 3);
});

test('project-cached --single: judges the child row, not the source reading prose, and fails closed', async () => {
  // The database stand-in answers like observation_is_public's prose rule: a payment/receipt/amount word makes a row private.
  const privateWord = data => !/(invoice|receipt|\$\s?[0-9])/i.test(JSON.stringify(data));
  let db = standIn({ isPublic: privateWord });
  db.reading(at(1));
  db.reading(at(2), { data: { agent_notes: 'made-up note: no receipt line matches this part, $12 quoted' } });
  let { receipt } = await walk(db, { apply: true, single: true });
  assert.deepEqual([receipt.inserted, receipt.deferred], [6, {}], 'a parent whose notes mention a receipt or an amount still projects its clean child');
  assert.equal(db.calls.rpc, 6, 'the database is asked about each child it would write');
  for (const row of db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1')) {
    assert.equal(JSON.stringify(row.structured_data).includes('made-up note'), false, 'no source prose reaches a child');
  }
  // A child that would itself carry private text is refused, by the database's verdict on the child.
  db = standIn({ isPublic: () => false });
  db.reading(at(1));
  ({ receipt } = await walk(db, { apply: true, single: true }));
  assert.deepEqual([receipt.inserted, receipt.deferred], [0, { child_not_public: 1 }]);
  db = standIn({ isPublic: () => 'error' });
  db.reading(at(1));
  ({ receipt } = await walk(db, { single: true }));
  assert.deepEqual([receipt.eligible_claims, receipt.deferred], [0, { privacy_check_unavailable: 1 }]);
  db = standIn();
  db.reading(at(1));
  await walk(db, {});
  assert.equal(db.calls.rpc, 0, 'the batch route leaves that check to its intake');
});

test('child shape: only an enum, ids, a pointer and fixed words; any extra field or free text is refused', () => {
  const { observation, image } = fixtures();
  const [claim] = projectImageProperties(observation, image).claims;
  assert.equal(childCarriesOnlyEnumAndPointers(claim), true);
  for (const mutate of [
    c => { c.structured_data.agent_notes = 'made-up note'; },
    c => { c.structured_data.narrative = 'made-up text'; },
    c => { c.structured_data.limitation = 'made-up free text'; },
    c => { c.structured_data.source_extraction_method = 'made-up words with spaces and $5'; },
    c => { c.structured_data[c.property_key] = 'made-up value'; },
    c => { delete c.structured_data.source_observation_id; },
    c => { c.raw_source_ref = 'vehicle_observations:not-the-pointer'; },
    c => { c.kind = 'media'; },
  ]) {
    const copy = structuredClone(claim); mutate(copy);
    assert.equal(childCarriesOnlyEnumAndPointers(copy), false);
  }
});

test('intent-only clarification: released on the one-at-a-time route only, when the contract explains the flag', () => {
  const flagged = (patch = {}) => {
    const { observation, image } = fixtures();
    Object.assign(observation.structured_data, { needs_clarification: true, intent: 'documentation', intent_confidence: 0.55, ...patch });
    return { observation, image };
  };
  let { observation, image } = flagged();
  assert.equal(projectImageProperties(observation, image).deferred, 'source_requires_review', 'default route holds');
  assert.equal(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).claims.length, 3);
  assert.equal(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).released_intent_only_clarification, true);
  ({ observation, image } = flagged({ intent: 'unknown', intent_confidence: 0.1 }));
  assert.equal(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).claims.length, 3);
  // The flag beside a confirmed intent has another cause: still held, and so is a missing intent_confidence.
  for (const patch of [{ intent_confidence: 0.9 }, { intent_confidence: undefined }, { intent: undefined, intent_confidence: undefined }, { intent_confidence: 'low' }]) {
    ({ observation, image } = flagged(patch));
    assert.equal(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).deferred, 'source_requires_review');
  }
  // Every other hold stays, flag or no flag.
  for (const patch of [{ needs_review: true }, { attribution_doubt: 'made-up doubt' }, { scene_type: 'receipt_document' }]) {
    ({ observation, image } = flagged(patch));
    assert.deepEqual(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).claims, []);
  }
  ({ observation, image } = flagged());
  observation.confidence = 'low';
  assert.deepEqual(projectImageProperties(observation, image, { releaseIntentOnlyClarification: true }).claims, []);
  ({ observation, image } = flagged());
  for (const patch of [{ is_sensitive: true }, { is_document: true }, { image_vehicle_match_status: 'mismatch' }]) {
    assert.deepEqual(projectImageProperties(observation, { ...image, ...patch }, { releaseIntentOnlyClarification: true }).claims, []);
  }
});

test('project-cached --single: counts intent-only releases; the batch route still holds them', async () => {
  const flagged = { needs_clarification: true, intent: 'inspection', intent_confidence: 0.55 };
  let db = standIn();
  db.reading(at(1), { data: flagged });
  db.reading(at(2), { data: { ...flagged, intent_confidence: 0.9 } });
  db.reading(at(3), { image: { is_sensitive: true }, data: flagged });
  let { receipt } = await walk(db, { apply: true, single: true });
  assert.deepEqual([receipt.inserted, receipt.released_intent_only_clarification, receipt.deferred],
    [3, 1, { source_requires_review: 1, image_not_eligible: 1 }]);
  db = standIn();
  db.reading(at(1), { data: flagged });
  ({ receipt } = await walk(db, {}));
  assert.deepEqual([receipt.eligible_claims, receipt.deferred], [0, { source_requires_review: 1 }]);
});

test('project-cached: a photographed paper is deferred on either route', async () => {
  const db = standIn();
  db.reading(at(1), { image: { is_document: true } }); db.reading(at(2), { data: { scene_type: 'receipt_document' } }); db.reading(at(3));
  const { receipt } = await walk(db, { single: true });
  assert.deepEqual([receipt.eligible_claims, receipt.deferred], [3, { receipt_document: 1, image_not_eligible: 1 }]);
});

test('project-cached --single: every slice has its own budget, and a failure says what was left', async () => {
  let db = standIn();
  for (let i = 0; i < 15; i++) db.reading(at(i));
  let { receipt, exitCode } = await walk(db, { limit: 99, apply: true, single: true });
  assert.ok(45 > SINGLE_SLICE);
  assert.deepEqual([receipt.inserted, receipt.failed, exitCode], [45, 0, 0]);
  db = standIn({ failInvokeAt: 23 });
  for (let i = 0; i < 15; i++) db.reading(at(i));
  ({ receipt, exitCode } = await walk(db, { limit: 99, apply: true, single: true }));
  assert.deepEqual([receipt.inserted, receipt.failed, receipt.reason, exitCode], [22, 1, 'ingest_failed', 1]);
  assert.equal(receipt.inserted + receipt.unattempted + 1, receipt.eligible_claims, 'landed, the one that failed and the rest add up');
});

test('project-cached: a failed read after rows landed still prints what landed; before, it is an error', async () => {
  const db = standIn({ failSourceQueryAt: 2 });
  for (let i = 0; i < 6; i++) db.reading(at(i));
  const { receipt, exitCode } = await walk(db, { limit: 3, pages: 5, apply: true, single: true });
  assert.deepEqual([receipt.inserted, receipt.failed, receipt.reason, receipt.reached_oldest_row, exitCode], [9, 1, 'source_query_failed', false, 1]);
  await assert.rejects(walk(standIn({ failSourceQueryAt: 1 }), {}), /project-cached: source query failed/);
});

test('project-cached: one page on the batch route keeps the receipt it always printed', async () => {
  const db = standIn();
  const { receipt, exitCode } = await walk(db, { apply: true });
  for (const key of ['inserted', 'duplicates', 'verified', 'failed', 'unattempted', 'requests']) assert.equal(receipt[key], 0, key);
  assert.deepEqual([receipt.route, receipt.eligible_claims, exitCode], ['batch', 0, 1], 'apply with nothing to do is still a failure');
  assert.equal((await walk(db, {})).exitCode, 0, 'a dry run with nothing stored is not');
});

test('project-cached --single with imageIds: only the named photos, through the same checks, and their own deferral reasons', async () => {
  const db = standIn();
  const one = db.reading(at(1)), other = db.reading(at(2));
  const paper = db.reading(at(3), { data: { scene_type: 'receipt_document' } });
  const unknown = db.reading(at(4), { data: { state_observations: { rust_severity: 'unknown', paint_state: 'unknown', completeness: 'unknown' } } });
  const old = db.reading(at(5), { is_superseded: true });
  const only = async (row, extra = {}) => walk(db, { apply: true, single: true, imageIds: [row.structured_data.image_id], ...extra });
  let { receipt, exitCode } = await only(one);
  assert.deepEqual([receipt.source_rows, receipt.inserted, receipt.verified, receipt.failed, exitCode], [1, 3, 3, 0, 0]);
  assert.deepEqual(receipt.current_reading_ids, [one.id], 'the receipt names the reading it judged current for the photo');
  assert.equal(db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1' && r.structured_data.image_id === other.structured_data.image_id).length, 0, 'the other photo was not touched');
  ({ receipt } = await only(paper));
  assert.deepEqual([receipt.eligible_claims, receipt.deferred], [0, { receipt_document: 1 }], 'the projection\'s own holds still apply');
  ({ receipt } = await only(unknown));
  assert.deepEqual([receipt.eligible_claims, receipt.deferred], [0, { no_known_scalar_values: 1 }]);
  ({ receipt } = await only(old));
  assert.equal(receipt.source_rows, 0, 'a superseded reading is not selected when photos are named');
  ({ receipt } = await only(one));
  assert.deepEqual([receipt.eligible_claims, receipt.already_projected, receipt.inserted], [0, 3, 0], 'a second call for the same photo sends nothing');
  for (const bad of [[], ['not-a-uuid'], Array(101).fill(one.structured_data.image_id)]) {
    await assert.rejects(walk(db, { imageIds: bad }), /imageIds must be 1\.\.100 uuids/);
  }
});

test('project-cached --single with imageIds: only the reading the photo points at, never a second unsuperseded one', async () => {
  const db = standIn();
  const landed = db.reading(at(1));
  const imageId = landed.structured_data.image_id;
  // a retried intake left a second, unsuperseded reading of the same photo that the photo does not point at
  db.rows.push({ ...landed, id: 'dddddddd-0000-4000-8000-0000000000aa', ingested_at: at(2), structured_data: { ...landed.structured_data, state_observations: { rust_severity: 'perforation', paint_state: 'bare_metal', completeness: 'stripped' } } });
  const { receipt } = await walk(db, { apply: true, single: true, imageIds: [imageId] });
  assert.deepEqual([receipt.source_rows, receipt.inserted], [1, 3]);
  const keyed = db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1');
  assert.deepEqual(keyed.map(r => r.structured_data.source_observation_id), [landed.id, landed.id, landed.id], 'every value comes from the reading the photo carries');
  assert.ok(!keyed.some(r => r.structured_data.rust_severity === 'perforation'));
});

test('a reading whose own words say picture of a picture keys nothing new: the words the database reads as a print', async () => {
  const db = standIn();
  // the reviewed reader gave a vehicle scene and an assembly state to a photographed sheet of printed photos; its sentence says so
  const print = db.reading(at(1), { data: { scene_type: 'body_exterior', narrative_one_line: 'Two printed photographs show the car masked for primer.' } });
  const sheet = db.reading(at(2), { data: { scene_type: 'paint_booth', narrative_one_line: 'A printed sheet pairs the booth with painted panels outside.' } });
  const label = db.reading(at(3), { data: { scene_type: 'engine_bay', narrative_one_line: 'An engine on a stand.', components_seen: [{ label: 'Album page of engine photos' }] } });
  const screen = db.reading(at(4), { data: { scene_type: 'product_screenshot' } });
  const reference = db.reading(at(5), { data: { scene_type: 'cross_reference' } });
  const real = db.reading(at(6), { data: { scene_type: 'body_exterior', narrative_one_line: 'Masking paper covers the glass while the sheet metal is in primer.' } });
  for (const row of [print, sheet, label]) {
    const { receipt } = await walk(db, { apply: true, single: true, imageIds: [row.structured_data.image_id] });
    assert.deepEqual([receipt.eligible_claims, receipt.inserted, receipt.deferred], [0, 0, { picture_of_picture: 1 }], row.structured_data.scene_type);
  }
  // a paper or screen scene alone is not this hold (no measured case of a wrong keyed value; the scene values have no
  // registry definition yet): such a reading keys as it did before
  for (const row of [screen, reference]) {
    const { receipt } = await walk(db, { apply: true, single: true, imageIds: [row.structured_data.image_id] });
    assert.deepEqual([receipt.inserted, receipt.deferred], [3, {}], row.structured_data.scene_type);
  }
  const { receipt } = await walk(db, { apply: true, single: true, imageIds: [real.structured_data.image_id] });
  assert.deepEqual([receipt.inserted, receipt.deferred], [3, {}], 'masking paper and sheet metal are not a print');
  // the same pattern as the database's photo_reading_is_print: the narrative and the first component label only
  assert.equal(readingIsPictureOfPicture({ narrative_one_line: 'Printed 4x6 picture of the dash.' }), true);
  assert.equal(readingIsPictureOfPicture({ narrative_one_line: 'A dash.', components_seen: [{ label: 'Gauge' }, { label: 'printed sheet' }] }), false, 'a later component label is not read, as in the database');
  assert.equal(readingIsPictureOfPicture({ narrative_one_line: 'A part number is printed on the tag.' }), false);
  assert.equal(readingIsPictureOfPicture(null), false);
});

test('project-cached --single with imageIds: the current reading is chosen as the database chooses it', async () => {
  // a stamp that kept no pointer (readings made before the pointer existed): the photo's newest current reading on this vehicle
  const db = standIn();
  const older = db.reading(at(1));
  const imageId = older.structured_data.image_id;
  const newer = { ...older, id: 'dddddddd-0000-4000-8000-0000000000bb', ingested_at: at(2), structured_data: { ...older.structured_data, state_observations: { rust_severity: 'pitting', paint_state: 'primer', completeness: 'partial' } } };
  db.rows.push(newer);
  db.images.get(imageId).current_observation_id = null;
  const fallback = await walk(db, { apply: true, single: true, imageIds: [imageId] });
  assert.deepEqual([fallback.receipt.source_rows, fallback.receipt.inserted], [1, 3]);
  assert.deepEqual([...new Set(db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1').map(r => r.structured_data.source_observation_id))], [newer.id]);
  // a photo no deep reading names projects nothing
  const bare = standIn(); const lone = bare.reading(at(1)); bare.rows.length = 0;
  const none = await walk(bare, { apply: true, single: true, imageIds: [lone.structured_data.image_id] });
  assert.deepEqual([none.receipt.source_rows, none.receipt.eligible_claims, none.receipt.reached_oldest_row, none.exitCode], [0, 0, true, 1]);
  // the lookup failing is an error, not "no reading"
  const broken = standIn({ failReadingsQueryAt: 1 }); const r = broken.reading(at(1));
  await assert.rejects(walk(broken, { apply: true, single: true, imageIds: [r.structured_data.image_id] }), /current readings unavailable/);

  // the rule itself, row by row
  const I = 'cccccccc-0000-4000-8000-000000000001', A = 'dddddddd-0000-4000-8000-00000000000a', B = 'dddddddd-0000-4000-8000-00000000000b', C = 'dddddddd-0000-4000-8000-00000000000c';
  const row = (id, second, over = {}) => ({ id, vehicle_id: VEHICLE, kind: 'condition', is_superseded: false, ingested_at: at(second), image_id: I, ...over });
  const pick = (stamp, rows) => currentReadingIds([{ id: I, current_observation_id: stamp }], rows, VEHICLE);
  assert.deepEqual(pick(A, [row(B, 9), row(A, 1)]), [A], 'the stamp wins over a newer reading');
  assert.deepEqual(pick(A, [row(A, 1), row(B, 9)]), [A], 'whatever order the rows come back in');
  assert.deepEqual(pick(A, [row(A, 9, { is_superseded: true }), row(B, 1), row(C, 2)]), [C], 'a stamp that names a superseded reading: the newest current one');
  assert.deepEqual(pick(null, [row(B, 2), row(A, 2), row(C, 1)]), [A], 'the same instant: the lowest id');
  assert.deepEqual(pick(null, [row(A, 1, { ingested_at: null }), row(B, 1)]), [B], 'a reading without a clock comes last');
  assert.deepEqual(pick(null, [row(A, 5, { is_superseded: null })]), [A], 'a null flag is current, as the database counts it');
  assert.deepEqual(pick(null, [row(A, 5, { vehicle_id: '88888888-8888-4888-8888-888888888888' }), row(B, 5, { kind: 'specification' }), row(C, 5, { image_id: 'cccccccc-0000-4000-8000-000000000002' })]), [],
    'another vehicle\'s reading, another kind and another photo are not this photo\'s reading');
});

test('project-cached --single: rows landed before the typed key are re-landed as successors carrying it, once', async () => {
  const db = standIn();
  for (let i = 0; i < 3; i++) db.reading(at(i));
  await walk(db, { pages: 3, apply: true, single: true });
  const child = () => db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1');
  assert.ok(child().every(r => r.source_observation_id === r.structured_data.source_observation_id), 'new rows carry the key');
  const stale = db.reading(at(9));
  await walk(db, { pages: 3, apply: true, single: true });
  // rows written before the key: strip it, as production holds them
  for (const r of child()) r.source_observation_id = null;
  stale.is_superseded = true;   // a reading that is no longer current: its children are held, not re-keyed
  const { receipt, exitCode } = await walk(db, { pages: 3, apply: true, single: true });
  assert.deepEqual(receipt.typed_source, { succeeded: 9, refused: 0, held_source_not_current: 3, remaining: 0, calls: 1 });
  assert.deepEqual([receipt.inserted, receipt.already_projected, exitCode], [0, 9, 0], 'the walk itself sends nothing new');
  const current = child().filter(r => !r.is_superseded);
  assert.equal(current.filter(r => r.source_observation_id).length, 9);
  assert.ok(child().filter(r => r.is_superseded && r.superseded_by).every(r => current.some(c => c.id === r.superseded_by)), 'each old row points at its successor');
  const again = await walk(db, { pages: 3, apply: true, single: true });
  assert.deepEqual(again.receipt.typed_source, { succeeded: 0, refused: 0, held_source_not_current: 3, remaining: 0, calls: 1 }, 'a second run re-lands nothing');
  assert.deepEqual([again.receipt.already_projected, again.receipt.already_projected_superseded, again.receipt.already_projected_verified], [9, 0, 9], 'a re-landed row is not a retracted one');
});

test('project-cached: the re-landing runs on the vehicle walk only, after an apply, and its failure fails the run', async () => {
  let db = standIn();
  db.reading(at(1));
  await walk(db, { single: true });
  assert.equal(db.calls.relink, 0, 'a dry run asks nothing');
  const reading = db.reading(at(2));
  await walk(db, { apply: true, single: true, imageIds: [reading.structured_data.image_id] });
  assert.equal(db.calls.relink, 0, 'the one-photo call leaves it to the vehicle walk');
  db = standIn({ failRelinkAt: 1 });
  db.reading(at(1));
  const { receipt, exitCode } = await walk(db, { apply: true, single: true });
  assert.deepEqual([receipt.inserted, receipt.reason, receipt.failed > 0, exitCode], [3, 'typed_source_relink_failed', true, 1]);
});

test('project-cached: a row the database refuses to re-land is reported and fails the run; the others land', async () => {
  const db = standIn({ refuseRelink: row => row.structured_data.property_key === 'image_visible_paint_stage' });
  db.reading(at(1)); db.reading(at(2));
  await walk(db, { pages: 2, apply: true, single: true });
  for (const r of db.rows.filter(r => r.extraction_method === 'cached_byok_property_projection_v1')) r.source_observation_id = null;
  const { receipt, exitCode } = await walk(db, { pages: 2, apply: true, single: true });
  assert.deepEqual(receipt.typed_source, { succeeded: 4, refused: 2, held_source_not_current: 0, remaining: 2, calls: 2 });
  assert.deepEqual([receipt.reason, receipt.failed > 0, exitCode], ['typed_source_refused', true, 1]);
});
