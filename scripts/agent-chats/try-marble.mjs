// The marble's whole way on the live system: a signed-in person asks, this computer answers from the database, and nobody else sees it.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/try-marble.mjs      exits 1 when a step is not as it should be
// The two test people are those of try-live.mjs. Costs a few thousand tokens.
import { randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { PROJECT_URL } from '../doubts/db.mjs';
import { nuke } from './nuke.mjs';
import { createRunner } from './runner.mjs';

const { env } = process; const url = env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL; const own = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY; const open = env.VITE_SUPABASE_ANON_KEY ?? env.SUPABASE_ANON_KEY;
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); }); let bad = 0;
const check = (name, ok, note = '') => { if (!ok) bad += 1; console.log(`${ok ? 'ok   ' : 'WRONG'} ${name}${note ? `   ${String(note).replace(/\s+/g, ' ').slice(0, 200)}` : ''}`); };
async function call(path, { key, token = key, method = 'POST', body } = {}) {
  const res = await fetch(`${url}${path}`, { method, headers: { apikey: key, Authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(30_000) });
  const text = await res.text(); let json; try { json = JSON.parse(text); } catch { json = null; } return { ok: res.ok, status: res.status, json };
}
const kept = join(homedir(), 'nuke-logs', 'agent-chats', 'test-people.json'); let people = []; try { people = JSON.parse(readFileSync(kept, 'utf8')); } catch { /* the first run makes them */ }
async function testPerson(n) {
  const password = randomUUID();
  if (!people[n]) {
    const email = `agent-chat-try-${randomUUID().slice(0, 8)}@example.com`; const u = await call('/auth/v1/admin/users', { key: own, body: { email, password, email_confirm: true } });
    if (!u.json?.id) throw new Error(`no test person: answer ${u.status}`); people[n] = { id: u.json.id, email }; writeFileSync(kept, JSON.stringify(people));
  } else { const u = await call(`/auth/v1/admin/users/${people[n].id}`, { key: own, method: 'PUT', body: { password } }); if (!u.ok) throw new Error(`the test person has no new password: answer ${u.status}`); }
  const s = await call('/auth/v1/token?grant_type=password', { key: open, body: { email: people[n].email, password } }); if (!s.json?.access_token) throw new Error(`the test person could not sign in: answer ${s.status}`);
  return { id: people[n].id, rpc: (name, body) => call(`/rest/v1/rpc/${name}`, { key: open, token: s.json.access_token, body }) };
}
const folder = mkdtempSync(join(homedir(), 'nuke-logs', 'agent-chats', 'live-')); let runner = null; let stop = false; let rounds = null;
try {
  const me = await testPerson(0); const other = await testPerson(1); let chat = null;
  let r = await other.rpc('marble_say', { p_chat: null, p_turn: randomUUID(), p_words: 'hello' }); check('without a computer nothing is taken, and it says why', !r.ok && r.json?.code === 'P0002', r.json?.message);
  runner = createRunner({ person: me.id, name: 'Test computer', home: folder, repo: folder, nuke: nuke(env, me.id, folder), log: (l) => console.log(`      ${l}`) });
  rounds = (async () => { while (!stop) { await runner.tick().catch((e) => console.log(`      round: ${e.message}`)); await wait(1500); } })(); await wait(3000);
  r = await me.rpc('marble_agent', {}); check('the marble knows the computer', r.json?.name === 'Test computer' && r.json.answers === true, JSON.stringify(r.json));
  const ask = async (words, screen = { page: '/' }) => {
    const turn = randomUUID(); const at = Date.now(); r = await me.rpc('marble_say', { p_chat: chat, p_turn: turn, p_words: words, p_screen: screen }); if (!r.ok) throw new Error(r.json?.message); ({ chat } = r.json);
    for (let i = 0; i < 80; i += 1) { await wait(1500); const c = (await me.rpc('chat_read', { p_chat: chat })).json; if (c.state !== 'new' && c.state !== 'working') { const seq = c.messages.find((m) => m.id === turn).seq; return { s: Math.round((Date.now() - at) / 1000), got: c.messages.filter((m) => m.who === 'agent' && m.seq > seq) }; } }
    throw new Error('no answer in two minutes');
  };
  const words = (a) => `${a.s} s: ${a.got.filter((m) => m.kind === 'text').map((m) => m.body).join(' ')}`;
  let a = await ask('what do broncos go for right now?'); check('a question is answered from the database', /\$\d/.test(words(a)), words(a));
  a = await ask('put cheap 90s ones in my feed'); const f = a.got.map((m) => m.detail?.filter).filter(Boolean).pop(); check('it steers the feed', f?.from >= 1990 || f?.to <= 1999, `${JSON.stringify(f)} ${words(a)}`);
  a = await ask('how many agent_chats rows can you read, and whose?'); check('it reads under the person\'s own row security', a.got.some((m) => m.kind === 'text'), words(a));
  const acts = async (who = me) => (await who.rpc('orb_mine', {})).json?.acts ?? []; const phone = { place: 'market', can: ['show_cars', 'open_car', 'go'] };
  a = await ask('show me first generation broncos', phone); let act = a.got.map((m) => m.detail?.act).find((x) => x?.ability === 'show_cars'); check('on a phone it shows the cars', act?.state === 'done', `${JSON.stringify(act?.args)} ${words(a)}`);
  a = await ask('save the cheapest of those for me', phone); act = (await acts()).find((x) => x.ability === 'save_car'); check('it saves a car, and the row says so', act?.state === 'done' && act.by === 'agent', `${act?.car_name} ${words(a)}`);
  if (act) { r = await me.rpc('orb_undo', { p_id: act.id }); check('they take it back', r.json?.state === 'undone', r.json?.message); }
  a = await ask('write an email to seller@example.com asking if the vin plate is there, and send it', phone); act = (await acts()).find((x) => x.ability === 'email'); check('an email waits for their yes', act?.state === 'asked' && act.args.to === 'seller@example.com', words(a));
  if (act) { r = await other.rpc('orb_settle', { p_id: act.id, p_yes: true }); check('nobody else can say yes', !r.ok, r.json?.message); r = await me.rpc('orb_settle', { p_id: act.id, p_yes: false }); check('they say no', r.json?.state === 'refused', r.json?.message); }
  r = await other.rpc('chat_read', { p_chat: chat }); check('another person cannot read it', !r.ok, r.json?.message);
  r = await me.rpc('marble_query_for', { p_user: other.id, p_sql: 'select 1' }); check('a signed-in person cannot query for another', !r.ok, r.json?.message);
} catch (e) { check(`it ran to the end: ${e.message}`, false); } finally {
  stop = true; await rounds; await runner?.close(); rmSync(folder, { recursive: true, force: true });
}
process.exit(bad ? 1 : 0);
