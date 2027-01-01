// A new person connects their own AI, the whole way on the live system: register the app, sign in, approve, call tools, and be refused on someone else's car.
//   scripts/connect/try-connect.sh      exits 1 when a step is not as it should be
// The two test people are those of scripts/agent-chats/try-live.mjs. No token or password is printed. No model is called.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { PROJECT_URL } from '../doubts/db.mjs';

const { env } = process; const url = env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL; const site = env.NUKE_SITE ?? 'https://nuke.ag';
const mcp = env.NUKE_MCP ?? `${site}/mcp`;
const own = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY;
let bad = 0;
const check = (name, ok, note = '') => { if (!ok) bad += 1; console.log(`${ok ? 'ok   ' : 'WRONG'} ${name}${note ? `   ${String(note).replace(/\s+/g, ' ').slice(0, 260)}` : ''}`); };
const timeout = () => AbortSignal.timeout(30_000);

async function rest(path, { method = 'GET', body, prefer } = {}) {
  const res = await fetch(`${url}${path}`, { method, headers: { apikey: own, Authorization: `Bearer ${own}`, 'content-type': 'application/json', ...(prefer ? { Prefer: prefer } : {}) }, body: body ? JSON.stringify(body) : undefined, signal: timeout() });
  const text = await res.text(); let json; try { json = JSON.parse(text); } catch { json = null; }
  return { ok: res.ok, status: res.status, json, text };
}

const people = JSON.parse(readFileSync(join(homedir(), 'nuke-logs', 'agent-chats', 'test-people.json'), 'utf8'));
const back = 'http://localhost:8976/callback';
const form = (path, fields, headers = {}) => fetch(`${site}${path}`, { method: 'POST', redirect: 'manual', headers: { 'content-type': 'application/x-www-form-urlencoded', ...headers }, body: new URLSearchParams(fields), signal: timeout() });

/** What an assistant and its person do between them. Returns an access token. */
async function connect(person, scope) {
  const password = randomUUID();
  const set = await rest(`/auth/v1/admin/users/${person.id}`, { method: 'PUT', body: { password } }); if (!set.ok) throw new Error(`no password: ${set.status}`);
  const reg = await fetch(`${site}/oauth/register`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ client_name: 'Nuke connect test', redirect_uris: [back], ...(scope ? { scope } : {}) }), signal: timeout() });
  const client = await reg.json(); if (!client.client_id) throw new Error(`register: ${reg.status} ${JSON.stringify(client)}`);
  const verifier = randomBytes(32).toString('base64url'); const challenge = createHash('sha256').update(verifier).digest('base64url');
  const params = { client_id: client.client_id, redirect_uri: back, state: 's', code_challenge: challenge, code_challenge_method: 'S256', ...(scope ? { scope } : {}) };
  const page = await fetch(`${site}/oauth/authorize?${new URLSearchParams({ response_type: 'code', ...params })}`, { signal: timeout() }); if (!page.ok) throw new Error(`sign-in page: ${page.status}`);
  const login = await form('/oauth/login', { oauth_params: encodeURIComponent(JSON.stringify(params)), method: 'password', email: person.email, password }); const consent = await login.text();
  // The approval page finishes with a script: the session and the sign-in stand in it as JSON strings.
  const inPage = (re) => { const m = consent.match(re)?.[1]; return m ? JSON.parse(m) : ''; };
  const done = await form('/oauth/callback-finish', { consent: 'approve', session: inPage(/session: ("(?:[^"\\]|\\.)*")/), access_token: inPage(/access_token = ("(?:[^"\\]|\\.)*")/) }, { origin: site });
  const finished = await done.json().catch(() => ({}));
  const code = new URL(finished.redirect ?? done.headers.get('location') ?? 'http://x/').searchParams.get('code');
  if (!code) throw new Error(`no code: login ${login.status}, finish ${done.status} ${finished.error ?? ''}`);
  const tok = await form('/oauth/token', { grant_type: 'authorization_code', code, redirect_uri: back, client_id: client.client_id, code_verifier: verifier }); const t = await tok.json();
  if (!t.access_token) throw new Error(`no token: ${tok.status} ${t.error}`);
  return { token: t.access_token, scope: t.scope, consent };
}

let n = 0;
async function rpc(token, method, params) {
  const res = await fetch(mcp, { method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify({ jsonrpc: '2.0', id: ++n, method, params }), signal: AbortSignal.timeout(60_000) });
  const text = await res.text(); const line = text.split('\n').find((l) => l.startsWith('data: ')); let json; try { json = JSON.parse(line ? line.slice(6) : text); } catch { json = null; }
  return { status: res.status, json };
}
async function tool(token, name, args = {}) {
  const r = await rpc(token, 'tools/call', { name, arguments: args });
  const words = r.json?.result?.content?.[0]?.text ?? r.json?.error?.message ?? ''; let data; try { data = JSON.parse(words); } catch { data = null; }
  return { ok: r.status === 200 && !r.json?.error && !r.json?.result?.isError, status: r.status, words, data };
}

try {
  const [me, other] = people;
  const scopes = (await (await fetch(`${site}/.well-known/oauth-protected-resource`, { signal: timeout() })).json()).scopes_supported;
  const [a, b] = await Promise.all([connect(me, scopes.join(' ')), connect(other)]);
  check('a person signs in and approves', !!a.token, `granted: ${a.scope}`);
  check('an assistant that names no permissions can still write', /write:observations/.test(b.scope ?? ''), `granted: ${b.scope}`);
  check('the approval page says it in words', /will be able to/.test(a.consent) && !/No filing, payment or SQL/.test(a.consent));

  const names = ((await rpc(a.token, 'tools/list', {})).json?.result?.tools ?? []).map((t) => t.name);
  check('the assistant can find the person\'s cars', names.includes('my_garage') && (await tool(a.token, 'my_garage')).ok, `${names.length} tools listed`);
  check('the assistant can add a car of theirs', names.includes('add_my_car'));

  check('every tool the person is shown is one they can use', names.length > 0 && names.length < 30 && !names.includes('search_vehicles'), names.join(' '));
  const start = async (who) => (await tool(who.token, 'add_my_car', { car: '1978 Ford Bronco' }));
  const [s1, s2] = await Promise.all([start(a), start(b)]); const mine = s1.data?.vehicle_id; const theirs = s2.data?.vehicle_id;
  check('a car is started, or found again, as theirs', ['started', 'yours'].includes(s1.data?.status) && !!mine, s1.words);
  check('two people who say the same car have two cars', !!theirs && mine !== theirs, s2.words);
  const garage = await tool(a.token, 'my_garage');
  check('their garage holds their car and not the other', garage.words.includes(mine ?? '-') && !garage.words.includes(theirs ?? '-'), garage.words);
  // `write` is not in what an app gets by default, so this one may file facts but not change cars through the API. No such car exists.
  const gone = await fetch(`${url}/functions/v1/api-v1-vehicles/${randomUUID()}`, { method: 'DELETE', headers: { 'X-API-Key': b.token }, signal: timeout() });
  check('an app without the write permission cannot archive a car through the API', gone.status === 403, `${gone.status} ${await gone.text()}`);
  const photosOn = async (id) => (await rest(`/rest/v1/vehicle_images?vehicle_id=eq.${id}&select=id`)).json?.length;
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
  // nuke-mcp files with add_car_fact and add_car_photos; mcp-connector, until nuke.ag/mcp moves, with these two older names.
  const rebuilt = names.includes('add_car_fact'); const FACT = rebuilt ? 'add_car_fact' : 'submit_observation'; const PHOTO = rebuilt ? 'add_car_photos' : 'ingest_photos';
  const fact = (id) => rebuilt ? { vehicle_id: id, kind: 'condition', text: `connect test ${randomUUID()}: no rust on the floors` }
    : { vehicle_id: id, kind: 'condition', content_text: 'connect test: no rust on the floors', source_identifier: `connect-test-${randomUUID()}` };
  const photo = (id) => rebuilt ? { vehicle_id: id, photos: [{ url: `${site}/apple-touch-icon.png?connect-test=${randomUUID()}` }] } : { vehicle_id: id, images: [{ base64: png, filename: 'connect-test.png' }] };
  const landed = (p) => p.ok && (p.data?.uploaded ?? p.data?.saved ?? 0) > 0;
  if (mine) {
    const [f, p, none] = await Promise.all([tool(a.token, FACT, fact(mine)), tool(a.token, PHOTO, photo(mine)), tool(null, FACT, fact(mine))]);
    check('a fact lands on their own car', f.ok, f.words); check('a photo lands on their own car', landed(p), p.words);
    check('without signing in nothing is written', !none.ok, `${none.status} ${none.words}`);
    const now = await tool(a.token, 'my_garage');
    // The old tool takes a source and keeps it only as a note; the rebuilt one has no such argument, so it may also refuse.
    const posing = await tool(a.token, FACT, { ...fact(mine), source_slug: 'iphoto' });
    const row = posing.data?.observation_id ? (await rest(`/rest/v1/vehicle_observations?id=eq.${posing.data.observation_id}&select=structured_data,observation_sources(slug)`)).json?.[0] : null;
    check('an assistant cannot file under a more trusted source', (rebuilt && !posing.ok) || (row?.observation_sources?.slug === 'agent-submission' && (rebuilt || row.structured_data?.claimed_source === 'iphoto')), row ? `filed under ${row.observation_sources?.slug}` : posing.words);
    check('the photo shows in their garage', (now.data?.cars ?? []).find((c) => c.vehicle_id === mine)?.my_photos > 0, now.words);
  } else check('the person has a car to write to', false);
  if (theirs) {
    const before = await photosOn(theirs); const p = await tool(a.token, PHOTO, photo(theirs)); const f = await tool(a.token, FACT, fact(theirs)); const after = await photosOn(theirs);
    check("a photo does not land on another person's car", p.data?.vehicle_matched !== true && before !== undefined && before === after, `${before} photos before, ${after} after; ${p.data?.vehicle_refused ?? p.words}`);
    if (rebuilt) check("nor does a fact", !f.ok, f.words);
  }
} catch (e) { check(`it ran to the end: ${e.message}`, false); }
process.exit(bad ? 1 : 0);
