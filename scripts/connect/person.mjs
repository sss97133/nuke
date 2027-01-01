// The sign-in half of the live walks: a test person registers an app, signs in, approves and gets its token, as an assistant would.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { PROJECT_URL } from '../doubts/db.mjs';

const { env } = process;
export const url = env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL;
export const site = env.NUKE_SITE ?? 'https://nuke.ag';
export const mcp = env.NUKE_MCP ?? `${site}/mcp`;
const own = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY;
export const timeout = () => AbortSignal.timeout(30_000);

export async function rest(path, { method = 'GET', body, prefer } = {}) {
  const res = await fetch(`${url}${path}`, { method, headers: { apikey: own, Authorization: `Bearer ${own}`, 'content-type': 'application/json', ...(prefer ? { Prefer: prefer } : {}) }, body: body ? JSON.stringify(body) : undefined, signal: timeout() });
  const text = await res.text(); let json; try { json = JSON.parse(text); } catch { json = null; }
  return { ok: res.ok, status: res.status, json, text };
}

export const people = JSON.parse(readFileSync(join(homedir(), 'nuke-logs', 'agent-chats', 'test-people.json'), 'utf8'));
const back = 'http://localhost:8976/callback';
const form = (path, fields, headers = {}) => fetch(`${site}${path}`, { method: 'POST', redirect: 'manual', headers: { 'content-type': 'application/x-www-form-urlencoded', ...headers }, body: new URLSearchParams(fields), signal: timeout() });

/** What an assistant and its person do between them. Returns an access token. */
export async function connect(person, scope) {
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
  return { token: t.access_token, scope: t.scope, consent, password };
}

/** The same person on nuke.ag itself: one write with their own session, under the rules the website's writes meet. */
export async function asPerson(person, password, path, body) {
  const key = env.VITE_SUPABASE_PUBLISHABLE_KEY ?? env.VITE_SUPABASE_ANON_KEY;
  const call = (to, bearer, sent) => fetch(`${url}${to}`, { method: 'POST', headers: { apikey: key, Authorization: `Bearer ${bearer}`, 'content-type': 'application/json', Prefer: 'return=minimal' }, body: JSON.stringify(sent), signal: timeout() });
  const session = await (await call('/auth/v1/token?grant_type=password', key, { email: person.email, password })).json(); if (!session.access_token) throw new Error('the person could not sign in');
  const res = await call(path, session.access_token, body); return { status: res.status, text: await res.text() };
}
