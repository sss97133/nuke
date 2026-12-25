import test from 'node:test';
import assert from 'node:assert/strict';
import { askUntilComplete } from './pair-answers.mjs';

const pairs = [{ pair_id: 'a' }, { pair_id: 'b' }];
const whole = (id, decision = 'MERGE') => ({ pair_id: id, decision, confidence: 0.95, reasoning: 'same mileage and photos' });
const { decision, ...noDecision } = whole('b');
async function run(...replies) {
  const asked = [], tally = {};
  const answers = await askUntilComplete(pairs, 'pair_id', async (p) => {
    asked.push(p.map((x) => x.pair_id));
    const r = replies.shift();
    if (r instanceof Error) throw r;
    return r;
  }, (k, n = 1) => { tally[k] = (tally[k] ?? 0) + n; });
  return { asked, tally, answers };
}

test('complete answers are asked for once', async () => {
  const r = await run({ model: 'm1', answers: [whole('a'), whole('b', 'SKIP')] });
  assert.deepEqual(r.asked, [['a', 'b']]);
  assert.deepEqual(r.answers.map((a) => [a.pair_id, a.decision, a.reader]), [['a', 'MERGE', 'm1'], ['b', 'SKIP', 'm1']]);
});
test('only the pair with no decision is asked again, under the model that answered', async () => {
  const r = await run({ model: 'm1', answers: [whole('a'), noDecision] }, { model: 'm2', answers: [whole('b', 'SKIP')] });
  assert.deepEqual(r.asked, [['a', 'b'], ['b']]);
  assert.deepEqual(r.answers.map((a) => [a.pair_id, a.decision, a.reader]), [['a', 'MERGE', 'm1'], ['b', 'SKIP', 'm2']]);
  assert.deepEqual(r.tally, { 'incomplete answers': 1 });
});
test('a second incomplete answer stays unanswered', async () => {
  const r = await run({ model: 'm1', answers: [whole('a'), noDecision] }, { model: 'm1', answers: [noDecision] });
  assert.deepEqual(r.answers.map((a) => a.pair_id), ['a']);
  assert.equal(r.asked.length, 2);
});
test('a failed second ask keeps the first answers', async () => {
  const r = await run({ model: 'm1', answers: [whole('a'), noDecision] }, new Error('usage limit'));
  assert.deepEqual(r.answers.map((a) => a.pair_id), ['a']);
  assert.equal(r.tally['second ask failed'], 1);
});
test('a missing, null, text or out-of-range confidence is incomplete, and zero is not', async () => {
  for (const confidence of [undefined, null, '0.9', 1.2]) {
    const r = await run({ model: 'm', answers: [whole('a'), { ...whole('b'), confidence }] }, { model: 'm', answers: [] });
    assert.deepEqual(r.answers.map((a) => a.pair_id), ['a']);
  }
  assert.equal((await run({ model: 'm', answers: [{ ...whole('a'), confidence: 0 }] })).answers.length, 1);
});
