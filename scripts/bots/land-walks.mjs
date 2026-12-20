#!/usr/bin/env node
/**
 * Land finished walks and their reviewed findings in bot_test_runs and bot_findings (read by /admin bot tests).
 *
 *   dotenvx run -- node scripts/bots/land-walks.mjs --in <walk dir> [--apply]
 *
 * Only findings listed in <dir>/reviewed.json land: [{ walk, title, severity, finding_type, page_url, description,
 * proof, steps: [..] }]. A finding needs `proof`: how it was reproduced outside the walk that first saw it. They land as
 * status "confirmed", so the new-finding trigger does not raise an admin alert for something already reviewed.
 * Ids come from the directory name, walk and title, so landing twice changes nothing. Without --apply it prints the rows.
 */
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';

const dir = resolve(process.argv[process.argv.indexOf('--in') + 1]);
const apply = process.argv.includes('--apply');
const uuid = (...parts) => {
  const h = createHash('sha256').update(parts.join('\u0000')).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-5${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20, 32)}`;
};
const URL_ = process.env.SUPABASE_URL ?? process.env.VITE_SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
const rest = async (path, init = {}) => {
  const r = await fetch(`${URL_}/rest/v1/${path}`, { ...init, headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, 'content-type': 'application/json', ...init.headers } });
  if (!r.ok) throw new Error(`${path.split('?')[0]}: ${r.status} ${(await r.text()).slice(0, 300)}`);
  return r.status === 204 || r.status === 201 ? null : r.json();
};

const set = basename(dir);
const walks = readdirSync(dir).filter((d) => existsSync(join(dir, d, 'walk.json'))).map((d) => JSON.parse(readFileSync(join(dir, d, 'walk.json'), 'utf8')));
const reviewed = JSON.parse(readFileSync(join(dir, 'reviewed.json'), 'utf8'));
for (const f of reviewed) {
  if (!f.proof) throw new Error(`"${f.title}" has no proof`);
  if (!walks.some((w) => w.walk === f.walk)) throw new Error(`"${f.title}" names an unknown walk ${f.walk}`);
}
const personas = new Map((await rest('bot_personas?select=id,slug')).map((p) => [p.slug, p.id]));
const runs = walks.map((w) => ({
  id: uuid(set, w.walk), persona_id: personas.get(w.persona), started_at: w.started_at, completed_at: w.completed_at,
  status: w.status, environment: 'production', browser: 'chromium', device_type: w.device,
  pages_visited: new Set(w.steps.map((s) => s.url)).size, actions_performed: w.steps.length,
  errors_encountered: w.page_errors.length + w.failed_requests.length, bugs_found: reviewed.filter((f) => f.walk === w.walk).length,
  execution_log: w.steps, final_summary: w.finish?.left_because ?? w.error ?? null,
  metadata: { scenario: w.scenario, model: w.model, usd: w.usd, finish: w.finish ?? null, set },
}));
const findings = reviewed.map((f) => ({
  id: uuid(set, f.walk, f.title), test_run_id: uuid(set, f.walk), persona_id: runs.find((r) => r.id === uuid(set, f.walk)).persona_id,
  finding_type: f.finding_type, severity: f.severity, title: f.title, description: f.description, page_url: f.page_url,
  reproduction_steps: (f.steps ?? []).map((action, i) => ({ step_number: i + 1, action, expected: '' })), status: 'confirmed', admin_notes: f.proof,
}));
console.log(`${runs.length} runs, ${findings.length} findings`);
if (!apply) { console.log(JSON.stringify(findings, null, 1)); process.exit(0); }
for (const [table, rows] of [['bot_test_runs', runs], ['bot_findings', findings]]) {
  if (rows.length) await rest(`${table}?on_conflict=id`, { method: 'POST', headers: { Prefer: 'resolution=ignore-duplicates,return=minimal' }, body: JSON.stringify(rows) });
}
const landed = await rest(`bot_findings?select=id&id=in.(${findings.map((f) => f.id).join(',')})`);
console.log(`in the table now: ${landed.length} of ${findings.length} findings`);
