import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createRunner } from './runner.mjs';

const CAR = '11111111-1111-4111-8111-111111111111'; const CHAT = '22222222-2222-4222-8222-222222222222'; const SESSION = '33333333-3333-4333-8333-333333333333';
const soon = (ms = 0) => new Promise((r) => { setTimeout(r, ms); });

// The database's side of one chat, as agent_runner_beat and chat_tell keep it.
function world({ goesOn = false, continues = null, home = mkdtempSync(join(tmpdir(), 'runner-')), repo = mkdtempSync(join(tmpdir(), 'repo-')), earlier, door = 'nuke-app' } = {}) {
  let clock = Date.parse('2026-12-31T02:00:00Z'); let n = 0;
  const w = { home, repo, chat: { state: 'resting', goes_on: goesOn, stopped_at: null, doing: null, tokens: 0, turns: new Map() }, waiting: [], told: [], sessions: [], files: [], looked: [], refuse: 0, log: [] };
  w.pass = (ms) => { clock += ms; };
  w.says = (body, detail = null) => { n += 1; const m = { id: `m${n}`, seq: n, body, detail }; w.waiting.push(m); if (w.chat.state !== 'working') w.chat.state = 'new'; return m; };
  w.stop = () => { w.chat.goes_on = false; w.chat.stopped_at = new Date(clock).toISOString(); };
  const nuke = {
    beat: async () => ({ texts: [], chats: ['new', 'working'].includes(w.chat.state) || (w.chat.goes_on && w.chat.state === 'resting') || w.waiting.length
      ? [{ id: CHAT, external_id: SESSION, state: w.chat.state, goes_on: w.chat.goes_on, stopped_at: w.chat.stopped_at, continues, door, cars: door === 'marble' ? null : [CAR], waiting: w.waiting.map((m) => ({ ...m })) }] : [] }),
    abilities: async () => { if (!w.abilities) throw new Error('not there yet'); return w.abilities; },
    act: async (chat, x) => { assert.equal(chat, CHAT); w.acts = [...(w.acts ?? []), x]; return { id: x.id, state: w.abilities.find((y) => y.key === x.ability).rule === 'ask' ? 'asked' : 'done' }; },
    tell: async (b) => {
      if (w.refuse > 0) { w.refuse -= 1; throw new Error('the network is gone'); }
      w.told.push(structuredClone(b)); for (const t of b.p_turns) if (!w.chat.turns.has(t.id)) w.chat.turns.set(t.id, t);
      w.waiting = w.waiting.filter((m) => !(b.p_taken ?? []).includes(m.id)); w.chat.tokens += b.p_tokens;
      if (b.p_state) { w.chat.state = b.p_state !== 'working' && w.waiting.length ? 'new' : b.p_state; w.chat.doing = b.p_doing; }
    },
    keep: async (chat, turn, f) => { w.files.push(f.name); return `me/chats/${chat}/${f.name}`; }, car: async (id) => ({ id, year: 1977, make: 'Chevrolet', model: 'Blazer' }),
    known: async () => { if (!w.known) throw new Error('not there yet'); return w.known; },
    forCar: (car) => ({ photos: async (ids) => { assert.equal(car, CAR); w.looked.push(ids); if (!w.placed) throw new Error('no answer'); return w.placed; } }),
  };
  // A stand-in for the claude process: the test says what it does.
  const start = (o) => {
    const s = { argv: o.argv, folder: o.folder, on: o.on, heard: [], stopped: false, rested: false, say: (t) => { s.heard.push(t); return true; }, rest: () => { s.rested = true; o.on.end({ code: 0, err: '' }); },
      stop: () => { s.stopped = true; }, step: (body, id = `${body}-id`) => o.on.turns([{ id, kind: 'step', body }]), text: (body, id = `${body}-id`) => o.on.turns([{ id, kind: 'text', body }]),
      done: (d = {}) => o.on.done({ ok: true, limit: false, said: '', spoke: true, tokens: 10, queued: 0, ...d }), end: (e = {}) => o.on.end({ code: 0, err: '', ...e }) };
    w.sessions.push(s); return s;
  };
  const serve = async (o) => { w.tools = o.on ?? o; return { url: 'http://127.0.0.1:1/', token: 't', close: async () => {} }; };
  w.make = () => { w.runner = createRunner({ person: 'me', name: 'Mac', home, repo, nuke, earlier, start, serve, marble: serve, now: () => clock, log: (l) => w.log.push(l) }); return w.runner; };
  w.make();
  w.round = async () => { await w.runner.tick(); await soon(450); await w.runner.tick(); };  // the second one hands in what is still open
  w.bodies = () => [...w.chat.turns.values()].map((t) => `${t.kind}: ${t.body}`);
  w.last = () => w.sessions.at(-1);
  return w;
}

test('a message starts a session, counts as taken once the session is heard, and the answer comes back in order', async () => {
  const w = world(); w.says('Which boxes are full?'); await w.round();
  assert.equal(w.sessions.length, 1); assert.deepEqual(w.last().heard, ['Which boxes are full?']);
  assert.ok(w.last().argv.includes('--session-id') && !w.last().argv.includes('--resume'));
  assert.equal(w.waiting.length, 1, 'nothing came back yet, so the message still waits'); assert.equal(w.chat.state, 'working');
  w.last().step('Read pdm units'); await w.round();
  assert.equal(w.waiting.length, 0); assert.equal(w.chat.doing, 'Read pdm units');
  w.last().text('The cab box is full.'); w.last().done({ tokens: 40 }); await w.round();
  assert.deepEqual(w.bodies(), ['step: Read pdm units', 'text: The cab box is full.']);
  assert.equal(w.chat.state, 'resting'); assert.equal(w.chat.doing, null); assert.equal(w.chat.tokens, 40); assert.equal(w.sessions.length, 1);
});

test('a second message goes into the session that is at work, and one that comes at the very end is answered too', async () => {
  const w = world(); w.says('One'); await w.round(); w.last().step('Read nets'); w.says('Two'); await w.round();
  assert.equal(w.sessions.length, 1); assert.deepEqual(w.last().heard, ['One', 'Two']);
  w.says('Three'); await w.round(); w.last().text('Done with two.'); w.last().done({ queued: 1 }); await w.round();
  assert.equal(w.chat.state, 'working', 'it goes on with the third'); w.last().text('And three.'); w.last().done(); await w.round();
  assert.equal(w.chat.state, 'resting'); assert.equal(w.waiting.length, 0); assert.equal(w.sessions.length, 1);
});

test('a report that did not arrive is sent again and lands once', async () => {
  const w = world(); w.says('Go'); await w.round(); w.refuse = 2; w.last().text('Here.'); w.last().done({ tokens: 7 }); await w.round(); await w.round();
  assert.deepEqual(w.bodies(), ['text: Here.']); assert.equal(w.chat.tokens, 7); assert.equal(w.chat.state, 'resting'); assert.match(w.log.join('\n'), /not told yet/);
});

test('a session that breaks off is resumed with the words it may have missed, and stops after four falls with the reason', async () => {
  const w = world(); w.says('Sort the wires'); await w.round(); w.last().step('Read nets'); w.last().end({ code: 1, err: 'socket closed' }); await w.round();
  assert.equal(w.chat.state, 'working'); assert.equal(w.chat.doing, 'Starting again'); assert.equal(w.sessions.length, 1, 'not at once');
  w.pass(21_000); await w.round(); assert.equal(w.sessions.length, 2); assert.ok(w.last().argv.includes('--resume'));
  assert.match(w.last().heard[0], /broke off your work[\s\S]*Sort the wires/);
  for (let i = 0; i < 3; i += 1) { w.last().end({ code: 1, err: 'socket closed' }); await w.round(); w.pass(70_000); await w.round(); }
  assert.equal(w.sessions.length, 4); assert.equal(w.chat.state, 'resting'); assert.match(w.bodies().at(-1), /broke off 4 times and stopped: socket closed/);
  w.says('Try once more'); await w.round(); assert.equal(w.sessions.length, 5, 'the person can always ask again');
});

test('a session that cannot start says why, and the message does not come round for ever', async () => {
  const w = world(); w.says('Hello');
  for (let i = 0; i < 8; i += 1) { await w.round(); if (!w.sessions.at(-1).over) { w.sessions.at(-1).over = true; w.last().end({ code: -1, err: 'spawn claude ENOENT' }); } w.pass(70_000); }
  assert.equal(w.sessions.length, 4); assert.equal(w.waiting.length, 0); assert.match(w.bodies().at(-1), /ENOENT/); assert.equal(w.chat.state, 'resting');
});

test('after a restart of this program it takes up what it was on', async () => {
  const w = world(); w.says('Go'); await w.round(); w.last().step('Read nets'); await w.round();
  const closing = w.runner.close(); await soon(10); assert.ok(w.last().stopped); w.last().done({ ok: false }); w.last().end(); await closing;
  assert.equal(w.chat.state, 'working', 'still marked, so nothing is lost'); assert.ok(!w.bodies().some((b) => /Stopped|broke/.test(b)));
  w.make(); await w.round(); assert.equal(w.sessions.length, 2); assert.ok(w.last().argv.includes('--resume')); assert.match(w.last().heard[0], /go on where you were/);
});

test('stop ends what it is doing, says so, and does not start it again', async () => {
  const w = world({ goesOn: true }); w.says('Go'); await w.round(); w.last().step('Read nets'); w.stop(); await w.round();
  assert.ok(w.last().stopped); w.last().done({ ok: false }); w.last().end(); await w.round(); await w.round();
  assert.equal(w.bodies().at(-1), 'step: Stopped'); assert.equal(w.chat.state, 'resting'); assert.equal(w.sessions.length, 1);
  w.says('Now this'); await w.round(); assert.equal(w.sessions.length, 2); assert.deepEqual(w.last().heard, ['Now this']);
});

test('it keeps working between messages until nothing is left', async () => {
  const w = world({ goesOn: true }); w.says('Work on the harness'); await w.round(); w.last().step('Read nets'); w.last().text('Piece one.'); w.last().done(); await w.round();
  assert.match(w.last().heard.at(-1), /keep working while they are away/); assert.equal(w.sessions.length, 1, 'the same session'); assert.equal(w.chat.state, 'working');
  w.last().step('Read pins'); w.tools.nothingLeft(); w.last().text('Piece two. That is all.'); w.last().done(); await w.round(); const said = w.last().heard.length; await w.round();
  assert.equal(w.last().heard.length, said); assert.equal(w.chat.state, 'resting');
  w.says('And the lights?'); await w.round(); w.last().step('Read nets'); w.last().done(); await w.round(); assert.match(w.last().heard.at(-1), /keep working/, 'a new message opens it again');
});

test('without keep working it rests after the answer', async () => {
  const w = world(); w.says('Hi'); await w.round(); w.last().text('Hello.'); w.last().done(); await w.round(); await w.round(); assert.equal(w.last().heard.length, 1);
});

test('two rounds on its own without a step count as nothing left', async () => {
  const w = world({ goesOn: true }); w.says('Go'); await w.round(); w.last().step('Read nets'); w.last().done(); await w.round();
  for (let i = 0; i < 4; i += 1) { if (w.chat.state === 'working') { w.last().text(`Nothing ${i}`); w.last().done(); } await w.round(); }
  assert.equal(w.last().heard.filter((t) => /keep working/.test(t)).length, 2); assert.equal(w.chat.state, 'resting');
});

test('a question waits for its answer, and the answer names the question', async () => {
  const w = world({ goesOn: true }); w.says('Go'); await w.round(); w.tools.ask({ question: 'M6 or M8 at the heads?', choices: ['M6', 'M8'], why: 'the ring size' }); w.last().step('Read pins'); w.last().text('Asked.'); w.last().done(); await w.round();
  assert.equal(w.chat.state, 'working', 'it goes on with the rest'); w.tools.nothingLeft(); w.last().text('Waiting.'); w.last().done(); await w.round();
  assert.equal(w.chat.state, 'waiting'); const q = [...w.chat.turns.values()].find((t) => t.kind === 'question'); assert.deepEqual(q.detail, { choices: ['M6', 'M8'], why: 'the ring size' });
  w.says('M8', { answers: q.id }); await w.round(); assert.match(w.last().heard.at(-1), /^\(Their answer to your question "M6 or M8 at the heads\?"\)\n\nM8$/);
  w.last().text('Good.'); w.last().done(); await w.round(); assert.notEqual(w.chat.state, 'waiting');
});

test('photos put to the person go out with the question, and the session hears which of them are on the car now', async () => {
  const [a, b, c] = ['a', 'b', 'c'].map((x) => `${x.repeat(8)}-0000-4000-8000-000000000000`); const w = world(); w.says('Go'); await w.round();
  w.tools.ask({ question: 'Are these the truck\'s?', choices: [], why: 'the same firewall', photos: [{ id: a, taken_at: '2026-10-15' }, { id: b, taken_at: null }, { id: c, taken_at: null }] }); w.last().text('Asked.'); w.last().done(); await w.round();
  const q = [...w.chat.turns.values()].find((t) => t.kind === 'question'); assert.deepEqual(q.detail, { choices: [], why: 'the same firewall', photos: [{ id: a, taken_at: '2026-10-15' }, { id: b, taken_at: null }, { id: c, taken_at: null }], car: CAR });
  w.placed = [{ id: b, vehicle_id: CAR }, { id: a, vehicle_id: null }]; w.says('1 of the 3 is.', { answers: q.id }); await w.round();
  assert.deepEqual(w.looked, [[a, b, c]]); assert.match(w.last().heard.at(-1), new RegExp(`Are these the truck's\\?"\\)\n\n\\(Of its photos, on this car now: ${b}\\. Not on it: ${a}, ${c}\\.\\)\n\n1 of the 3 is\\.$`));
  // Nuke does not say where they are: the person's words go through all the same, and nothing is claimed
  w.tools.ask({ question: 'And this?', choices: [], why: null, photos: [{ id: a, taken_at: null }] }); w.last().text('Asked.'); w.last().done(); await w.round(); w.placed = null;
  w.says('No', { answers: [...w.chat.turns.values()].filter((t) => t.kind === 'question').at(-1).id }); await w.round(); assert.match(w.last().heard.at(-1), /^\(Their answer to your question "And this\?"\)\n\nNo$/);
});

test('work on its own stops at the plan\'s brakes, a question from the person does not', async () => {
  const w = world({ goesOn: true }); w.says('Go'); await w.round(); const at = (used) => w.last().on.plan({ used, resetsAt: '2027-01-03T03:00:00.000Z', kind: 'seven_day', allowed: true });
  at(0.57); w.last().step('Read nets'); w.last().done(); await w.round(); assert.equal(w.chat.state, 'working');
  at(0.62); w.last().step('Read pins'); w.last().done(); await w.round(); assert.equal(w.chat.state, 'working');
  at(0.68); await w.round(); assert.ok(w.last().stopped, 'over a tenth: it ends the round it is in'); w.last().done({ ok: false }); w.last().end(); await w.round();
  assert.equal(w.chat.state, 'resting'); assert.match(w.chat.doing, /^Paused: 11% of your Claude plan went by since you last wrote/); assert.ok(!w.bodies().some((b) => /Stopped/.test(b)));
  w.says('Go on'); await w.round(); assert.equal(w.sessions.length, 2); at(0.85); w.last().step('Read nets'); await w.round(); assert.ok(!w.last().stopped, 'the person asked for this one');
  w.last().done(); await w.round(); assert.match(w.chat.doing, /^Paused: 85% of your Claude plan is used/);
  w.pass(4 * 86_400_000); await w.round(); assert.equal(w.chat.state, 'working', 'the plan has started over');
});

test('a spent plan holds the work and goes on when the plan starts over', async () => {
  const w = world(); w.says('Go'); await w.round(); w.last().on.plan({ used: 1, resetsAt: '2026-12-31T05:00:00.000Z', kind: 'five_hour', allowed: false });
  w.last().done({ ok: false, limit: true, said: "You've hit your session limit" }); await w.round();
  assert.equal(w.chat.state, 'working'); assert.match(w.chat.doing, /^Waiting for your Claude plan, which starts over on December 31, 2026|^Waiting for your Claude plan, which starts over on December 30, 2026/);
  await w.round(); assert.equal(w.last().heard.length, 1); w.pass(3 * 3_600_000 + 61_000); await w.round(); assert.match(w.last().heard.at(-1), /go on where you were[\s\S]*Go$/);
});

test('a session gets the car\'s notes and papers, and the earlier chat it goes on from', async () => {
  const home = mkdtempSync(join(tmpdir(), 'runner-')); const repo = mkdtempSync(join(tmpdir(), 'repo-')); const given = join(home, 'cars', CAR); mkdirSync(join(given, 'reference'), { recursive: true });
  writeFileSync(join(given, 'notes.md'), 'Tefzel only.'); writeFileSync(join(given, 'reference', 'truck.md'), 'x'); writeFileSync(join(given, 'papers.json'), '["docs/state.md","docs/gone.md"]');
  mkdirSync(join(repo, 'docs')); writeFileSync(join(repo, 'docs', 'state.md'), 'state');
  const w = world({ home, repo, continues: { door: 'claude-code', external_id: 'x', title: 'Harness, June' }, earlier: async () => [{ who: 'person', said_at: '2026-06-10', body: 'the k5 harness' }] });
  w.says('Go on with this'); await w.round(); const work = w.last().folder;
  assert.equal(readFileSync(join(work, 'reference', 'truck.md'), 'utf8'), 'x'); assert.equal(readFileSync(join(work, 'reference', 'docs', 'state.md'), 'utf8'), 'state'); assert.ok(existsSync(join(work, 'proposals')));
  assert.match(readFileSync(join(work, 'reference', 'earlier-chat.md'), 'utf8'), /the k5 harness/); assert.match(w.last().heard[0], /"Harness, June"[\s\S]*reference\/earlier-chat\.md[\s\S]*Go on with this$/);
  const brief = w.last().argv[w.last().argv.indexOf('--append-system-prompt') + 1]; assert.match(brief, /1977 Chevrolet Blazer/); assert.match(brief, /Tefzel only\.$/); assert.match(w.log.join('\n'), /gone\.md is not in the repository copy/);
});

test('a file it shows is kept and named, and a session at rest is let go', async () => {
  const w = world(); w.says('Show me'); await w.round(); await w.tools.file({ name: 'loads.pdf', title: 'Loads by box', type: 'application/pdf', size: 3, bytes: Buffer.from('pdf') }); w.last().text('There.'); w.last().done(); await w.round();
  const f = [...w.chat.turns.values()].find((t) => t.kind === 'file'); assert.equal(f.body, 'Loads by box'); assert.deepEqual(f.detail, { path: `me/chats/${CHAT}/loads.pdf`, name: 'loads.pdf', type: 'application/pdf', size: 3 });
  w.pass(6 * 60_000); await w.runner.tick(); assert.ok(w.last().rested); assert.ok(!w.runner.busy()); await w.runner.tick(); assert.equal(w.runner.chats.size, 0);
});

test('a question to the marble is answered without a car, and its session gets no web, files or shell', async () => {
  const w = world({ door: 'marble' }); w.says('show me the broncos', { screen: { page: '/' } }); await w.round();
  const { argv, heard } = w.last(); assert.match(heard[0], /On their screen: \{"page":"\/"\}.*show me the broncos/s);
  assert.equal(argv[argv.indexOf('--tools') + 1], ''); assert.deepEqual(JSON.parse(argv[argv.indexOf('--settings') + 1]).permissions.allow, ['mcp__car']);
  w.tools.show({ family: 'bronco' }); w.last().text('Broncos for sale are in your feed.'); w.last().done(); await w.round();
  assert.deepEqual(w.bodies(), ['step: Changed the feed', 'text: Broncos for sale are in your feed.']); assert.equal(w.chat.state, 'resting');
  assert.deepEqual([...w.chat.turns.values()][0].detail, { filter: { family: 'bronco' } });
});

test('the marble acts under the person\'s rules, and only on a screen that can', async () => {
  const w = world({ door: 'marble' }); w.abilities = [{ key: 'show_cars', kind: 'show', label: 'Show cars', tells: 'x', rule: 'do' }, { key: 'email', kind: 'outward', label: 'Send an email', tells: 'x', rule: 'ask' }];
  w.says('show me the broncos', { screen: { page: '/' } }); await w.round(); const say = { ability: 'show_cars', car: null, args: { words: 'bronco' } };
  assert.match((await w.tools.act(say)).why, /cannot/); assert.equal(w.acts, undefined, 'a page that cannot show it has no act');
  w.says('and now', { screen: { place: 'market', can: ['show_cars'] } }); await w.round();
  assert.deepEqual(await w.tools.act(say), { state: 'done' }); assert.deepEqual(await w.tools.act({ ability: 'email', car: null, args: { subject: 's', body: 'b' } }), { state: 'asked' });
  assert.match((await w.tools.act({ ability: 'buy', args: {} })).why, /no such/); await w.round();
  const turns = [...w.chat.turns.values()]; assert.deepEqual(turns.map((x) => x.body), ['Show cars', 'Asks you first: Send an email']);
  assert.equal(turns[0].id, w.acts[0].id); assert.equal(turns[1].detail.act.state, 'asked');
});

test('a chat about a car starts with what Nuke holds on its ad, and without it when that cannot be read', async () => {
  const told = (w) => w.last().argv[w.last().argv.indexOf('--append-system-prompt') + 1];
  const w = world(); w.known = { says: [{ key: 'ask', says: 'Asking $13,000. 4 of 13 like it ask this much or less; the middle ask is $39,500.' }], url: 'https://x.test/ad' }; w.says('Is it legit?'); await w.round();
  assert.match(told(w), /- Asking \$13,000\. 4 of 13/); assert.match(told(w), /The ad: https:\/\/x\.test\/ad/);
  const u = world(); u.says('Is it legit?'); await u.round(); assert.doesNotMatch(told(u), /from orb_car_read/); assert.match(u.log.join('\n'), /nothing known of the ad: not there yet/);
});
