// node --test scripts/doubts/fact-doubt-cycle.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pickVehicles, main } from './fact-doubt-cycle.mjs';

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const OWNER = id(999);
// step 4 with nothing to ask; a test that is about it brings its own
const words = async () => ({ claimed: 0, answered: 0, tokens: { input: 0, output: 0 }, error_classes: {}, stopped: null });

test('recent landings come first, then round-robin after the cursor, wrapping', () => {
  const all = [id(1), id(2), id(3), id(4)];
  assert.deepEqual(pickVehicles({ recent: [id(3)], all, cursor: null, n: 3 }), { vehicles: [id(3), id(1), id(2)], cursor: id(2) });
  assert.deepEqual(pickVehicles({ recent: [], all, cursor: id(3), n: 2 }), { vehicles: [id(4), id(1)], cursor: id(1) });
  assert.deepEqual(pickVehicles({ recent: [id(1), id(2)], all, cursor: null, n: 2 }).vehicles, [id(1), id(2)]);
  assert.deepEqual(pickVehicles({ recent: ['not-a-uuid'], all, cursor: null, n: 0 }).vehicles, []);
});

test('a fire raises for the picked vehicles, answers department-wide on the subscription, and keeps the cursor', async () => {
  const calls = { raise: [], answer: [] };
  const db = { req: async (path) => path.startsWith('vehicles?') ? [{ id: id(1) }, { id: id(2) }, { id: id(3) }]
    : path.startsWith('vehicle_images?') ? [{ vehicle_id: id(2) }, { vehicle_id: id(77) }] : [] };
  const raise = async (argv) => { calls.raise.push(argv); return { doubts: [{ action: 'inserted' }, { action: 'unchanged' }], retired: 1, skipped_no_frames: [], errors: [] }; };
  const answer = async (argv) => { calls.answer.push(argv); return { pending_for_vehicle: 4, answered: [{ outcome: 'value' }, { outcome: 'cannot_tell' }], failed: [] }; };
  const cursorFile = join(mkdtempSync(join(tmpdir(), 'fdc-')), 'cursor');
  const s = await main(['--owner', OWNER, '--vehicles', '2', '--answer-limit', '5'], {}, { db, words, raise, answer, cursorFile, land: async (argv) => { calls.land = argv; return { landed: 2, duplicate: 0, refused: 1, failed: 0, refusal_classes: { '400: Unsupported property_key for this intake': 1 } }; } });
  assert.deepEqual(calls.raise.map((a) => a[1]), [id(2), id(1)], 'owned recent vehicle first; an unowned landing is ignored');
  assert.deepEqual(calls.answer[0], ['--all-vehicles', '--limit', '5', '--provider', 'subscription']);
  assert.equal(s.raised, 2); assert.equal(s.existing, 2); assert.equal(s.retired, 2);
  assert.equal(s.answered, 2); assert.equal(s.answered_value, 1); assert.equal(s.errors, 0);
  assert.equal(readFileSync(cursorFile, 'utf8'), id(1));
  assert.ok(!JSON.stringify(s).includes('outcome'), 'summary carries counts, not answers');
  assert.deepEqual(calls.land, ['--limit', '50']); assert.equal(s.landed, 2); assert.equal(s.land_refused, 1);
  assert.equal(s.error_classes['land 400: Unsupported property_key for this intake'], 1);
});

test('a dry run passes --dry-run through and writes no cursor', async () => {
  const db = { req: async (path) => path.startsWith('vehicles?') ? [{ id: id(1) }] : [] };
  const seen = [];
  const raise = async (argv) => { seen.push(argv); return { doubts: [{ action: 'would_raise' }], retired: 0, skipped_no_frames: [], errors: [] }; };
  const answer = async (argv) => { seen.push(argv); return { answered: [{ would_ask: true }], failed: [] }; };
  const cursorFile = join(mkdtempSync(join(tmpdir(), 'fdc-')), 'cursor');
  const s = await main(['--owner', OWNER, '--dry-run'], {}, { db, words, raise, answer, cursorFile, land: async (argv) => { seen.push(argv); return { landed: 0, duplicate: 0, refused: 0, failed: 0 }; } });
  assert.ok(seen.every((a) => a.includes('--dry-run')));
  assert.equal(s.raised, 1);
  assert.throws(() => readFileSync(cursorFile, 'utf8'));
});

test('failed answers are counted by class without their values', async () => {
  const db = { req: async (path) => path.startsWith('vehicles?') ? [] : [] };
  const answer = async () => ({ answered: [], failed: [
    { id: 'a', key: 'k', error: "Cannot find package '@anthropic-ai/sdk' imported from /x/y.mjs" },
    { id: 'b', key: 'k', problems: ['value 1234 not allowed'] }] });
  const s = await main(['--owner', OWNER, '--vehicles', '0'], {}, { db, words, raise: async () => ({}), answer, land: async () => ({ landed: 0, duplicate: 0, refused: 0, failed: 0 }), cursorFile: join(mkdtempSync(join(tmpdir(), 'fdc-')), 'c') });
  assert.equal(s.failed, 2);
  assert.equal(s.error_classes.refused_locally, 1);
  assert.ok(Object.keys(s.error_classes).some((k) => k.startsWith("answer: Cannot find package")));
  assert.ok(!JSON.stringify(s).includes('1234'), 'a refused value stays out of the summary');
  assert.equal(s.errors, 0, 'answer failures do not make the fire an error (the heartbeat still lands)');
  assert.equal(s.frames, 2, 'doubts taken up');
  assert.equal(s.read, 0, 'none answered: the heartbeat starts a zero-read run');
});

test('a land step that cannot reach the writer is an error of the fire, by class', async () => {
  const db = { req: async () => [] };
  const s = await main(['--owner', OWNER, '--vehicles', '0', '--answer-limit', '0'], {}, { db, words, raise: async () => ({}), answer: async () => ({}),
    land: async () => ({ landed: 1, duplicate: 0, refused: 0, failed: 2 }), cursorFile: join(mkdtempSync(join(tmpdir(), 'fdc-')), 'c') });
  assert.equal(s.landed, 1); assert.equal(s.land_failed, 2); assert.equal(s.error_classes.land, 1); assert.equal(s.errors, 1);
});

test('undated ownership statements are read last, in one call, and counted with the doubts for the heartbeat', async () => {
  const db = { req: async () => [] }; const seen = [];
  const fire = (over, argv = []) => main(['--owner', OWNER, '--vehicles', '0', ...argv], {}, { db, raise: async () => ({}), answer: async () => ({ answered: [{ outcome: 'value' }], failed: [] }),
    land: async () => ({ landed: 0, duplicate: 0, refused: 0, failed: 0 }), cursorFile: join(mkdtempSync(join(tmpdir(), 'fdc-')), 'c'),
    words: async (a) => { seen.push(a); return { claimed: 30, answered: 28, tokens: { input: 7500, output: 900 }, error_classes: { 'answer refused': 2 }, stopped: null }; }, ...over });
  const s = await fire({});
  assert.deepEqual(seen[0], ['--limit', '30']);
  assert.deepEqual([s.words_asked, s.words_answered, s.words_tokens, s.frames, s.read, s.errors], [30, 28, 8400, 31, 29, 0]);
  assert.equal(s.error_classes['words: answer refused'], 2);
  await fire({}, ['--dry-run', '--words-limit', '5']); assert.deepEqual(seen[1], ['--limit', '5', '--dry-run']);
  await fire({}, ['--words-limit', '0']); assert.equal(seen.length, 2);
  // the plan was at its limit for the doubts: no second try in the same fire
  const full = await fire({ answer: async () => ({ answered: [], failed: [], stopped: 'usage limit: You have hit your 5-hour limit' }) });
  assert.equal(seen.length, 2); assert.equal(full.words_asked, 0); assert.ok(full.stopped.startsWith('usage limit'));
  const stopped = await fire({ words: async () => ({ claimed: 30, answered: 0, tokens: { input: 0, output: 0 }, error_classes: { 'usage limit: #': 1 }, stopped: 'usage limit: x' }) });
  assert.equal(stopped.stopped, 'usage limit: x'); assert.equal(stopped.errors, 0);
  const broken = await fire({ words: async () => { throw new Error('GET evidence_judgment_requests 500 x'); } });
  assert.equal(broken.errors, 1); assert.equal(broken.error_classes['words: GET evidence_judgment_requests # x'], 1);
});
