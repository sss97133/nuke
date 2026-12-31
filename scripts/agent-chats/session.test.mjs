import assert from 'node:assert/strict';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { args, environment, settings } from './fence.mjs';
import { cut, cutOld } from './secrets.mjs';
import { planOf, reading, startSession, stepWords, turnId } from './session.mjs';
import { TABLES, rowsPath } from './tables.mjs';
import { serveTools } from './tools.mjs';

const CAR = '11111111-1111-4111-8111-111111111111';
const shape = (...columns) => ({ what: 'a table', columns: Object.fromEntries(columns.map((c) => [c, 'text.'])) });
const said = (uuid, ...content) => ({ type: 'assistant', uuid, parent_tool_use_id: null, message: { content } });
const text = (t) => ({ type: 'text', text: t }); const use = (name, input) => ({ type: 'tool_use', id: 'x', name, input });

test('the fence: no settings of the person, no asking, no shell outside the sandbox, no pages of this computer, no keys', () => {
  const a = args({ session: 's', started: false, brief: 'b', tools: { url: 'http://127.0.0.1:1/', token: 't' } }); const after = (f) => a[a.indexOf(f) + 1];
  for (const f of ['--restricted', '--strict-mcp-config']) assert.ok(a.includes(f)); assert.equal(after('--setting-sources'), ''); assert.equal(after('--permission-mode'), 'dontAsk'); assert.equal(after('--permission-prompts'), 'none');
  assert.ok(!a.some((x) => /bypass|dangerously/i.test(x))); assert.ok(!after('--tools').split(',').some((t) => /^(Agent|Task|Skill|NotebookEdit)$/.test(t)));
  const s = settings(); assert.equal(s.permissions.blockReadsOutsideWorkingDirectories, true); assert.ok(!s.permissions.allow.some((t) => t.startsWith('Bash')));
  assert.deepEqual(s.sandbox, { enabled: true, failIfUnavailable: true, autoAllowBashIfSandboxed: true, allowUnsandboxedCommands: false, network: { allowedDomains: [], deniedDomains: ['*'] } });
  for (const h of ['localhost', '127.0.0.1', '192.168.*']) assert.ok(s.permissions.deny.includes(`WebFetch(domain:${h})`));
  const env = environment({ HOME: '/h', USER: 'u', SUPABASE_SECRET_KEY: 'k', ANTHROPIC_API_KEY: 'k', CLAUDECODE: '1', NODE_OPTIONS: '--x' }); assert.deepEqual(Object.keys(env).sort(), ['DISABLE_AUTOUPDATER', 'HOME', 'PATH', 'USER']);
});

test('events become steps and one message, and its last words are the message', () => {
  const read = reading('s'); const all = [];
  for (const e of [said('a', text('I look at the boxes first.')), said('b', use('mcp__car__car_rows', { table: 'pdm_channels' })), said('c', use('mcp__car__car_rows', { table: 'pdm_channels' })), said('d', use('mcp__car__doing', { words: 'x' })),
    said('e', use('Bash', { command: 'python3 x.py', description: 'Add up the loads' })), said('f', { type: 'thinking', thinking: 'secret' }), said('g', text('The cab box is full.')), { type: 'result', subtype: 'success', is_error: false, result: 'The cab box is full.', usage: { output_tokens: 9 }, queued_turn_count: 1 }]) all.push(read(e));
  assert.deepEqual(all.flatMap((r) => r.turns).map((t) => `${t.kind}: ${t.body}`), ['step: I look at the boxes first.', 'step: Read pdm channels', 'step: Add up the loads', 'text: The cab box is full.']);
  assert.deepEqual(all.at(-1).done, { ok: true, limit: false, said: 'The cab box is full.', spoke: true, tokens: 9, queued: 1 });
  assert.deepEqual(all.flatMap((r) => r.turns).map((t) => t.detail?.final === true), [false, false, false, true], 'only the end of a round is an answer');
});

test('long words before more work stay a message; words of a helper and the notice of a spent plan are not messages', () => {
  const read = reading('s'); const long = 'The starter loop loses too much. '.repeat(10).trim();
  assert.deepEqual(read(said('a', text(long))).turns, []); assert.deepEqual(read(said('b', use('Read', { file_path: '/x/y/load.csv' }))).turns.map((t) => [t.kind, t.body, t.detail]), [['text', long, undefined], ['step', 'Read load.csv', undefined]]);
  assert.deepEqual(read({ ...said('c', text('from a helper')), parent_tool_use_id: 'p' }).turns, []);
  read(said('d', text("You've hit your weekly limit"))); const r = read({ type: 'result', is_error: true, result: "You've hit your weekly limit", usage: {} }); assert.deepEqual(r.turns, []); assert.equal(r.done.limit, true); assert.equal(r.done.ok, false);
});

test('the same event gets the same id, another one does not', () => {
  assert.equal(turnId('s', 'a', 0), turnId('s', 'a', 0)); assert.notEqual(turnId('s', 'a', 0), turnId('s', 'a', 1)); assert.match(turnId('s'), /^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.equal(stepWords('WebFetch', { url: 'https://www.motec.com.au/pdm30?x=1' }), 'Read motec.com.au'); assert.equal(stepWords('mcp__car__ask', {}), null);
});

test('the plan is read from its fullest window', () => {
  assert.deepEqual(planOf({ status: 'allowed', rateLimitType: 'seven_day', unifiedWindows: { seven_day: { utilization: 0.57, resetsAt: 1798945200 }, five_hour: { utilization: 0.9, resetsAt: 1798700000 } } }),
    { used: 0.9, resetsAt: new Date(1798700000000).toISOString(), kind: 'five_hour', allowed: true });
  assert.deepEqual(planOf({}), { used: null, resetsAt: null, kind: null, allowed: true });
});

test('a process: lines that arrive in pieces, words that are not JSON, a message on its way in, and how it ended', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'claude-')); const bin = join(dir, 'claude');
  writeFileSync(bin, `#!${process.execPath}\nimport { createInterface } from 'node:readline';\nconst out = (o) => process.stdout.write(JSON.stringify(o) + '\\n');
process.stdout.write('a warning\\n'); process.stderr.write('Bearer abcdefghijklmnopqrstuvwxyz');
for await (const l of createInterface({ input: process.stdin })) { const t = JSON.parse(l).message.content[0].text; const s = JSON.stringify({ type: 'assistant', uuid: t, message: { content: [{ type: 'text', text: 'heard ' + t }] } }) + '\\n';
  process.stdout.write(s.slice(0, 20)); await new Promise((r) => setTimeout(r, 30)); process.stdout.write(s.slice(20)); out({ type: 'result', is_error: false, result: '', usage: {} }); }\nprocess.exit(3);\n`);
  chmodSync(bin, 0o755); writeFileSync(join(dir, 'package.json'), '{"type":"module"}');
  const got = []; await new Promise((ok) => { let n = 0; const s = startSession({ bin, argv: [], folder: dir, env: process.env, session: 's', on: { turns: (t) => got.push(...t.map((x) => x.body)), plan: () => {}, done: () => { n += 1; if (n === 1) s.say('two "quoted"\nlines'); else s.rest(); }, end: (e) => { got.push(e); ok(); } } }); s.say('one'); });
  assert.deepEqual(got.slice(0, 2), ['heard one', 'heard two "quoted"\nlines']); assert.equal(got[2].code, 3); assert.equal(got[2].err, 'Bearer [key removed]');
  await new Promise((ok) => { startSession({ bin: join(dir, 'not-there'), argv: [], folder: dir, env: {}, session: 's', on: { end: (e) => { assert.equal(e.code, -1); assert.match(e.err, /ENOENT/); ok(); } } }); });
});

test('rows: only the tables on the list, only this car, only plain columns and filters', () => {
  const wires = shape('id', 'circuit_code', 'wire_gauge_awg', 'is_superseded'); const at = (a, s = wires) => new URLSearchParams(rowsPath(CAR, a, s).split('?')[1]);
  const q = at({ table: 'vehicle_custom_circuits', select: 'id, circuit_code', where: { wire_gauge_awg: ['gte.10', 'lte.14'] }, order: 'circuit_code.asc,id.desc', limit: 5000, offset: '20' });
  assert.equal(q.get('select'), 'id,circuit_code,of_car:vehicle_wiring_overlays!fk_custom_circuits_overlay!inner()'); assert.equal(q.get('of_car.vehicle_id'), `eq.${CAR}`); assert.deepEqual(q.getAll('wire_gauge_awg'), ['gte.10', 'lte.14']);
  assert.equal(q.get('is_superseded'), 'not.is.true', 'replaced rows stay out'); assert.equal(q.get('limit'), '1000'); assert.equal(q.get('offset'), '20'); assert.equal(q.get('order'), 'circuit_code.asc,id.desc');
  assert.deepEqual(at({ table: 'vehicle_custom_circuits', where: { is_superseded: 'is.true' } }).getAll('is_superseded'), ['is.true']);
  assert.equal(at({ table: 'harness_nets' }, shape('id', 'vehicle_id')).get('vehicle_id'), `eq.${CAR}`); assert.equal(at({ table: 'catalog_parts' }, shape('id')).get('vehicle_id'), null);
  const no = (a, why, s = wires) => assert.throws(() => rowsPath(CAR, a, s), why); const t = 'vehicle_custom_circuits';
  no({ table: 'profiles' }, /not a table you can read/); no({ table: 'constructor' }, /not a table you can read/); no({}, /not a table you can read/); no({ table: 'vehicle_observations' }, /not a table you can read/);
  for (const select of ['id,vehicles(*)', 'x:id', 'id::text', 'profiles!inner(email)']) no({ table: t, select }, /no column/);
  for (const where of [{ or: '(id.eq.1)' }, { 'of_car.vehicle_id': 'eq.2' }, { and: '(x)' }, { limit: '1' }]) no({ table: t, where }, /no column/);
  no({ table: t, where: { id: '5' } }, /not a filter/); no({ table: t, order: 'id;drop' }, /order is written like/); no({ table: t, order: 'vehicles(x).asc' }, /order is written like/);
  const photos = shape(...TABLES.vehicle_images.only, 'latitude', 'exif_data', 'image_url'); no({ table: 'vehicle_images', select: 'latitude' }, /no column "latitude"/, photos); no({ table: 'vehicle_images', where: { exif_data: 'is.null' } }, /no column/, photos);
  assert.ok(!/latitude|exif|image_url/.test(at({ table: 'vehicle_images' }, photos).get('select')), 'left out also when nothing is named'); no({ table: 'receipts', select: 'card_last4' }, /no column/, shape('id', 'card_last4', 'vendor_name'));
  const other = at({ table: 'harness_nets', where: { vehicle_id: 'eq.someone-else' } }, shape('id', 'vehicle_id')); assert.ok(other.getAll('vehicle_id').includes(`eq.${CAR}`), 'the car\'s own filter always stands');
});

test('the tools answer only their own session, and hand out only files from its folder', async () => {
  const yard = mkdtempSync(join(tmpdir(), 'tools-')); const folder = join(yard, 'work'); mkdirSync(folder); writeFileSync(join(yard, 'secret.txt'), 'no'); writeFileSync(join(folder, 'loads.csv'), 'a,b'); writeFileSync(join(folder, 'run.sh'), 'x'); symlinkSync(join(yard, 'secret.txt'), join(folder, 'link.txt'));
  const heard = []; const paths = []; const rows = Array.from({ length: 1200 }, (_, i) => ({ id: i, body: 'x'.repeat(90) }));
  const nuke = { shapes: async () => ({ harness_nets: shape('id', 'net_code', 'vehicle_id') }), photo: async (id, area) => (id === CAR ? { data: 'AAAA', taken_at: '2026-10-15', area } : null), chats: async () => [],
    rows: async (p) => { paths.push(p); const q = new URLSearchParams(p.split('?')[1]); const from = Number(q.get('offset')); return { rows: rows.slice(from, from + Number(q.get('limit'))), total: 1201 }; } };
  const t = await serveTools({ car: CAR, folder, nuke, on: { doing: (w) => heard.push(w), ask: (q) => heard.push(q), file: async (f) => heard.push([f.name, f.type, f.size]), nothingLeft: (w) => heard.push(w) } });
  const post = (body, token = t.token) => fetch(t.url, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: JSON.stringify(body) });
  const call = async (name, a = {}) => (await (await post({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: a } })).json()).result; const words = (r) => r.content[0].text;
  assert.equal((await post({ id: 1, method: 'tools/list' }, 'wrong')).status, 401); assert.equal((await fetch(t.url)).status, 401); assert.equal((await post({ method: 'notifications/initialized' })).status, 202);
  assert.ok((await (await post({ id: 1, method: 'tools/list' })).json()).result.tools.length >= 8); assert.equal((await call('toString')).isError, true);
  assert.match(words(await call('car_tables')), /^harness_nets: a table$/); assert.match(words(await call('car_tables', { table: 'harness_nets' })), /- net_code: text\./); assert.equal((await call('car_tables', { table: 'profiles' })).isError, true);
  const some = words(await call('car_rows', { table: 'harness_nets', limit: 1000 })); assert.match(some, /^rows 1 to \d+ of more than 1000; cut to fit/); assert.ok(some.length < 61_000);
  assert.match(words(await call('car_rows', { table: 'harness_nets', file: 'nets.json' })), /^1200 rows written to rows\/nets\.json, each with id, body/); assert.equal(JSON.parse(readFileSync(join(folder, 'rows', 'nets.json'), 'utf8')).length, 1200); assert.match(paths.at(-1), /order=id\.asc.*offset=1000/);
  for (const file of ['../x.json', 'a/b.json', 'x.txt', '.x.json']) assert.equal((await call('car_rows', { table: 'harness_nets', file })).isError, true);
  assert.equal((await call('car_rows', { table: 'profiles' })).isError, true); assert.equal((await call('car_photo', { image_id: CAR })).content[0].type, 'image'); assert.equal((await call('car_photo', { image_id: CAR, area: [0, 0, 2, 1] })).isError, true); assert.equal((await call('car_photo', { image_id: "1' or 1=1" })).isError, true);
  await call('show_file', { path: 'loads.csv', title: 'Loads' }); assert.deepEqual(heard.pop(), ['loads.csv', 'text/csv', 3]); await call('show_file', { path: join(folder, 'loads.csv'), title: 'Loads' }); assert.deepEqual(heard.pop(), ['loads.csv', 'text/csv', 3]);
  for (const path of ['../secret.txt', join(yard, 'secret.txt'), 'link.txt', 'run.sh', 'none.csv', '.']) assert.equal((await call('show_file', { path, title: 'x' })).isError, true, path); assert.equal(heard.length, 0);
  await call('ask', { question: ' M6 or M8? ', choices: ['M6', '', 'M8'] }); assert.deepEqual(heard.pop(), { question: 'M6 or M8?', choices: ['M6', 'M8'], why: null }); await call('doing', { words: 'Sorting the wires' }); assert.equal(heard.pop(), 'Sorting the wires');
  await t.close();
});

test('photos: what a session asks for, and what it is told of each', async () => {
  const folder = mkdtempSync(join(tmpdir(), 'photos-')); const asked = []; const fetched = []; const id = (n) => `40000000-0000-4000-8000-00000000000${n}`;
  const all = [{ id: id(1), taken_at: '2026-10-15T13:46:00+00:00', vehicle_id: null, car: null, kind: 'detail_closeup', words: 'A red firewall with a rectangular cutout.', lines: null, image_url: 'https://example.invalid/1.jpg', total: 14 },
    { id: id(2), taken_at: null, vehicle_id: CAR, car: '1977 Chevrolet Blazer', kind: 'part_closeup', words: 'A box.', lines: ['FOUR SEASONS', '35587'], image_url: 'https://example.invalid/2.jpg', total: 14 },
    { id: id(3), taken_at: '2026-10-14T09:00:00+00:00', vehicle_id: id(9), car: '1966 Ford Mustang', kind: 'other', words: 'A connector.', lines: [], image_url: 'gone', total: 14 }];
  const known = { ...all[0], near: [{ id: id(3), minutes: -72, car: '1966 Ford Mustang', words: 'A connector.' }, { id: id(4), minutes: 2, car: null, words: 'A tape.' }], cars_near: { '1966 Ford Mustang': 1, 'on no car': 30 }, sorter: { car: '1977 Chevrolet Blazer', band: 'likely' } };
  let give = { rows: all, total: 14, notHere: 1424 };
  const nuke = { find: async (q) => { asked.push(q); return give; }, small: async (address) => { fetched.push(address); if (address === 'gone') throw new Error('404'); return 'AAAA'; },
    photo: async (x) => (x === id(1) ? { data: 'BBBB', taken_at: all[0].taken_at, known } : x === id(2) ? { data: 'BBBB', taken_at: '2026-10-15', known: null } : null),
    photos: async (ids) => [{ ...all[0], id: id(6), taken_at: null }, ...all].filter((p) => ids.includes(p.id)) };
  const put = []; const t = await serveTools({ car: CAR, folder, nuke, on: { ask: (q) => put.push(q) } });
  const call = async (name, a = {}) => (await (await fetch(t.url, { method: 'POST', headers: { Authorization: `Bearer ${t.token}` }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: a } }) })).json()).result; const words = (r) => r.content[0].text;
  const some = words(await call('find_photos', { words: ' measuring, "tape" ', from: '2026-10-01', to: '2026-10-31', on: 'no car' }));
  assert.deepEqual(asked.pop(), { words: ['measuring', 'tape'], from: '2026-10-01', to: '2026-11-01', around: null, on: 'no car', limit: 20, offset: 0 }, 'the last day counts whole');
  assert.match(some, /^Photos 1 to 3 of 14, newest first\. 1424 photos taken where their cars stand in that time have not arrived/);
  assert.match(some, /\n1\. 40000000-0000-4000-8000-000000000001, 2026-10-15T13:46:00\+00:00, on no car, detail_closeup: A red firewall/); assert.match(some, /\n2\. .*, at an unknown time, this car, .*Printed in it: FOUR SEASONS \/ 35587/); assert.match(some, /\n3\. .*, on the 1966 Ford Mustang, other: A connector\.$/);
  assert.ok(!/example\.invalid/.test(some), 'no address of a picture'); assert.equal(fetched.length, 0);
  const shown = (await call('find_photos', { around: id(1), show: true, limit: 50, offset: 12 })).content; assert.deepEqual(asked.pop(), { words: null, from: null, to: null, around: id(1), on: 'any', limit: 12, offset: 12 }, 'twelve pictures at most');
  assert.deepEqual(shown.map((c) => c.type), ['text', 'text', 'image', 'text', 'image', 'text', 'text']); assert.match(shown[0].text, /^Photos 13 to 15 of 14, nearest first/); assert.match(shown[1].text, /^13\. /); assert.match(shown[6].text, /could not be fetched/);
  await call('find_photos', { on: 'this car', limit: 900 }); assert.equal(asked.pop().limit, 60);
  for (const a of [{}, { words: '  ' }, { words: 'a 3' }, { on: 'no car' }, { from: 'October' }, { to: '2026-13-40' }, { around: '1 or true' }]) assert.equal((await call('find_photos', a)).isError, true, JSON.stringify(a)); assert.equal(asked.length, 0);
  give = { rows: [], total: 0, notHere: 22825 }; assert.match(words(await call('find_photos', { words: 'booster label' })), /^No photo fits\..* 22825 photos taken where their cars stand have not arrived/); assert.match(words(await call('find_photos', { words: 'booster', offset: 20 })), /^No more photos\./);
  give = { rows: [], total: 0, notHere: null }; assert.ok(!/arrived/.test(words(await call('find_photos', { words: 'booster' }))), 'what could not be counted is not said');
  const one = (await call('car_photo', { image_id: id(1) })).content; assert.equal(one[0].type, 'image');
  assert.match(one[1].text, /^2026-10-15T13:46:00\+00:00, on no car, .*cutout\.\nTaken around it:\n-72 min, on the 1966 Ford Mustang: A connector\. \(40000000-0000-4000-8000-000000000003\)\n\+2 min, on no car: A tape\. .*\nThe photos of those days: 1 on the 1966 Ford Mustang, 30 on no car\.\nThe program that sorts photos guesses the 1977 Chevrolet Blazer \(likely\)\.$/);
  assert.equal((await call('car_photo', { image_id: id(2) })).content[1].text, '2026-10-15, this car'); const none = await call('car_photo', { image_id: id(5) }); assert.equal(none.isError, true); assert.match(words(none), /nor one of theirs that can be shown/);
  // a question with photos: only those a tap can put on the car, in the order they were given, each once
  await call('ask', { question: 'Are these the truck\'s?', why: 'The same red firewall.', photos: [id(6), ` ${id(1).toUpperCase()}`, id(6)] });
  assert.deepEqual(put.pop(), { question: 'Are these the truck\'s?', choices: [], why: 'The same red firewall.', photos: [{ id: id(6), taken_at: null }, { id: id(1), taken_at: all[0].taken_at }] });
  const refused = await call('ask', { question: 'These?', photos: [id(1), id(2), id(3), id(5)] }); assert.equal(refused.isError, true);
  assert.equal(words(refused), `Not asked: ${id(2)} is on this car already; ${id(3)} is on the 1966 Ford Mustang, and a tap cannot move it: propose that; ${id(5)} cannot be shown.`);
  for (const photos of [['1 or true'], Array.from({ length: 13 }, (_, i) => `40000000-0000-4000-8000-0000000000${10 + i}`)]) assert.equal((await call('ask', { question: 'These?', photos })).isError, true);
  assert.equal(put.length, 0, 'what was refused is not asked'); await call('ask', { question: 'M6?', photos: [] }); assert.ok(!('photos' in put.pop()));
  await t.close();
});

test('keys and passwords leave the text, part numbers and figures stay', () => {
  const key = (...p) => p.join(''); const gone = (t, left) => assert.equal(cut(t), left);
  gone(key('PGPASS', 'WORD="a b!c" psql'), 'PGPASSWORD=[key removed] psql'); gone(key('postgres', '://postgres.x:hunter2@db.example.com:5432/p'), 'postgres://postgres.x:[key removed]@db.example.com:5432/p'); gone(key('sb_', 'secret_', 'abcdefghij0123'), '[key removed]');
  gone(key('AI', 'za', 'B'.repeat(35)), '[key removed]'); gone(key('sk-', 'ant-api03-', 'a'.repeat(30)), '[key removed]'); gone(key('ey', 'JhbGciOiJI.', 'eyJzdWIiOiIx.', 'abcdefghijkl'), '[key removed]'); gone(key('gh', 'p_', 'a'.repeat(36)), '[key removed]');
  gone(key('-----BEGIN ', 'PRIVATE KEY-----\nabc\n-----END ', 'PRIVATE KEY-----\nrest'), '[key removed]\nrest'); gone(key('api_', 'key: "', '0123456789abcdef"'), 'api_key: [key removed]');
  for (const t of ['MS27467T25F35P, D38999/26WJ61PN, 1062-16-0122', 'M22759/16-20-9 at 13 A', 'tokens: 118,814 of 200,000', 'see https://www.te.com:443/part?x=1', 'the password field is empty', '123-45-6789']) gone(t, t);
  assert.equal(cutOld('SSN 123-45-6789, plug 1062-16-0122'), 'SSN [number removed], plug 1062-16-0122'); assert.equal(cut(null), '');
});
