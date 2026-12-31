// node --test scripts/daily-receipt/synthesize-day.test.mjs   (offline: the database, the visitor's reader and the model are stand-ins)
import test from 'node:test';
import assert from 'node:assert/strict';
import { MODEL, SAYS_STATE, main, noteOf, question, synthesizeDay, systemPrompt, wordsFrom } from './synthesize-day.mjs';

const CAR = '00000000-0000-0000-0000-00000000000a';
const note = (labels, extra = {}) => ({ scene_type: 'body_exterior', build_phase_guess: 'metalwork', state_observations: { completeness: 'partial', paint_state: 'primer', rust_severity: 'perforation', damage_callouts: ['hole'] },
  components_seen: labels.map((label) => ({ label, bbox: [1, 2, 3, 4] })), narrative_one_line: 'Rusted roof rail at the shop', agent_notes: 'x', presence: { person: true, place_hint: 'a shop' }, text_regions: ['PLATE 123'], ...extra });
const PHOTOS = [{ id: 'p1', taken_at: '2021-08-21T00:10:00Z', note: note(['cab roof rail with rust', 'door glass']) }, { id: 'p2', taken_at: '2021-08-21T01:40:30Z', note: note(['BLAZER fender emblem', 'new inner panel', 'tan seat']) }];
const FACTS = { places: [{ place_key: 'exterior.rocker', place: 'Rocker Panel', side: 'passenger', in_these_photos: [{ state_key: 'exterior.metal.perforation', state: 'Rust-Through/Perforation', photos: 1 }], same_day_in_other_photos: [], before: [], new_part_since: null }],
  readings: [{ image_id: 'p1', place_key: 'exterior.rocker', side: 'passenger', state_key: 'exterior.metal.perforation', state: 'Rust-Through/Perforation' }] };
const DAY = { session_id: 's1', vehicle_id: CAR, session_date: '2021-08-21', days: ['2021-08-20', '2021-08-21'], facts: FACTS, facts_key: 'k1', refused: null };
const answer = (o) => JSON.stringify({ type: 'result', is_error: false, result: typeof o === 'string' ? o : JSON.stringify(o), usage: { input_tokens: 5, output_tokens: 3 }, modelUsage: { [MODEL]: {} } });
const GOOD = { title: 'Rust-through in the passenger-side rocker panel.', work_description: 'The passenger-side rocker panel\n is rusted through.', work_type: 'inspection' };

// one run: what the database and the model were asked, and what each answered in turn
async function run(argv, { days = [DAY], landed = [{ status: 'landed', by: 'model' }], answers = [answer(GOOD)], at = Date.parse('2026-12-31T17:20:00Z'), step = 0, photos = PHOTOS } = {}) {
  const calls = { rpc: [], db: [], visitor: [], asked: [], models: [] }; let clock = at;
  const db = { req: async (p) => { calls.db.push(p); return [{ year: 1977, make: 'Chevrolet', model: 'Blazer' }]; },
    rpc: async (fn, body) => { calls.rpc.push([fn, body]); if (fn === 'work_session_words_due') return days; assert.equal(fn, 'work_session_words_land'); return landed.length > 1 ? landed.shift() : landed[0]; } };
  const visitor = { req: async (p) => { calls.visitor.push(p); return photos; } };
  const ask = async (q) => { calls.asked.push(JSON.parse(q.parts[0].text)); calls.models.push(q.model); clock += step; const a = answers.length > 1 ? answers.shift() : answers[0]; if (a instanceof Error) throw a; return a; };
  const s = await main(argv, {}, { db, visitor, ask, now: () => clock });
  return { s, ...calls, lands: calls.rpc.filter(([fn]) => fn === 'work_session_words_land').map(([, b]) => b) };
}

test('a note gives the setting: no word of damage, work or newness, and nothing a visitor may not read', () => {
  assert.deepEqual(noteOf(PHOTOS[1], 1, Date.parse(PHOTOS[0].taken_at)), { n: 2, min: 91, scene: 'body_exterior', phase: 'metalwork', state: 'partly apart', in_view: ['BLAZER fender emblem', 'tan seat'] });
  assert.equal(noteOf({ ...PHOTOS[1], note: note([], { state_observations: { completeness: 'stripped' } }) }, 1, 0).state, 'partly apart', 'one view never says that the whole is stripped');
  assert.equal('state' in noteOf({ ...PHOTOS[1], note: note([], { state_observations: { completeness: 'unknown' } }) }, 1, 0), false);
  for (const l of ['cab roof / drip rail with rust', 'new LMC repro bedside panel', 'original rusty cargo floor pan', 'MIG weld seam', 'cut-out section of floor', 'repaired sill', 'missing trim', 'holes in panel', 'removed door', 'carpet pad pulled back']) assert.ok(SAYS_STATE.test(l), l);
  for (const l of ['plaid seat', 'woodgrain dash bezel', 'battery', 'engine wiring harness', 'red steering wheel']) assert.ok(!SAYS_STATE.test(l), l);
  const asked = JSON.stringify(question({ vehicle: '1977 Blazer', days: DAY.days, facts: FACTS, photos: PHOTOS }));
  for (const word of ['roof rail', 'shop', 'PLATE', 'primer', 'p1', 'bbox', '00:10']) assert.ok(!asked.includes(word), `${word} never reaches the model`);
});

test('a photograph a row was read from is told by the row, never by its note', () => {
  const [first, second] = JSON.parse(question({ facts: FACTS, photos: PHOTOS })).NOTES;
  assert.deepEqual(first, { n: 1, min: 0, scene: 'body_exterior', read_as: ['Rocker Panel, passenger: Rust-Through/Perforation'] });
  assert.equal(second.read_as, undefined);
  assert.deepEqual(JSON.parse(question({ facts: null, photos: [], refused: 'why' })), { REFUSED: 'why' });
});

test('the words: one line each, a known kind of work or none, the reading they came from', () => {
  const w = wordsFrom({ ...GOOD, work_type: 'made up', work_items: [{ task: 'x' }] }, 2, 'm', 'now');
  assert.deepEqual(w, { title: 'Rust-through in the passenger-side rocker panel', work_description: 'The passenger-side rocker panel is rusted through.', work_type: null,
    synthesis: { schema_version: 'day-synth-2', prompt_version: 'day-words-2026-12-31', synthesis_model: 'm', synthesized_at: 'now', frame_count: 2 } });
  assert.deepEqual([wordsFrom({}, 0, 'm').title, wordsFrom(null, 0, 'm').work_description], [null, null], 'no words: the database refuses them');
  assert.match(systemPrompt(), /PLACES alone[\s\S]*"work_description": "string"/, 'the instructions and the shape of the answer');
});

test('a due day is read signed out, asked once, and landed for the facts it was written with', async () => {
  const r = await run(['--due', '2']);
  assert.deepEqual(r.rpc[0], ['work_session_words_due', { p_vehicle_id: null, p_turn: null, p_limit: 2 }]);
  assert.match(r.visitor[0], /^vehicle_images_public\?.*vehicle_id=eq\.0{8}.*taken_at=gte\.2021-08-21T00:00:00Z&taken_at=lt\.2021-08-22T00:00:00Z&vehicle_image_gallery_eligible=is\.true/);
  assert.equal(r.db.some((p) => p.includes('vehicle_images')), false, 'no photograph is read with the service key');
  assert.deepEqual([r.lands.length, r.lands[0].p_session_id, r.lands[0].p_facts_key, r.lands[0].p_words.title, r.lands[0].p_why], [1, 's1', 'k1', 'Rust-through in the passenger-side rocker panel', null]);
  assert.deepEqual([r.s.cli, r.s.frames, r.s.read, r.s.errors, r.s.stopped, r.s.tokens.input_tokens, r.models[0]], ['work-day-words', 1, 1, 0, null, 5, MODEL]);
  assert.equal(r.asked[0].VEHICLE, '1977 Chevrolet Blazer');
});

test('refused words go back with the reason, once; what the rows then write counts as done', async () => {
  const r = await run(['--due', '2'], { landed: [{ status: 'refused', why: 'the words say the floor was replaced' }, { status: 'landed', by: 'rows' }] });
  assert.deepEqual([r.asked[0].REFUSED, r.asked[1].REFUSED], [undefined, 'the words say the floor was replaced']);
  assert.deepEqual([r.s.frames, r.s.read, r.s.by_rows, r.s.refused], [1, 1, 1, 1]);
  const again = await run(['--due', '2'], { days: [{ ...DAY, refused: 'from an earlier run' }], landed: [{ status: 'refused', why: 'b' }] });
  assert.deepEqual([again.asked.map((a) => a.REFUSED), again.s.read], [['from an earlier run', 'b'], 0], 'two tries a run');
  const none = await run(['--due', '2'], { answers: ['no JSON'].map((t) => answer(t)) });
  assert.deepEqual([none.lands[0].p_words, none.lands[0].p_why], [null, 'the answer held no JSON object']);
  const stale = await run(['--due', '2'], { landed: [{ status: 'stale' }] });
  assert.deepEqual([stale.s.stale, stale.s.read, stale.asked.length], [1, 0, 1], 'facts that moved on: the next run asks with the new ones');
});

test('no room in the plan ends the run and is no refusal; another failure counts and ends it too', async () => {
  const two = [DAY, { ...DAY, session_id: 's2' }];
  const limit = await run(['--due', '2'], { days: two, answers: [JSON.stringify({ type: 'result', is_error: true, result: "You've hit your weekly limit · resets Saturday", modelUsage: {} })] });
  assert.deepEqual([limit.s.frames, limit.s.errors, limit.asked.length, limit.lands.length], [0, 0, 1, 0]);
  assert.match(limit.s.stopped, /limit/);
  const slow = await run(['--due', '2'], { days: two, answers: [new Error('reader timed out after 150 s')] });
  assert.deepEqual([slow.s.frames, slow.s.read, slow.s.errors, slow.asked.length, slow.lands.length], [1, 0, 1, 1, 0]);
});

test('a run stays inside its time; one more car takes its turn once an hour', async () => {
  const days = [DAY, { ...DAY, session_id: 's2' }, { ...DAY, session_id: 's3' }];
  assert.deepEqual((await run(['--due', '3', '--budget-seconds', '100'], { days, step: 60_000 })).lands.map((l) => l.p_session_id), ['s1', 's2']);
  const at = Date.parse('2026-12-31T17:05:00Z');
  assert.equal((await run(['--due', '2'], { at })).rpc[0][1].p_turn, Math.floor(at / 3_600_000));
  assert.equal((await run(['--vehicle-id', CAR], { at })).rpc[0][1].p_turn, null, 'not when a car is named');
});

test('one car, one day, and a dry run that lands nothing', async () => {
  const r = await run(['--vehicle-id', CAR, '--date', '2021-08-21', '--dry-run'], { days: [DAY, { ...DAY, session_id: 's2', session_date: '2021-08-23' }] });
  assert.deepEqual([r.rpc.length, r.rpc[0][1].p_vehicle_id, r.s.detail.map((d) => d.session_id), r.s.detail[0].words.title], [1, CAR, ['s1'], 'Rust-through in the passenger-side rocker panel']);
  await assert.rejects(run([]), /--due <n> or --vehicle-id <uuid> required/);
});

test('build-day.mjs gets the day it holds, by the same rules', async () => {
  const day = { photos: PHOTOS.map(({ note: n, ...p }) => ({ ...p, n })), byok: (p) => p.n, DATE: '2021-08-21', vehicleLabel: '1977 Blazer', priorArcs: [{ title: 'Floor replaced' }] };
  let asked; const ok = await synthesizeDay(day, { ask: async (q) => { asked = q.parts[0].text; return answer(GOOD); } });
  assert.deepEqual([ok.ok, ok.title, ok.metadata.synthesis.frame_count], [true, 'Rust-through in the passenger-side rocker panel', 2]);
  assert.ok(!asked.includes('Floor replaced') && !asked.includes('roof rail'), 'no earlier title is passed on as a fact');
  assert.deepEqual(await synthesizeDay({ ...day, photos: [] }), { ok: false, reason: 'no_frames' });
  assert.equal((await synthesizeDay(day, { ask: async () => { throw new Error('claude exited 1'); } })).reason, 'claude exited 1');
});
