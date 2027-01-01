// The whole way on the live system: a signed-in person writes on a car's page, this computer answers, and the person reads it.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/try-live.mjs [car]      exits 1 when a step is not as it should be
// Two people made for this stay between runs (removing an account reads 73 million photo rows per unindexed key, which the API gives up on); each run
// gives them a new password, and no mail is sent. Uses the small model and a folder of its own, so it can run beside the program that answers the owner.
// Costs a few thousand tokens.
import { randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { PROJECT_URL } from '../doubts/db.mjs';
import { nuke } from './nuke.mjs';
import { createRunner } from './runner.mjs';

const { env } = process; const url = env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL; const own = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY; const open = env.VITE_SUPABASE_ANON_KEY ?? env.SUPABASE_ANON_KEY;
const car = process.argv[2] ?? 'e08bf694-970f-4cbe-8a74-8715158a0f2e'; const wait = (ms) => new Promise((r) => { setTimeout(r, ms); }); let bad = 0;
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
  const me = await testPerson(0); const other = await testPerson(1); const say = (body) => me.rpc('chat_say', { p_vehicle_id: car, p_chat: null, p_turn: randomUUID(), ...body });
  let r = await other.rpc('chat_say', { p_vehicle_id: car, p_chat: null, p_turn: randomUUID(), p_words: 'hello' }); check('without a computer nothing is taken, and it says why', !r.ok && r.json?.code === 'P0002', r.json?.message);
  runner = createRunner({ person: me.id, name: 'Test computer', home: folder, repo: folder, nuke: nuke(env, me.id, folder), model: 'claude-haiku-5-5', log: (l) => console.log(`      ${l}`) });
  rounds = (async () => { while (!stop) { await runner.tick().catch((e) => console.log(`      round: ${e.message}`)); await wait(1500); } })(); await wait(4000);
  r = await me.rpc('vehicle_chats', { p_vehicle_id: car }); check('the car knows the computer', r.json?.computer?.name === 'Test computer' && r.json.computer.answers === true, JSON.stringify(r.json?.computer ?? null)); const before = r.json?.chats?.length;
  const turn = randomUUID(); const at = Date.now();
  r = await say({ p_turn: turn, p_words: 'Test. Look up one row of the table vehicles for this car, then run in Bash: sleep 25. After that tell me its model year in five words or fewer.' }); const { chat } = r.json; check('a message opens a chat', r.ok && chat && r.json.again === false);
  r = await me.rpc('vehicle_chats', { p_vehicle_id: car }); check('it is listed on the car', r.json?.chats?.length === before + 1);
  r = await say({ p_turn: turn, p_words: 'Test.' }); check('the same message sent twice is one message', r.json?.again === true && r.json.chat === chat);
  const see = async () => (await me.rpc('chat_read', { p_chat: chat })).json; const until = async (is, s = 180) => { for (let i = 0; i < s; i += 2) { const c = await see(); if (is(c)) return c; await wait(2000); } return see(); };
  let c = await until((x) => x.state === 'working' && x.messages.some((m) => m.kind === 'step')); check('the agent has it and shows what it does', c.state === 'working' && c.messages[0].taken === true, `${Math.round((Date.now() - at) / 1000)} s: ${c.doing ?? c.messages.at(-1).body}`);
  await say({ p_chat: chat, p_words: 'One more thing: end your answer with the word blueberry.' });
  c = await until((x) => x.state === 'resting'); const said = c.messages.filter((m) => m.who === 'agent' && m.kind === 'text').map((m) => m.body).join(' '); check('it answers, and the message sent meanwhile is in the answer', /19\d\d/.test(said) && /blueberry/i.test(said), `${Math.round((Date.now() - at) / 1000)} s: ${said}`);
  check('it counts what it wrote', (await see()).tokens_out > 0, `${(await see()).tokens_out} tokens`);
  await say({ p_chat: chat, p_words: 'Use the ask tool to ask me which colour I want, with the choices red and green. Then end your turn.' }); c = await until((x) => x.state === 'waiting' || x.messages.some((m) => m.kind === 'question'));
  const q = c.messages.find((m) => m.kind === 'question'); check('a question comes with its choices', q?.detail?.choices?.length === 2, q?.body); await until((x) => x.state !== 'working');
  await say({ p_chat: chat, p_words: 'green', p_answers: q?.id }); c = await until((x) => x.state === 'resting'); check('the answer reaches it', c.state === 'resting' && c.messages.at(-1).who === 'agent', c.messages.at(-1).body);
  await say({ p_chat: chat, p_words: 'Email seller@example.com for me: ask whether the VIN plate is still on the car.' }); c = await until((x) => x.messages.some((m) => m.detail?.act)); const mail = c.messages.find((m) => m.detail?.act)?.detail.act;
  check('an email it writes in the car\'s chat waits for a yes', mail?.ability === 'email' && mail.state === 'asked' && mail.args?.to === 'seller@example.com', mail?.args?.subject); await until((x) => x.state === 'resting');
  if (mail) { r = await me.rpc('orb_settle', { p_id: mail.id, p_yes: false }); check('and they can say no', r.json?.state === 'refused', r.json?.message); }
  await say({ p_chat: chat, p_words: 'Write the word fine into a file note.txt, show it to me with show_file, then run in Bash: sleep 60' }); c = await until((x) => x.messages.some((m) => m.kind === 'file')); const f = c.messages.find((m) => m.kind === 'file'); check('a file it made is there', f?.detail?.path?.startsWith(`${me.id}/chats/${chat}/`), f?.detail?.name);
  await wait(4000); r = await me.rpc('chat_keep_working', { p_chat: chat, p_on: false }); const stopped = Date.now(); c = await until((x) => x.state === 'resting', 60); check('stop stops it', c.state === 'resting' && c.messages.at(-1).body === 'Stopped', `${Math.round((Date.now() - stopped) / 1000)} s`);
  r = await other.rpc('chat_read', { p_chat: chat }); check('another person cannot read it', !r.ok, r.json?.message); r = await other.rpc('vehicle_chats', { p_vehicle_id: car, p_all: true }); check('nor see it on the car', r.json?.chats?.length === 0);
  r = await other.rpc('chat_say', { p_vehicle_id: car, p_chat: chat, p_turn: randomUUID(), p_words: 'x' }); check('nor write in it', !r.ok, r.json?.message); r = await call('/rest/v1/rpc/chat_read', { key: open, body: { p_chat: chat } }); check('nobody signed out can', r.status === 401 || r.status === 403, `answer ${r.status}`);
  if (f) { r = await call(`/storage/v1/object/authenticated/user-documents/${f.detail.path}`, { key: open, method: 'GET' }); check('nor open the file', !r.ok, `answer ${r.status}`); await call(`/storage/v1/object/user-documents/${f.detail.path}`, { key: own, method: 'DELETE' }); }
} catch (e) { check(`it ran to the end: ${e.message}`, false); } finally {
  stop = true; await rounds; await runner?.close(); rmSync(folder, { recursive: true, force: true });
}
process.exit(bad ? 1 : 0);
