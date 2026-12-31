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
  tool('car_photo', 'Look at one of this car\'s photos. With area you see that part of it in full detail.',
    { image_id: str('id of a row in vehicle_images'), area: { type: 'array', items: { type: 'number' }, minItems: 4, maxItems: 4, description: 'left, top, right, bottom as shares of the picture, 0 to 1' } }, ['image_id']),
  tool('earlier_chats', 'What the person and their agents already said about this car, in every chat there is. Without words: the chats, newest first. With words: the messages that hold them. With a chat and a seq: the messages around it.',
    { words: str('one or two words as they would write them'), chat: str('id of a chat'), seq: { type: 'integer' } }),
  tool('doing', 'Tell the person what you are on now, in at most eight words. They see this line on the car\'s page.', { words: str('for example: Sorting the wires by plug') }, ['words']),
  tool('ask', 'Ask the person something only they can know or decide. They get it on their phone, with your choices to tap or their own words to type. Go on with whatever does not depend on the answer.',
    { question: str('one question in plain words that stands on its own'), choices: { type: 'array', items: { type: 'string' }, maxItems: 5 }, why: str('what depends on it, in one sentence') }, ['question']),
  tool('show_file', 'Give the person a file from your folder: pdf, png, jpg, csv, xlsx, txt, md or json. They open it on their phone.', { path: str('file in your folder'), title: str('what it is, in at most ten words') }, ['path', 'title']),
  tool('nothing_left', 'Say that there is nothing more you can finish on this job without the person. Then end your turn.', { why: str('what you are waiting for, in one sentence') }, ['why']),
];

const text = (t, isError) => ({ content: [{ type: 'text', text: t }], ...(isError ? { isError: true } : {}) });
const share = (a) => Array.isArray(a) && a.length === 4 && a.every((x) => typeof x === 'number' && x >= 0 && x <= 1) && a[2] - a[0] >= 0.02 && a[3] - a[1] >= 0.02;

// nuke: { shapes(), rows(path), photo(id, area), chats(ask) } for this car and person; on: what a call means for the chat.
export async function serveTools({ car, folder, nuke, on }) {
  const token = randomBytes(24).toString('hex'); const root = realpathSync(folder);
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
    car_photo: async (a) => {
      if (!ID.test(a.image_id)) return text('image_id is the id of a row in vehicle_images', true);
      if (a.area && !share(a.area)) return text('area is left, top, right, bottom, each from 0 to 1', true);
      const shot = await nuke.photo(a.image_id, a.area ?? null);
      return shot ? { content: [{ type: 'image', data: shot.data, mimeType: 'image/jpeg' }, { type: 'text', text: `taken ${shot.taken_at ?? 'at an unknown time'}` }] } : text('there is no such photo of this car', true);
    },
    earlier_chats: async (a) => {
      if (a.chat && !ID.test(a.chat)) return text('chat is the id of a chat', true);
      const found = await nuke.chats({ words: String(a.words ?? '').trim().slice(0, 100), chat: a.chat ?? null, seq: Number.parseInt(a.seq, 10) || null });
      return text(found.length ? JSON.stringify(found).slice(0, MOST) : 'nothing found');
    },
    doing: async (a) => { on.doing(String(a.words ?? '').trim().slice(0, 90)); return text('They see it.'); },
    ask: async (a) => {
      const question = String(a.question ?? '').trim(); if (!question) return text('the question is empty', true);
      on.ask({ question, choices: (Array.isArray(a.choices) ? a.choices : []).map((c) => String(c).trim()).filter(Boolean).slice(0, 5), why: a.why ? String(a.why) : null });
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
  const answer = async (m) => {
    if (m.method === 'initialize') return { protocolVersion: m.params?.protocolVersion ?? '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'car', version: '1' } };
    if (m.method === 'tools/list') return { tools: TOOLS };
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
