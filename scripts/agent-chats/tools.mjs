// The tools a session has beside its own folder and the web: the car's rows, photos and earlier chats, and the ways to reach the person.
// Served to that one session over HTTP on this computer, behind a token made for it. The database key stays in this process.
import { createServer } from 'node:http';
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdirSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs';
import { basename, extname, join, resolve, sep } from 'node:path';
import { TABLES, columnsOf, rowsPath } from './tables.mjs';

const MOST = 60_000;  // characters of rows in one answer
const FILES = { '.pdf': 'application/pdf', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.csv': 'text/csv', '.txt': 'text/plain', '.md': 'text/plain',
  '.json': 'application/json', '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' };
const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const str = (description) => ({ type: 'string', description });
const tool = (name, description, properties = {}, required = []) => ({ name, description, inputSchema: { type: 'object', properties, required } });
export const TOOLS = [
  tool('car_tables', 'What is recorded about this car. Without a table: every table you can read and what one row of it is. With one: its columns and what each means. Look here before you read rows.', { table: str('table name') }),
  tool('car_rows', 'Rows of one table, only those of this car (reference tables: all). Rows that were replaced are left out unless where names is_superseded. The answer says how many there are in all.',
    { table: str('table name'), select: str('column names, comma separated; all when left out'), where: { type: 'object', description: 'column to filter, like {"build_state":"eq.decided","wire_gauge_awg":"lte.12"}', additionalProperties: true },
      order: str('name.asc or name.desc'), limit: { type: 'integer', description: 'up to 1000, 100 when left out' }, offset: { type: 'integer' },
      file: str('a name like wires.json: all rows go into rows/ in your folder and you get only the count. Use it for everything you calculate or join, and work on the file with python') }, ['table']),
  tool('find_photos', 'Search the photos the person took: those on this car, on another of their cars and on none. What a row does not say, or says wrongly, was often photographed. Every word has to fit what the picture shows or what is printed in it, not what it was taken for: "measuring tape", "rectangular cutout", "connector wires", "35587". Pictures of people, papers and addresses are left out, and so are those nobody has described yet.',
    { words: str('one to four words that all have to fit'), from: str('first day, like 2026-10-15'), to: str('last day'), around: str('id of a photo: what was taken in the three days before and after it, nearest first'),
      on: { type: 'string', enum: ['this car', 'no car', 'any'], description: 'any when left out' }, show: { type: 'boolean', description: 'see them, small, at most 12 at a time' },
      limit: { type: 'integer', description: 'up to 60, 20 when left out' }, offset: { type: 'integer' } }),
  tool('car_photo', 'Look at one photo of this car, or one that find_photos gave, with what is known about it: what was read off it, what was taken around it and which cars those are on. With area you see that part of it in full detail.',
    { image_id: str('id of the photo'), area: { type: 'array', items: { type: 'number' }, minItems: 4, maxItems: 4, description: 'left, top, right, bottom as shares of the picture, 0 to 1' } }, ['image_id']),
  tool('earlier_chats', 'What the person and their agents already said about this car, in every chat there is. Without words: the chats, newest first. With words: the messages that hold them. With a chat and a seq: the messages around it.',
    { words: str('one or two words as they would write them'), chat: str('id of a chat'), seq: { type: 'integer' } }),
  tool('doing', 'Tell the person what you are on now, in at most eight words. They see this line on the car\'s page.', { words: str('for example: Sorting the wires by plug') }, ['words']),
  tool('ask', 'Ask the person something only they can know or decide. They get it on their phone, with your choices to tap or their own words to type. With photos they see those, take out the wrong ones and put the rest on this car with one tap. Go on with whatever does not depend on the answer.',
    { question: str('one question in plain words that stands on its own'), choices: { type: 'array', items: { type: 'string' }, maxItems: 5 }, why: str('what depends on it, in one sentence; with photos, what shows that they are this car\'s'),
      photos: { type: 'array', items: { type: 'string' }, maxItems: 12, description: 'ids of photos that are on no car and that you take for this car\'s' } }, ['question']),
  tool('show_file', 'Give the person a file from your folder: pdf, png, jpg, csv, xlsx, txt, md or json. They open it on their phone.', { path: str('file in your folder'), title: str('what it is, in at most ten words') }, ['path', 'title']),
  tool('nothing_left', 'Say that there is nothing more you can finish on this job without the person. Then end your turn.', { why: str('what you are waiting for, in one sentence') }, ['why']),
];

const text = (t, isError) => ({ content: [{ type: 'text', text: t }], ...(isError ? { isError: true } : {}) });
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const after = (d) => new Date(Date.parse(d) + 86_400_000).toISOString().slice(0, 10);
const place = (p, car) => (p.vehicle_id === car ? 'this car' : p.car ? `on the ${p.car}` : 'on no car');
const seen = (p, car, most = 260) => `${p.taken_at ?? 'at an unknown time'}, ${place(p, car)}, ${p.kind}: ${p.words.slice(0, most)}${p.lines?.length ? ` Printed in it: ${p.lines.join(' / ').slice(0, most)}` : ''}`;
// What is known about one photo, for the session that looks at it. The sorter's car is a guess and is called one.
const around = (k, car) => [seen(k, car, 1500),
  k.near?.length ? `Taken around it:\n${k.near.map((n) => `${n.minutes > 0 ? '+' : ''}${n.minutes} min, ${n.car ? `on the ${n.car}` : 'on no car'}: ${n.words} (${n.id})`).join('\n')}` : 'Nothing else that can be shown was taken in the three days around it.',
  k.cars_near ? `The photos of those days: ${Object.entries(k.cars_near).map(([c, n]) => `${n} ${c === 'on no car' ? c : `on the ${c}`}`).join(', ')}.` : '',
  k.sorter ? `The program that sorts photos guesses the ${k.sorter.car} (${k.sorter.band}).` : ''].filter(Boolean).join('\n');
const share = (a) => Array.isArray(a) && a.length === 4 && a.every((x) => typeof x === 'number' && x >= 0 && x <= 1) && a[2] - a[0] >= 0.02 && a[3] - a[1] >= 0.02;

// nuke: { shapes(), rows(path), photo(id, area), photos(ids), find(ask), small(address), chats(ask) } for this car and person; on: what a call means for the chat.
// What the person lets their agent do, as one tool. The list and every rule are rows (orb_abilities, orb_permissions) and the database decides each call;
// the words here only tell the session what to expect. Nothing allowed, or a database without the rows: no tool.
export const actTool = (abilities) => tool('act', `Do something for them in Nuke. It is written down with their name on it, and they decide what you may do. ${abilities.map((a) => `${a.key}: ${a.tells} (${{ do: 'you may', ask: 'they are asked first', never: 'they turned this off' }[a.rule]})`).join(' ')}`,
  { ability: { type: 'string', enum: abilities.map((a) => a.key) }, car: str('id of a car in vehicles, where the ability needs one'), args: { type: 'object', description: 'what the ability names, such as words, place, on, to, subject, body' } }, ['ability']);
const ACTED = { done: 'Done.', asked: 'It waits for their yes on the orb in their iPhone app. It has not happened yet; say so.', refused: 'They turned this off. They can change it in their orb.' };
const acting = (abilities, act) => (abilities?.length ? { tools: [actTool(abilities)], calls: { act: async (a) => {
  if (a.car && !ID.test(a.car)) return text('car is an id from vehicles', true);
  const { state, why } = await act({ ability: String(a.ability ?? ''), car: a.car || null, args: a.args && typeof a.args === 'object' ? a.args : {} }); return text(why ?? ACTED[state] ?? state, !!why);
} } } : { tools: [], calls: {} });

export async function serveTools({ car, folder, nuke, on, abilities, act }) {
  const root = realpathSync(folder);
  const calls = {
    car_tables: async ({ table }) => {
      const shapes = await nuke.shapes();
      if (!table) return text(Object.keys(TABLES).filter((t) => shapes[t]).map((t) => `${t}${TABLES[t].car || TABLES[t].via ? '' : ' (reference)'}: ${(shapes[t].what ?? 'no description').slice(0, 300)}`).join('\n'));
      if (!Object.hasOwn(TABLES, table) || !shapes[table]) return text(`"${table}" is not a table you can read`, true);
      return text(`${table}: ${shapes[table].what ?? 'no description'}\n${columnsOf(table, shapes[table]).map((c) => `- ${c}: ${shapes[table].columns[c] ?? ''}`).join('\n')}`);
    },
    car_rows: async (a) => {
      const shape = (await nuke.shapes())[a.table] ?? { columns: {} };
      if (a.file) {
        if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,80}\.json$/.test(a.file)) return text('file is a plain name that ends in .json', true);
        const all = []; const order = a.order || (columnsOf(a.table, shape).includes('id') ? 'id.asc' : undefined);
        for (let more = true; more && all.length < 50_000;) { const { rows } = await nuke.rows(rowsPath(car, { ...a, order, limit: 1000, offset: all.length }, shape)); all.push(...rows); more = rows.length === 1000; }
        mkdirSync(join(root, 'rows'), { recursive: true }); writeFileSync(join(root, 'rows', a.file), JSON.stringify(all));
        return text(`${all.length} rows written to rows/${a.file}${all.length ? `, each with ${Object.keys(all[0]).join(', ')}` : ''}`);
      }
      const { rows, total } = await nuke.rows(rowsPath(car, a, shape));
      const from = Math.max(Number.parseInt(a.offset, 10) || 0, 0); let kept = rows.length; let body = JSON.stringify(rows);
      while (body.length > MOST && kept > 1) { kept = Math.max(1, Math.floor(kept * Math.min(0.9, MOST / body.length))); body = JSON.stringify(rows.slice(0, kept)); }
      // above a thousand the database only estimates
      const of = total === null ? '' : ` of ${total > 1000 ? 'more than 1000' : total}`;
      return text(`${kept ? `rows ${from + 1} to ${from + kept}` : 'no rows'}${of}${kept < rows.length ? '; cut to fit: name fewer columns, go on with offset, or use file' : ''}\n${body.slice(0, MOST)}`);
    },
    find_photos: async (a) => {
      const words = [a.words ?? ''].flat().join(' ').split(/[\s,;"]+/).filter(Boolean).slice(0, 8); const [from, to] = [a.from || null, a.to || null];
      for (const d of [from, to]) if (d && !(DAY.test(d) && !Number.isNaN(Date.parse(d)))) return text('from and to are days, written like 2026-10-15', true);
      if (a.around && !ID.test(a.around)) return text('around is the id of a photo', true);
      if (words.length && !words.some((w) => w.length > 2)) return text('one word has to have three letters or more', true);
      if (!words.length && !from && !to && !a.around && a.on !== 'this car') return text('say what to look for: words, days, or a photo to look around', true);
      const whole = (x, d, most) => Math.min(Math.max(Number.parseInt(x, 10) || d, 0), most); const offset = whole(a.offset, 0, 100_000); const limit = Math.max(whole(a.limit, a.show ? 12 : 20, a.show ? 12 : 60), 1);
      const { rows, total, notHere } = await nuke.find({ words: words.length ? words : null, from, to: to ? after(to) : null, around: a.around || null, on: a.on ?? 'any', limit, offset });
      const missing = notHere ? ` ${notHere} photos taken where their cars stand${from || to ? ' in that time' : ''} have not arrived from their phone, and no search finds those.` : '';
      if (!rows.length) return text(`${offset ? 'No more photos.' : 'No photo fits. Try fewer or other words for what the picture itself would show, or the days it would be from.'}${missing}`);
      const head = `Photos ${offset + 1} to ${offset + rows.length} of ${total}, ${a.around ? 'nearest' : 'newest'} first.${missing}`; const line = (p, i) => `${offset + i + 1}. ${p.id}, ${seen(p, car)}`;
      if (!a.show) return text([head, ...rows.map(line)].join('\n'));
      const shots = []; for (let i = 0; i < rows.length; i += 4) shots.push(...await Promise.all(rows.slice(i, i + 4).map((p) => nuke.small(p.image_url).catch(() => null))));
      return { content: [{ type: 'text', text: head }, ...rows.flatMap((p, i) => [{ type: 'text', text: line(p, i) }, shots[i] ? { type: 'image', data: shots[i], mimeType: 'image/jpeg' } : { type: 'text', text: '(its picture could not be fetched)' }])] };
    },
    car_photo: async (a) => {
      if (!ID.test(a.image_id)) return text('image_id is the id of a photo', true);
      if (a.area && !share(a.area)) return text('area is left, top, right, bottom, each from 0 to 1', true);
      const shot = await nuke.photo(a.image_id, a.area ?? null);
      return shot ? { content: [{ type: 'image', data: shot.data, mimeType: 'image/jpeg' }, { type: 'text', text: shot.known ? around(shot.known, car) : `${shot.taken_at ?? 'at an unknown time'}, this car` }] }
        : text('there is no such photo of this car, nor one of theirs that can be shown here', true);
    },
    earlier_chats: async (a) => {
      if (a.chat && !ID.test(a.chat)) return text('chat is the id of a chat', true);
      const found = await nuke.chats({ words: String(a.words ?? '').trim().slice(0, 100), chat: a.chat ?? null, seq: Number.parseInt(a.seq, 10) || null });
      return text(found.length ? JSON.stringify(found).slice(0, MOST) : 'nothing found');
    },
    doing: async (a) => { on.doing(String(a.words ?? '').trim().slice(0, 90)); return text('They see it.'); },
    ask: async (a) => {
      const question = String(a.question ?? '').trim(); if (!question) return text('the question is empty', true);
      const ids = [...new Set([a.photos ?? []].flat().map((p) => String(p).trim().toLowerCase()).filter(Boolean))]; let photos;
      if (ids.length) {
        if (ids.length > 12 || !ids.every((i) => ID.test(i))) return text('photos are the ids of at most 12 photos', true);
        const known = new Map((await nuke.photos(ids)).map((p) => [p.id, p]));
        const wrong = ids.map((i) => { const p = known.get(i); return !p ? `${i} cannot be shown` : p.vehicle_id === car ? `${i} is on this car already` : p.vehicle_id ? `${i} is on the ${p.car}, and a tap cannot move it: propose that` : null; }).filter(Boolean);
        if (wrong.length) return text(`Not asked: ${wrong.join('; ')}.`, true);
        photos = ids.map((i) => ({ id: i, taken_at: known.get(i).taken_at }));
      }
      on.ask({ question, choices: (Array.isArray(a.choices) ? a.choices : []).map((c) => String(c).trim()).filter(Boolean).slice(0, 5), why: a.why ? String(a.why) : null, ...(photos ? { photos } : {}) });
      return text('Asked. The answer comes as a message. Go on with what does not depend on it. If nothing is left, call nothing_left.');
    },
    show_file: async (a) => {
      let path; try { path = realpathSync(resolve(root, String(a.path ?? ''))); } catch { return text('there is no such file in your folder', true); }
      if (!path.startsWith(root + sep)) return text('that is outside your folder', true);
      const type = FILES[extname(path).toLowerCase()]; if (!type) return text(`the phone cannot open "${basename(path)}"; use ${Object.keys(FILES).join(' ')}`, true);
      const { size } = statSync(path); if (!size || size > 40_000_000) return text('the file is empty or over 40 MB', true);
      await on.file({ name: basename(path), title: String(a.title || basename(path)).slice(0, 120), type, size, bytes: readFileSync(path) });
      return text('They have it.');
    },
    nothing_left: async (a) => { on.nothingLeft(String(a.why ?? '')); return text('Noted. End your turn with what the person should read.'); },
  };
  const more = acting(abilities, act); return listen([...TOOLS, ...more.tools], { ...calls, ...more.calls });
}

// The marble's two tools. query(sql) runs as the person, under their row security; show(filter) steers the feed on their screen.
export const MARBLE_TOOLS = [
  tool('query', 'Run one read-only Postgres select as this person and get up to 50 rows as JSON. One select or with, no semicolon, comment, double quote or backslash. Only the public schema, and only plain functions: counting, arithmetic, text, dates, json.', { sql: str('the select') }, ['sql']),
  tool('show_feed', 'Fill the feed of the website with cars. Only the parts they meant; an empty filter goes back to everything.', { filter: { type: 'object', additionalProperties: false, properties: {
    make: str('as written on cars, such as Ford'), family: str('first word of the model, such as bronco'), q: { type: 'array', items: { type: 'string' }, maxItems: 5, description: 'words the ad itself must contain, such as no rust' },
    max: { type: 'number', description: 'highest price' }, min: { type: 'number', description: 'lowest price' }, from: { type: 'number', description: 'first model year' }, to: { type: 'number', description: 'last model year' }, state: str('two letters') } } }, ['filter']),
];
const WORDS = ['make', 'family', 'state']; const NUMBERS = ['max', 'min', 'from', 'to'];
export const feedFilter = (f) => { const from = f ?? {}; return Object.fromEntries([...WORDS.filter((k) => typeof from[k] === 'string' && from[k].trim()).map((k) => [k, from[k].trim().slice(0, 60)]),
  ...NUMBERS.filter((k) => Number.isFinite(from[k])).map((k) => [k, from[k]]), ...(Array.isArray(from.q) && from.q.length ? [['q', from.q.map((w) => String(w).slice(0, 40)).slice(0, 5)]] : [])]); };
export const serveMarble = ({ query, show, abilities, act, more = acting(abilities, act) }) => listen([...MARBLE_TOOLS, ...more.tools], {
  ...more.calls,
  query: async ({ sql }) => { const rows = await query(String(sql ?? '')); return text(`${rows.length}${rows.length === 50 ? ' (cut at 50)' : ''} rows\n${JSON.stringify(rows).slice(0, MOST)}`); },
  show_feed: async ({ filter }) => { show(feedFilter(filter)); return text('Their feed shows it now.'); },
});

async function listen(tools, calls) {
  const token = randomBytes(24).toString('hex');
  const answer = async (m) => {
    if (m.method === 'initialize') return { protocolVersion: m.params?.protocolVersion ?? '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'car', version: '1' } };
    if (m.method === 'tools/list') return { tools };
    if (m.method === 'ping') return {};
    if (m.method !== 'tools/call') return null;
    const name = m.params?.name; if (!Object.hasOwn(calls, name)) return text('no such tool', true);
    try { return await calls[name](m.params.arguments ?? {}); } catch (e) { return text(String(e.message ?? e).slice(0, 1500), true); }
  };
  const expected = Buffer.from(`Bearer ${token}`);
  const mine = (h) => { const got = Buffer.from(String(h ?? '')); return got.length === expected.length && timingSafeEqual(got, expected); };
  const server = createServer((req, res) => {
    const end = (code, body) => { res.writeHead(code, { 'content-type': 'application/json' }); res.end(body === undefined ? undefined : JSON.stringify(body)); };
    if (!mine(req.headers.authorization)) return end(401, { error: 'not for you' });
    if (req.method !== 'POST') return end(405, { error: 'POST only' });
    let raw = ''; req.setEncoding('utf8'); req.on('data', (d) => { raw += d; if (raw.length > 2_000_000) req.destroy(); });
    return req.on('end', async () => {
      let m; try { m = JSON.parse(raw); } catch { return end(400, { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'not JSON' } }); }
      if (m.id === undefined) return end(202);
      const result = await answer(m);
      return end(200, result ? { jsonrpc: '2.0', id: m.id, result } : { jsonrpc: '2.0', id: m.id, error: { code: -32601, message: 'unknown method' } });
    });
  });
  await new Promise((ok, no) => { server.once('error', no); server.listen(0, '127.0.0.1', ok); });
  return { url: `http://127.0.0.1:${server.address().port}/`, token, close: () => new Promise((ok) => { server.close(ok); server.closeAllConnections?.(); }) };
}
