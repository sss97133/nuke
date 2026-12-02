#!/usr/bin/env node
// Scan the iOS app's SwiftUI sources into registry rows and check them against rules.json.
//
//   node scripts/ui-registry/scan.mjs --full                      # every Swift file under the app's Sources/
//   node scripts/ui-registry/scan.mjs --changed [--base origin/main]   # only files changed vs the base (git diff)
//   options: --check            print violations (default when --changed)
//            --summary          counts by role/style and violations by rule
//            --json | --ndjson  emit control rows
//            --sql              emit an upsert script for ui_registry.controls (to run by the deploy path, never by hand)
//            --rules-sql        emit the INSERT that seeds ui_registry.rules from rules.json
//            --root <dir>       repo root (default: this checkout)
//            --commit <sha>     commit stamped on rows (default: git rev-parse HEAD)
//            --strict           exit 1 when there are violations (default exit 0: non-blocking)
//            --include-debug    also scan Sources/NukeCapture/Debug (excluded by default, like the inventory)
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { scanSwift } from './swift-scan.mjs';
import { loadRules, violationsFor, rulesSeedSql, sqlQuote } from './rules.mjs';

export const SOURCES_REL = 'apps/nuke-capture-ios/Sources/NukeCapture';

function git(root, args) { return execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 1 << 28 }); }

export function listSwift(root, { includeDebug = false } = {}) {
  const base = path.join(root, SOURCES_REL); const out = [];
  const walk = (d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else if (e.name.endsWith('.swift')) out.push(path.relative(root, p)); } };
  if (fs.existsSync(base)) walk(base);
  return out.filter(f => includeDebug || !f.startsWith(`${SOURCES_REL}/Debug/`)).sort();
}

export function changedSwift(root, base, { includeDebug = false } = {}) {
  const names = git(root, ['diff', '--name-only', '--diff-filter=d', `${base}...HEAD`, '--', SOURCES_REL]).split('\n').filter(Boolean);
  const dirty = git(root, ['diff', '--name-only', '--diff-filter=d', 'HEAD', '--', SOURCES_REL]).split('\n').filter(Boolean);
  return [...new Set([...names, ...dirty])].filter(f => f.endsWith('.swift') && (includeDebug || !f.startsWith(`${SOURCES_REL}/Debug/`)) && fs.existsSync(path.join(root, f))).sort();
}

// added line ranges per file from `git diff -U0`
export function addedLines(root, base, files) {
  const res = new Map();
  if (!files.length) return res;
  const text = git(root, ['diff', '-U0', `${base}...HEAD`, '--', ...files]) + git(root, ['diff', '-U0', 'HEAD', '--', ...files]);
  let cur = null;
  for (const l of text.split('\n')) {
    const f = /^\+\+\+ b\/(.*)$/.exec(l); if (f) { cur = f[1]; if (!res.has(cur)) res.set(cur, []); continue; }
    const h = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/.exec(l);
    if (h && cur) { const s = +h[1], n = h[2] === undefined ? 1 : +h[2]; if (n > 0) res.get(cur).push([s, s + n - 1]); }
  }
  return res;
}

export function scanFiles(root, files) {
  const rows = [];
  for (const f of files) rows.push(...scanSwift(fs.readFileSync(path.join(root, f), 'utf8'), f));
  return rows;
}

export function check(rows, rules) {
  const v = [];
  for (const c of rows) for (const x of violationsFor(c, rules)) v.push({ ...x, control: c });
  return v;
}

function controlsSql(rows, commit) {
  const cols = ['control_key', 'screen', 'role', 'kind', 'component', 'style', 'label', 'symbol', 'placement', 'context', 'file', 'line', 'end_line', 'meta', 'commit_sha'];
  const val = (c) => [sqlQuote(c.control_key), sqlQuote(c.screen), sqlQuote(c.role), sqlQuote(c.kind), sqlQuote(c.component), sqlQuote(c.style), sqlQuote(c.label), sqlQuote(c.symbol), sqlQuote(c.placement),
    `ARRAY[${c.context.map(sqlQuote).join(', ')}]::text[]`, sqlQuote(c.file), c.line, c.end_line, `${sqlQuote(JSON.stringify(c.meta))}::jsonb`, sqlQuote(commit)].join(', ');
  const out = ['BEGIN;'];
  for (let i = 0; i < rows.length; i += 200) {
    out.push(`INSERT INTO ui_registry.controls (${cols.join(', ')}) VALUES\n${rows.slice(i, i + 200).map(c => `  (${val(c)})`).join(',\n')}\nON CONFLICT (control_key) DO UPDATE SET screen = EXCLUDED.screen, style = EXCLUDED.style, label = EXCLUDED.label, symbol = EXCLUDED.symbol, placement = EXCLUDED.placement, context = EXCLUDED.context, line = EXCLUDED.line, end_line = EXCLUDED.end_line, meta = EXCLUDED.meta, commit_sha = EXCLUDED.commit_sha, last_seen = now(), removed_at = NULL;`);
  }
  out.push('COMMIT;');
  return out.join('\n');
}

function summarize(rows, violations) {
  const lines = [`controls: ${rows.length} in ${new Set(rows.map(r => r.file)).size} files`];
  const byRole = new Map();
  for (const r of rows) { const m = byRole.get(r.role) || new Map(); m.set(r.style, (m.get(r.style) || 0) + 1); byRole.set(r.role, m); }
  lines.push('', 'role (controls) -> style counts');
  for (const [role, m] of [...byRole].sort((a, b) => [...b[1].values()].reduce((x, y) => x + y, 0) - [...a[1].values()].reduce((x, y) => x + y, 0))) {
    const tot = [...m.values()].reduce((x, y) => x + y, 0);
    lines.push(`  ${role} (${tot}): ${[...m].sort((a, b) => b[1] - a[1]).map(([s, n]) => `${s}=${n}`).join(', ')}`);
  }
  lines.push('', `violations: ${violations.length}`);
  const byRule = new Map();
  for (const v of violations) { const m = byRule.get(v.rule_id) || { n: 0, sev: v.severity }; m.n++; byRule.set(v.rule_id, m); }
  for (const [id, m] of [...byRule].sort((a, b) => b[1].n - a[1].n)) lines.push(`  ${id} [${m.sev}]: ${m.n}`);
  return lines.join('\n');
}

export function main(argv) {
  const a = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const t = argv[i];
    if (t.startsWith('--')) { const k = t.slice(2); if (['root', 'base', 'commit'].includes(k)) a[k] = argv[++i]; else a[k] = true; } else a._.push(t);
  }
  const root = path.resolve(a.root || fileURLToPath(new URL('../..', import.meta.url)));
  const rules = loadRules();
  if (a['rules-sql']) { console.log(rulesSeedSql(rules)); return 0; }
  const base = a.base || 'origin/main';
  let files, added = null;
  if (a.changed) { files = changedSwift(root, base, { includeDebug: !!a['include-debug'] }); added = addedLines(root, base, files); }
  else files = listSwift(root, { includeDebug: !!a['include-debug'] });
  let commit = a.commit; if (!commit) { try { commit = git(root, ['rev-parse', 'HEAD']).trim(); } catch { commit = 'unknown'; } }
  const rows = scanFiles(root, files).map(r => ({ ...r, commit_sha: commit }));
  const violations = check(rows, rules);

  if (a.json) { console.log(JSON.stringify(rows, null, 1)); return 0; }
  if (a.ndjson) { for (const r of rows) console.log(JSON.stringify(r)); return 0; }
  if (a.sql) { console.log(controlsSql(rows, commit)); return 0; }
  if (a.summary) { console.log(summarize(rows, violations)); return a.strict && violations.length ? 1 : 0; }

  // default report (--check): for --changed, split violations on added lines from those already in the touched files
  const isNew = (v) => !added || (added.get(v.control.file) || []).some(([s, e]) => v.control.line <= e && v.control.end_line >= s);
  const fresh = violations.filter(isNew), old = violations.filter(v => !isNew(v));
  console.log(`ui-registry: scanned ${files.length} Swift file(s), ${rows.length} controls, ${violations.length} rule violation(s)${a.changed ? ` (${fresh.length} on lines this change adds)` : ''}`);
  const show = (list, title) => {
    if (!list.length) return;
    console.log(`\n${title}`);
    for (const v of list.sort((x, y) => (x.control.file + String(x.control.line).padStart(6)).localeCompare(y.control.file + String(y.control.line).padStart(6)))) {
      console.log(`  [${v.severity}] ${v.control.file.replace(`${SOURCES_REL}/`, '')}:${v.control.line} ${v.rule_id} (${v.control.kind}${v.control.label ? ` "${v.control.label}"` : ''}${v.control.symbol ? ` ${v.control.symbol}` : ''}): ${v.reason}`);
    }
  };
  show(fresh, a.changed ? 'On lines this change adds (fix these):' : 'Violations:');
  if (a.changed) show(old, 'Already present in files this change touches (not caused by it):');
  if (!violations.length) console.log('No violations.');
  return a.strict && fresh.length ? 1 : 0;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) process.exitCode = main(process.argv.slice(2));
