#!/usr/bin/env node
// Does every database function the code calls exist on production, with arguments it accepts?
// A call to a missing name, or with arguments no overload takes, would fail with 404. On 2026-12-24 one missing name,
// called about 1,350 times a day, also stalled the API in bursts (#5496).
//
//   node scripts/ci/rpc-name-check.mjs [--live rows.json] [--write-accepted FILE]
//
// Reads RPC_SQL through db-transport.mjs, or its rows from --live. Exit 0 = nothing new, 1 = a call that is not in
// rpc-name-accepted.tsv would fail, 2 = the check could not run. Names built at runtime are listed and never fail.
// Not covered: test and fixture files, edge functions deployed without source here, calls made from SQL.
import { readFileSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { scan } from './rpc-scan.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url)), ROOT = path.join(HERE, '../..');
const DIRS = ['supabase/functions', 'nuke_frontend/src', 'nuke_frontend/api', 'apps/nuke-capture-ios'];
const SOURCE = /\.(ts|tsx|js|jsx|mjs|swift)$/;
const NOT_SHIPPED = /\.(test|spec|contract|fixture)\.|_test\.|\/(__tests__|__fixtures__|fixtures|tests?|Tests|UnitTests|UITests|Debug)\/|\/fake[A-Z]/;
export const shipped = (f) => SOURCE.test(f) && !NOT_SHIPPED.test(f);

// One row per overload that could answer a call. Procedures count as existing; trigger functions cannot be called.
export const RPC_SQL = `begin read only; set local statement_timeout = '10s'; set local search_path = '';
  select p.proname as name, coalesce(p.proargnames, '{}') as argnames, p.proargmodes::text[] as modes,
         p.pronargs::int as nargs, p.pronargdefaults::int as ndefaults
    from pg_catalog.pg_proc p
   where p.pronamespace = 'public'::pg_catalog.regnamespace and p.prokind in ('f', 'p')
     and p.prorettype is distinct from 'pg_catalog.trigger'::pg_catalog.regtype;
  commit;`;

export function catalog(rows) {
  const live = new Map();
  for (const r of rows) {
    const inputs = (r.modes ? r.argnames.filter((_, i) => 'ibv'.includes(r.modes[i])) : r.argnames).slice(0, r.nargs);
    const o = { inputs, required: inputs.slice(0, r.nargs - r.ndefaults), unnamed: inputs.length < r.nargs || inputs.includes('') };
    live.set(r.name, [...(live.get(r.name) ?? []), o]);
  }
  return live;
}

// calls: scan()'s, with `file`. -> Map key -> {key, why, sites}. The key is the name, or name(arguments) for a mismatch.
export function judge(calls, live) {
  const bad = new Map();
  const add = (key, why, c) => { const b = bad.get(key) ?? { key, why, sites: [] }; b.sites.push(`${c.file}:${c.line}`); bad.set(key, b); };
  for (const c of calls) {
    const o = live.get(c.name);
    if (!o) { add(c.name, 'call would fail: no such function', c); continue; }
    // An overload with an unnamed argument takes the whole body, so names prove nothing there.
    if (!c.args || o.some((x) => x.unnamed || (c.args.every((a) => x.inputs.includes(a)) && x.required.every((a) => c.args.includes(a))))) continue;
    const takes = o.map((x) => `(${x.inputs.map((a) => (x.required.includes(a) ? a : `${a}?`)).join(', ')})`).join(' or ');
    add(`${c.name}(${[...c.args].sort().join(',')})`, `call would fail: no overload takes these arguments; it takes ${takes}`, c);
  }
  return bad;
}

export function parseAccepted(text) {
  const map = new Map();
  for (const l of text.split('\n')) {
    if (!l.trim() || l.startsWith('#')) continue;
    const [key, reason] = l.split('\t');
    if (!reason?.trim()) throw new Error(`no reason given in the accepted list: ${key}`);
    map.set(key, reason.trim());
  }
  return map;
}

async function main(argv) {
  const at = (k) => (argv.includes(k) ? argv[argv.indexOf(k) + 1] : null);
  const git = spawnSync('git', ['ls-files', '-z', ...DIRS], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (git.status !== 0) throw new Error('git ls-files failed');
  const files = git.stdout.split('\0').filter(shipped), calls = [], runtime = [];
  for (const file of files) {
    const s = scan(readFileSync(path.join(ROOT, file), 'utf8'), file.endsWith('.swift') ? 'swift' : 'ts');
    calls.push(...s.calls.map((c) => ({ ...c, file })));
    runtime.push(...s.runtime.map((r) => ({ ...r, file })));
  }
  let rows;
  if (at('--live')) rows = JSON.parse(readFileSync(at('--live'), 'utf8'));
  else {
    const { dbRows, closeDb } = await import('./db-transport.mjs');
    try { rows = await dbRows(RPC_SQL); } finally { await closeDb(); }
  }
  // An empty or partial read, or a scan that found nothing, must not look like a clean one.
  if (!Array.isArray(rows) || rows.length < 1000 || rows.some((r) => !r.name || !Array.isArray(r.argnames))) throw new Error('the live read did not return the function list');
  for (const d of DIRS) if (d !== 'nuke_frontend/api' && !calls.some((c) => c.file.startsWith(`${d}/`))) throw new Error(`found no calls in ${d}`);

  const bad = judge(calls, catalog(rows));
  const accepted = parseAccepted(readFileSync(path.join(HERE, 'rpc-name-accepted.tsv'), 'utf8'));
  const fresh = [...bad.values()].filter((b) => !accepted.has(b.key));
  console.log(`files ${files.length}; calls ${calls.length} to ${new Set(calls.map((c) => c.name)).size} names; arguments written out in ${calls.filter((c) => c.args).length}; live functions ${rows.length}`);
  console.log(`names built at runtime, not checked: ${runtime.length}`);
  for (const r of runtime) console.log(`  ${r.file}:${r.line}  ${r.expr}`);
  console.log(`already accepted: ${bad.size - fresh.length}`);
  const gone = [...accepted.keys()].filter((k) => !bad.has(k));
  if (gone.length) console.log(`accepted but no longer a problem, remove from the list: ${gone.join(' ')}`);
  console.log(`NEW: ${fresh.length}`);
  for (const b of fresh) console.log(`  ${b.key}  ${b.why}\n    ${b.sites.join('\n    ')}`);
  if (fresh.length) console.log('Fix the call, or add the migration that creates the function. If the call must stay, add a line with its reason to scripts/ci/rpc-name-accepted.tsv.');
  if (at('--write-accepted')) writeFileSync(at('--write-accepted'), [...bad.keys()].sort().map((k) => `${k}\t${accepted.get(k) ?? ''}\n`).join(''));
  return fresh.length ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).then((c) => { process.exitCode = c; }, (e) => { console.error(`rpc-name-check: ${e.message}`); process.exitCode = 2; });
}
