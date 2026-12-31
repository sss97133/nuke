import assert from 'node:assert/strict';
import { appendFileSync, mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { carsOf, chatsHere, namesOf } from './chats-here.mjs';

const id = (n) => `${String(n).repeat(8)}-1111-4111-8111-111111111111`; const BLAZER = id(1); const FIREBIRD = id(2); const OTHERS = id(3); const NOCAR = id(9);
const MINE = [{ id: BLAZER, year: 1977, make: 'Chevrolet', model: 'Blazer', vin: 'CKR187F127263' }, { id: FIREBIRD, year: 1973, make: 'Pontiac', model: 'Firebird', vin: null }, { id: id(4), year: 1973, make: 'Volkswagen', model: 'Thing', vin: null }];
const MORE = { [BLAZER]: { names: ['blazer'], not: ['(?:19)?73\\s+blazer'] } };
let clock = 0; const at = () => new Date(Date.UTC(2026, 11, 1, 0, 0, clock++)).toISOString();
const typed = (text, more = {}) => ({ type: 'user', uuid: `u${clock}`, timestamp: at(), entrypoint: 'cli', message: { content: text }, ...more });
const says = (text) => ({ type: 'assistant', uuid: `a${clock}`, timestamp: at(), message: { content: [{ type: 'text', text }] } });
const calls = (...ids) => ({ type: 'assistant', uuid: `c${clock}`, timestamp: at(), message: { content: [{ type: 'tool_use', id: 't', name: 'Bash', input: { command: `q.sh "select 1 where id in ('${ids.join("','")}')"` } }] } });
const lines = (...l) => l.map((x) => `${JSON.stringify(x)}\n`).join('');

// A computer with these chats on it: { name: [lines] }, helpers' files as 'chat/helper'.
function computer(chats) {
  const root = mkdtempSync(join(tmpdir(), 'chats-here-')); const p = join(root, '.claude', 'projects', '-Users-x'); const store = join(root, 'store'); mkdirSync(store, { recursive: true }); mkdirSync(p, { recursive: true });
  for (const [name, l] of Object.entries(chats)) { const [chat, helper] = name.split('/'); if (helper) mkdirSync(join(p, chat, 'subagents'), { recursive: true }); writeFileSync(helper ? join(p, chat, 'subagents', `${helper}.jsonl`) : join(p, `${chat}.jsonl`), lines(...l)); }
  return { root, store, here: chatsHere({ root, store }), file: (c) => join(p, `${c}.jsonl`) };
}
const about = (rows, chat) => Object.fromEntries((rows.find((r) => r.external_id === chat)?.cars ?? []).map((c) => [c.id, [c.basis, c.about]]));
const known = { whichAreCars: async (ids) => ids.filter((x) => x === OTHERS) };

test('a chat is about a car the person named, and a name that means another car does not count', async () => {
  const c = computer({ a: [typed('how far is the blazer harness'), says('Half.')], b: [typed('that 1973 blazer on bat')], c: [typed("look at my '73 firebird")], d: [typed('fix this thing')], e: [typed('the 73 thing needs a floor')] });
  const { rows } = await c.here.changed(namesOf(MINE, MORE), known);
  assert.deepEqual(about(rows, 'a'), { [BLAZER]: ['named', true] }); assert.deepEqual(about(rows, 'b'), {}); assert.deepEqual(about(rows, 'c'), { [FIREBIRD]: ['named', true] }); assert.deepEqual(about(rows, 'd'), {}); assert.deepEqual(about(rows, 'e'), { [id(4)]: ['named', true] });
  assert.deepEqual([rows.find((r) => r.external_id === 'a').turns, rows.find((r) => r.external_id === 'a').said, rows.find((r) => r.external_id === 'a').title], [2, 1, 'how far is the blazer harness']);
});

test('a chat that called for the car is about it when most of its calls for cars were for that one', async () => {
  const c = computer({ most: [typed('go'), calls(BLAZER), calls(BLAZER), calls(FIREBIRD)], fewer: [typed('go'), calls(BLAZER), calls(FIREBIRD), calls(FIREBIRD)], strangers: [typed('go'), calls(BLAZER), calls(OTHERS), calls(OTHERS)], notCars: [typed('go'), calls(BLAZER), calls(NOCAR), calls(NOCAR), calls(NOCAR)], together: [typed('go'), calls(BLAZER, FIREBIRD)] });
  const { rows } = await c.here.changed(namesOf(MINE, MORE), known);
  assert.deepEqual(about(rows, 'most'), { [BLAZER]: ['read', true], [FIREBIRD]: ['read', false] }); assert.equal(about(rows, 'fewer')[BLAZER][1], false); assert.equal(about(rows, 'fewer')[FIREBIRD][1], true);
  assert.equal(about(rows, 'strangers')[BLAZER][1], false); assert.equal(about(rows, 'notCars')[BLAZER][1], true); assert.equal(about(rows, 'together')[BLAZER][1], false);
});

test('briefs, pasted blocks, programs and other sessions are not the words of the person; a helper adds its calls and not its messages', async () => {
  const c = computer({ a: [typed('## Task\nWork on the blazer in `x.mjs`'), typed('<pasted_content id="1">my blazer</pasted_content> what is this'), typed('Another Claude session sent the blazer'), typed('the blazer', { origin: { kind: 'peer' } }), says('ok')], 'b/h1': [typed('the blazer', { isSidechain: true }), says('helper'), calls(BLAZER)], b: [typed('go'), says('done')] });
  const { rows } = await c.here.changed(namesOf(MINE, MORE), known);
  assert.equal(rows.find((r) => r.external_id === 'a'), undefined); assert.deepEqual(about(rows, 'b'), { [BLAZER]: ['read', true] }); assert.equal(rows.find((r) => r.external_id === 'b').turns, 2);
});

test('a hand-checked list stands over the count', () => {
  const k = { first: 'f', last: 'l', calls: 0, others: {}, cars: { [BLAZER]: { named: 1, calls: 0, alone: 0, timing: 0 } } };
  assert.equal(carsOf(k)[0].about, true); assert.deepEqual([carsOf(k, () => true, { [BLAZER]: { basis: 'wrote', about: false } })[0]].map((c) => [c.basis, c.about]), [['wrote', false]]);
  assert.equal(carsOf({ ...k, cars: { [BLAZER]: { named: 0, calls: 10, alone: 10, timing: 8 } }, calls: 10 })[0].about, false);  // timing its page
});

test('a chat that reaches Nuke another way is left alone', async () => {
  const c = computer({ a: [typed('the blazer')], b: [typed('the blazer too')] }); const { rows } = await c.here.changed(namesOf(MINE, MORE), { ...known, checked: { a: false } }); assert.deepEqual(rows.map((r) => r.external_id), ['b']);
});

test('only what was added is read, what did not land comes again, and another name reads everything again', async () => {
  const c = computer({ a: [typed('the blazer')] }); const cars = namesOf(MINE, MORE); const first = await c.here.changed(cars, known); assert.equal(first.rows.length, 1);
  assert.equal((await c.here.changed(cars, known)).rows.length, 1);  // it was not kept
  (await c.here.changed(cars, known)).keep(); assert.equal((await c.here.changed(cars, known)).rows.length, 0);
  appendFileSync(c.file('a'), `${lines(says('Yes.'))}{"type":"assistant","message":{"content":[{"type":"text","te`); let next = await c.here.changed(cars, known); assert.equal(next.rows[0].turns, 2); next.keep();
  appendFileSync(c.file('a'), `xt":"half a line"}]}}\n`); next = await c.here.changed(cars, known); assert.equal(next.rows[0].turns, 3); assert.equal(next.rows[0].said, 1); next.keep();
  assert.equal((await c.here.changed(namesOf(MINE, { [BLAZER]: { names: ['blazer', 'k5'] } }), known)).rows[0].turns, 3);
});

test('the text of a chat: both sides in order, without steps, repeats, keys and number shapes', async () => {
  const long = 'the starter cable is too thin'; const c = computer({ a: [typed(long), calls(BLAZER), says('PGPASSWORD=hunter2hunter2 and 123-45-6789'), { ...typed(long), uuid: 'again' }, typed('yes'), says('Good.'), typed('yes')], 'a/h': [says('helper words')] });
  const t = await c.here.text({ door: 'claude-code', external_id: 'a' });
  assert.deepEqual(t.map((x) => `${x.who}: ${x.body}`), [`person: ${long}`, 'agent: PGPASSWORD=[key removed] and [number removed]', 'person: yes', 'agent: Good.', 'person: yes']); assert.equal(new Set(t.map((x) => x.id)).size, 5);
  assert.deepEqual((await c.here.text({ door: 'claude-code', external_id: 'a' })).map((x) => x.id), t.map((x) => x.id)); assert.deepEqual(await c.here.text({ door: 'claude-code', external_id: 'none' }), []);
});

test('a chat with ChatGPT: its own words, its calls, and nothing when a program ran it', async () => {
  const root = mkdtempSync(join(tmpdir(), 'chats-codex-')); const day = join(root, '.codex', 'sessions', '2026', '12', '01'); mkdirSync(day, { recursive: true }); mkdirSync(join(root, 'store')); const chat = '01a2b7ee-95d8-7701-904c-dad79e161b64'; const program = '01a2b7ee-95d8-7701-904c-dad79e161b65';
  const ev = (type, message) => ({ timestamp: at(), type: 'event_msg', payload: { type, message } }); const meta = (originator) => ({ timestamp: at(), type: 'session_meta', payload: { originator, source: originator === 'codex_exec' ? 'exec' : 'cli' } });
  writeFileSync(join(day, `rollout-2026-12-01T00-00-00-${chat}.jsonl`), lines(meta('codex-tui'), ev('user_message', 'plan the blazer'), { timestamp: at(), type: 'response_item', payload: { type: 'function_call', arguments: `{"q":"${BLAZER}"}` } }, ev('agent_message', 'Planned.')));
  writeFileSync(join(day, `rollout-2026-12-01T00-00-00-${program}.jsonl`), lines(meta('codex_exec'), ev('user_message', 'plan the blazer')));
  const here = chatsHere({ root, store: join(root, 'store') }); const { rows } = await here.changed(namesOf(MINE, MORE), known);
  assert.deepEqual(rows.map((r) => [r.door, r.external_id, r.turns, r.said, r.cars[0].basis, r.cars[0].about]), [['codex', chat, 2, 1, 'read', true]]); assert.deepEqual((await here.text({ door: 'codex', external_id: chat })).map((t) => t.body), ['plan the blazer', 'Planned.']);
});
