#!/usr/bin/env node
// Which files a database contract reads: itself, what it names, and what those name in turn. Two things rest on that list
// (scripts/ci/run-db-contracts.sh):
//   - A contract runs in a folder of its own that holds only these files. One that reads a file nobody can see it name fails there, on the
//     pull request that adds it, so the list stays true without anybody keeping it.
//   - A pull request runs the contracts that read a file it changes. The others cannot come out differently; main and the daily run do all.
// A contract that reads files by pattern (`cat supabase/migrations/*.sql`) runs in the checkout, and whenever a file under that folder changes.
//
//   node scripts/ci/contract-files.mjs <folder> [--changed <ref>] < contracts
//     makes the folders under <folder> and prints `<contract><tab><folder to run it in>` for each contract to run.
import { execFileSync } from 'node:child_process';
import { copyFileSync, linkSync, mkdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const NAME = /[A-Za-z0-9_@.\/-]*[A-Za-z0-9_@-]\.[A-Za-z0-9]{1,5}(?![A-Za-z0-9_])/g;
const PATTERN = /((?:supabase|scripts|nuke_frontend|apps|docs)\/(?:[\w.-]+\/)*)[\w.-]*[*?]/g;
const PY_IMPORT = /^\s*(?:from|import)\s+([A-Za-z_]\w*)/gm;
const WORKFLOW = '.github/workflows/frontend-tests.yml';
// A change of one of these can change any result.
const RUNNER = new Set(['scripts/ci/run-db-contracts.sh', 'scripts/ci/contract-files.mjs', 'scripts/ci/db-contracts-skip.txt', WORKFLOW]);
const git = (...args) => execFileSync('git', args, { encoding: 'utf8', maxBuffer: 1 << 28 });
const list = (...args) => git(...args).split('\0').filter(Boolean);
// What of the workflow reaches a result here: what stands above its jobs, this job, and the contracts that other jobs name (those run there).
export const ofWorkflow = (yml) => [yml.split(/^jobs:$/m)[0], yml.match(/^  db-contracts:\n(?:(?:    .*)?\n)*/m)?.[0], ...(yml.match(/test_\w+\.sql/g) ?? []).sort()].join('\n');

// What one file names: files (paths from the root of the repository, or from the file's own folder) and folders it reads by pattern.
export function named(file, text, files) {
  const dir = path.posix.dirname(file);
  const out = { files: new Set(), folders: new Set() };
  // A migration is applied, not run: it reads no file, and the ones it names are in its comments.
  if (/^supabase\/migrations\//.test(file) || !/\.(sql|m?js|ts|py|sh)$/.test(file)) return out;
  const said = file.endsWith('.sql') ? text.replace(/^\s*--.*$/gm, '') : text;
  const add = (p) => { if (files.has(p) && p !== file) out.files.add(p); };
  for (const [t] of said.matchAll(NAME)) {
    add(path.posix.join(dir, t));
    for (let at = 0; at >= 0; at = t.indexOf('/', at) + 1 || -1) add(path.posix.normalize(t.slice(at)));  // "$root/scripts/x.py" too
  }
  if (file.endsWith('.py')) for (const [, m] of said.matchAll(PY_IMPORT)) add(`${dir}/${m}.py`);
  for (const [, f] of said.matchAll(PATTERN)) out.folders.add(f);
  return out;
}

export function reads(contract, files, text) {
  const all = new Set([`supabase/sql/${contract}`]), folders = new Set();
  for (const f of all) {
    const n = named(f, text(f), files);
    n.files.forEach((x) => all.add(x)); n.folders.forEach((x) => folders.add(x));
  }
  return { files: all, folders };
}

export const touched = (r, changed) => changed.some((c) => RUNNER.has(c) || r.files.has(c) || [...r.folders].some((f) => c.startsWith(f)));

function main([folder, flag, ref]) {
  if (!folder || (flag && (flag !== '--changed' || !ref))) { console.error('usage: contract-files.mjs <folder> [--changed <ref>] < contracts'); process.exit(2); }
  let changed = flag ? list('diff', '--name-only', '--no-renames', '-z', ref, 'HEAD') : null;
  // An empty list is a broken question, not a change of nothing: then all of them run.
  const all = !changed || changed.length === 0;
  const files = new Set([...list('ls-files', '-z', '--cached', '--others', '--exclude-standard'), ...(changed ?? [])]);
  if (changed?.includes(WORKFLOW) && ofWorkflow(git('show', `${ref}:${WORKFLOW}`)) === ofWorkflow(git('show', `HEAD:${WORKFLOW}`))) changed = changed.filter((f) => f !== WORKFLOW);
  const cache = new Map();
  const text = (f) => { if (!cache.has(f)) { let t = ''; try { t = readFileSync(f, 'utf8'); } catch { /* deleted by this change */ } cache.set(f, t); } return cache.get(f); };
  for (const contract of readFileSync(0, 'utf8').split('\n').filter(Boolean)) {
    const r = reads(contract, files, text);
    if (!all && !touched(r, changed)) continue;
    let where = process.cwd();
    if (r.folders.size === 0) {
      where = path.join(folder, contract.replace(/\.sql$/, ''));
      for (const f of r.files) {
        const to = path.join(where, f);
        mkdirSync(path.dirname(to), { recursive: true });
        try { linkSync(f, to); } catch (e) { if (e.code === 'ENOENT') continue; copyFileSync(f, to); }
      }
    }
    console.log(`${contract}\t${where}`);
  }
}
if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) main(process.argv.slice(2));
