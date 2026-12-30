import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildTask, closedAnswer, questionParts, answerProblems, BLIND_FIELDS } from './answer-receipt-parts.mjs';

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

test('answerProblems mirrors the store and refuses an installed part nobody saw', () => {
  assert.deepEqual(answerProblems(params, { visible: 'yes', installed: 'yes', image_id: 'a1', bbox: [1, 2, 300, 400], confidence: 0.7, quote: 'q' }), []);
  assert.deepEqual(answerProblems(params, { visible: 'cannot_tell', installed: 'cannot_tell', image_id: null, confidence: 0.2 }), []);
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', confidence: 0.5 }).includes('visible = yes needs image_id'));
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', image_id: 'zz', confidence: 0.5 }).includes('image_id must be one of candidate_image_ids'));
  assert.ok(answerProblems(params, { visible: 'no', installed: 'yes', confidence: 0.5 }).includes('installed = yes needs visible = yes'));
  assert.ok(answerProblems(params, { visible: 'no', installed: 'no', confidence: 2 }).length > 0);
  assert.ok(answerProblems(params, { visible: 'yes', installed: 'no', image_id: 'a1', bbox: [5, 5, 1, 1], confidence: 0.5 }).length > 0);
});
