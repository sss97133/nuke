import assert from 'node:assert/strict';
import { test } from 'node:test';
import { call, say } from './changes.mjs';

const CHAT = '11111111-1111-4111-8111-111111111111'; const CAR = '22222222-2222-4222-8222-222222222222'; const read = () => '[{"table":"harness_endpoints"}]';

test('each word calls its own function, and only rehearse asks for a rehearsal', () => {
  assert.deepEqual(call(['land', CHAT, CAR, 'x.json'], read), ['chat_changes_land', { p_chat: CHAT, p_vehicle: CAR, p_lines: [{ table: 'harness_endpoints' }] }]);
  assert.deepEqual(call(['rehearse', CHAT, CAR]), ['chat_changes_enter', { p_chat: CHAT, p_vehicle: CAR, p_rehearse: true }]);
  assert.deepEqual(call(['enter', CHAT, CAR]), ['chat_changes_enter', { p_chat: CHAT, p_vehicle: CAR, p_rehearse: false }]);
  assert.deepEqual(call(['take-back', CHAT, CAR]), ['chat_changes_take_back', { p_chat: CHAT, p_vehicle: CAR, p_rehearse: false }]);
});

test('a wrong word, a missing id and a file in the wrong place are refused before anything is asked', () => {
  assert.throws(() => call(['toString', CHAT, CAR]), /land, rehearse, enter, take-back/); assert.throws(() => call([]), /first word/);
  assert.throws(() => call(['enter', CHAT, 'the blazer']), /id of the car/); assert.throws(() => call(['land', CHAT, CAR], read), /needs the file/);
  assert.throws(() => call(['enter', CHAT, CAR, 'x.json'], read), /takes no file/);
});

test('it says what stands in the way, and that nothing was changed', () => {
  const [lines, ok] = say('enter', { entered: false, in_the_way: 3, ms: 3940, stands_in_the_way: [{ line: 'a1', why: 'the record says 18' }, 'wires on no live plug: 0 -> 1'] });
  assert.equal(ok, false); assert.equal(lines[0], 'nothing was changed (3.9 s), 3 in the way');
  assert.deepEqual(lines.slice(1), ['  in the way: the record says 18 (line a1)', '  in the way: wires on no live plug: 0 -> 1', '  and 1 more']);
});

test('a clean rehearsal is a yes, an entering that did not enter is not', () => {
  const r = { entered: false, in_the_way: 0, ms: 4060, stands_in_the_way: [], rows: { harness_endpoints: { set: 76, add: 49 } },
    before: { board: { 'nets with protection': [39, 327], 'wires cut': [0, 417] } }, after: { board: { 'nets with protection': [54, 219], 'wires cut': [0, 417], 'wires marked': [2, 3] } } };
  const [lines, ok] = say('rehearse', r);
  assert.equal(ok, true); assert.deepEqual(lines, ['nothing was changed (4.1 s), 0 in the way', '  harness_endpoints: 76 set, 49 add', '  nets with protection: 39 of 327 -> 54 of 219', '  wires marked: not counted -> 2 of 3']);
  assert.equal(say('enter', r)[1], false); assert.equal(say('enter', { ...r, entered: true })[0][0], 'entered (4.1 s), 0 in the way');
  assert.equal(say('take-back', { ...r, taken_back: true })[0][0], 'taken back (4.1 s), 0 in the way'); assert.equal(say('take-back', { ...r, taken_back: false })[1], false);
});
