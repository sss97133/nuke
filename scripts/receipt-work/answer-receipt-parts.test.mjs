import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildTask, closedAnswer, questionParts, answerProblems, main, BLIND_FIELDS } from './answer-receipt-parts.mjs';

const params = {
  description: 'Front brake rotor', part_number: 'BR-1', zone: 'front_suspension', end_hint: 'front',
  vendor_name: 'A Vendor', total_price: 140, purchase_date: '2026-01-02', trigger_conclusion: 'photographed_after_window',
  printed_claims: { x: 1 }, context: { y: 2 }, candidate_image_ids: ['a1', 'b2'],
  round: 2, chosen_because: [{ image_id: 'a1', seen: 'brake rotor, said an earlier reading' }],
};
const frames = [{ file: 'frame-1.jpg', image_id: 'a1' }, { file: 'frame-2.jpg', image_id: 'b2' }];

test('the blind task carries the whitelisted line words and frames only', () => {
  const t = buildTask(params, frames);
  assert.deepEqual(t.frames, ['frame-1.jpg', 'frame-2.jpg']);
  assert.deepEqual(Object.keys(t.receipt_line).sort(), [...BLIND_FIELDS].sort());
  const text = JSON.stringify(t);
  for (const leak of ['A Vendor', '140', '2026-01-02', 'photographed_after_window', 'printed_claims', 'context', 'a1', 'chosen_because', 'earlier reading', 'round']) assert.ok(!text.includes(leak), leak);
});

// 2026-12-30: a fan clutch on an engine on a shop stand was answered installed = yes, and the vehicle's page said it was seen on the car.
test('installed is defined for a part on an engine that is out of the vehicle: no', () => {
  const rule = buildTask(params, frames).rules.filter((r) => r.startsWith('installed:'));
  assert.equal(rule.length, 1);
  const no = rule[0].split(';').find((x) => x.trim().startsWith('"no" when'));
  for (const said of ['loose', 'boxed', 'bench', 'another vehicle', 'engine, gearbox or axle that is itself out of the vehicle', 'stand']) assert.ok(no.includes(said), said);
});

test('the model gets each frame under its own name, then the question, and nothing it is not to know', () => {
  const parts = questionParts(params, frames.map((f, i) => ({ ...f, data: `picture-${i + 1}` })));
  assert.deepEqual(parts.slice(0, 4), [{ text: 'frame-1.jpg' }, { jpeg: 'picture-1' }, { text: 'frame-2.jpg' }, { jpeg: 'picture-2' }]);
  assert.equal(parts.length, 5); assert.ok(parts[4].text.startsWith(JSON.stringify(buildTask(params, frames))));
  for (const known of ['a1', 'b2', 'chosen_because', 'purchase_date']) assert.ok(!JSON.stringify(parts).includes(known), known);
});

test('closedAnswer keeps the schema keys only and turns the frame named into its photo', () => {
  assert.deepEqual(closedAnswer({ visible: 'yes', installed: 'yes', frame: 'frame-2.jpg', confidence: '0.8', extra: 'x' }, frames),
    { visible: 'yes', installed: 'yes', confidence: 0.8, image_id: 'b2' });
  assert.equal(closedAnswer({ visible: 'yes', frame: './frame-1.jpg' }, frames).image_id, 'a1');
  assert.equal(closedAnswer({ visible: 'no', frame: null }, frames).image_id, null);
  // an id the reader wrote itself is not taken: it could be another photo's
  assert.equal(closedAnswer({ visible: 'yes', image_id: 'a1' }, frames).image_id, null);
  assert.ok(answerProblems(params, closedAnswer({ visible: 'yes', installed: 'no', frame: 'frame-9.jpg', confidence: 0.5 }, frames)).includes('image_id must be one of candidate_image_ids'));
});

// 2026-12-30: two rocker panel answers said the panel was not in the photo and "not installed". The next run dropped both.
test('a part out of sight is not "not installed": the photo cannot tell', () => {
  for (const visible of ['no', 'cannot_tell']) assert.equal(closedAnswer({ visible, installed: 'no', frame: null }, frames).installed, 'cannot_tell');
  assert.equal(closedAnswer({ visible: 'yes', installed: 'no', frame: 'frame-1.jpg' }, frames).installed, 'no');
  // the opposite claim is not smoothed over: it is still refused
  assert.ok(answerProblems(params, closedAnswer({ visible: 'no', installed: 'yes', frame: null, confidence: 0.9 }, frames)).includes('installed = yes needs visible = yes'));
  assert.ok(buildTask(params, frames).rules.some((r) => r.startsWith('installed:') && r.endsWith('always when visible is not "yes".')));
});

test('answerProblems mirrors the store and refuses an installed part nobody saw', () => {
  assert.deepEqual(answerProblems(params, { visible: 'yes', installed: 'yes', image_id: 'a1', bbox: [1, 2, 300, 400], confidence: 0.7, quote: 'q' }), []);
  assert.deepEqual(answerProblems(params, { visible: 'cannot_tell', installed: 'cannot_tell', image_id: null, confidence: 0.2 }), []);
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', confidence: 0.5 }).includes('visible = yes needs image_id'));
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', image_id: 'zz', confidence: 0.5 }).includes('image_id must be one of candidate_image_ids'));
  assert.ok(answerProblems(params, { visible: 'no', installed: 'yes', confidence: 0.5 }).includes('installed = yes needs visible = yes'));
  assert.ok(answerProblems(params, { visible: 'no', installed: 'no', confidence: 2 }).length > 0);
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', image_id: 'a1', bbox: [5, 5, 1, 1], confidence: 0.5 }).length > 0);
});

// ---- the run, with a fake store and a fake reader (no network, no model) ---------------------------------------------------
const question = (id) => ({ id, priority: 40, params: { ...params, candidate_image_ids: ['a1', 'b2'] } });
const good = { text: '{"visible":"yes","installed":"yes","frame":"frame-2.jpg","confidence":0.9}', model: 'claude-sonnet-5-5', frames, list_cost_usd: 0.02,
  usage: { input_tokens: 10, output_tokens: 150, cache_read: 1000, cache_write: 20000 } };
const runWith = async (readings, { unfiled = false, handOut = readings.length } = {}) => {
  const calls = []; let n = 0;
  const db = { rpc: async (fn, body) => {
    calls.push([fn, body]);
    if (fn === 'claim_evidence_judgments') return n < handOut ? [question(`q${++n}`)] : [];
    if (fn === 'file_evidence_judgment_usage' && unfiled) throw new Error('no such function');
    return null;
  } };
  const read = async (_db, q) => { const r = readings[Number(q.id.slice(1)) - 1]; if (r instanceof Error) throw r; return r; };
  const s = await main([], {}, { db, read });
  return { s, calls, of: (fn) => calls.filter(([f]) => f === fn).map(([, b]) => b) };
};

test('every reading files what it used once: taken, refused, failed, or stopped by the plan', async () => {
  const shapeless = { ...good, text: '{"visible":"yes","installed":"yes","frame":"frame-9.jpg","confidence":0.9}' };
  const { s, of, calls } = await runWith([good, shapeless, Object.assign(new Error('claude exited 1'), { photos: 2 }), new Error('no candidate frame could be fetched'),
    Object.assign(new Error('usage limit: resets 3pm'), { stop: true, photos: 2 }), good]);
  assert.deepEqual(of('file_evidence_judgment_usage').map((u) => [u.p_id, u.p_outcome, u.p_photos, u.p_input_tokens, u.p_output_tokens, u.p_list_cost_usd]), [
    ['q1', 'done', 2, 21010, 150, 0.02], ['q2', 'failed', 2, 21010, 150, 0.02], ['q3', 'failed', 2, null, null, null], ['q5', 'plan_limit', 2, null, null, null]],
  'tokens nobody reported stay unknown, and a question no photo was sent for used nothing');
  assert.equal(new Set(of('file_evidence_judgment_usage').map((u) => u.p_claimed_by)).size, 1);
  assert.equal(of('file_evidence_judgment_usage')[0].p_claimed_by, of('claim_evidence_judgments')[0].p_claimed_by);
  assert.ok(calls.findIndex(([f]) => f === 'answer_evidence_judgment') < calls.findIndex(([f]) => f === 'file_evidence_judgment_usage'), 'the answer lands first');
  assert.deepEqual([s.claimed, s.answered, s.refused, s.errors], [5, 1, 1, 3]); assert.match(s.stopped, /usage limit/); assert.equal(s.usage_unfiled, undefined);
});

test('a usage row that does not land is reported and costs no answer', async () => {
  const { s } = await runWith([good, good], { unfiled: true });
  assert.deepEqual([s.answered, s.errors, s.usage_unfiled], [2, 0, 2]);
});

test('when the day\'s cap hands out nothing, the run ends', async () => {
  const { s, of } = await runWith([good, good, good], { handOut: 1 });
  assert.deepEqual([s.claimed, s.answered], [1, 1]); assert.equal(of('claim_evidence_judgments').length, 2);
});
