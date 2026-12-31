#!/usr/bin/env node
/**
 * GUARDRAIL: no-house-in-reader
 *
 * Owner direction 2026-12-23: the schema is the unit and the auction house is a filter. Bids, comments, lots and
 * results from every house sit in shared tables (auction_events, external_auction_bids, auction_comments), and a
 * reader spans all of them; a house is a column it returns or a parameter it takes. Measured that day: 80 public
 * functions filtered to Bring a Trailer and 59 read the bat_* tables, so the other houses' rows never reached a page.
 *
 * It looks only at migration files a change ADDS. A SQL function defined there fails when its text compares a
 * source column with a house literal (source = 'bat', platform IN ('cars_and_bids', ...)) or reads a bat_* table,
 * unless the same statement carries a marker:
 *     -- house-ok: <why this function is about one house>
 * An ingest or repair job for one house's lane is a fair reason. A reader a page calls is not.
 *
 * Usage:
 *   no-house-in-reader.mjs                 # compare HEAD with its base (CI: HEAD^1; local: merge-base with origin/main)
 *   no-house-in-reader.mjs --base <rev>
 *   no-house-in-reader.mjs --files a.sql b.sql
 * Exit: 0 clean, 1 violation, 2 setup error.
 *
 * Limits: it reads text. A house passed in as a default argument, or a reader that joins only tables one house
 * fills, is not seen. Existing functions are not checked; the live list is the query in this file's test header.
 */
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const HOUSES = ['bat', 'bringatrailer', 'bring_a_trailer', 'bring-a-trailer', 'cars_and_bids', 'carsandbids', 'cars-and-bids',
  'mecum', 'barrett-jackson', 'barrett_jackson', 'barrettjackson', 'pcarmarket', 'bonhams', 'collecting_cars', 'collecting-cars',
  'rm_sothebys', 'rm-sothebys', 'gooding', 'hagerty', 'ebay_motors', 'ebay-motors'];
const lit = HOUSES.map((h) => h.replace(/[-]/g, '\\-')).join('|');
const COLUMN = String.raw`(?:[a-z_]+\.)?(?:source|platform|source_platform|source_name|house|venue|auction_source)`;
const EQUALS = new RegExp(String.raw`\b${COLUMN}\s*(?:=|<>|!=)\s*'(${lit})'`, 'i');
const IN_LIST = new RegExp(String.raw`\b${COLUMN}\s+(?:not\s+)?in\s*\(\s*(?:'[^']*'\s*,\s*)*'(${lit})'`, 'i');
const BAT_TABLE = /\b(?:from|join)\s+(?:public\.)?(bat_(?:listings|bids|comments))\b/i;
const MARKER = /--\s*house-ok:\s*\S/i;
const CREATE_FN = /create\s+(?:or\s+replace\s+)?function\s+((?:[a-z_][a-z0-9_]*\.)?[a-z_][a-z0-9_]*)/i;

/** Split a migration into function definitions: [{ name, text }]. A definition runs to the next CREATE FUNCTION or the end. */
export function functionsIn(sql) {
  const text = String(sql);
  const starts = [];
  const re = new RegExp(CREATE_FN.source, 'gi');
  for (let m; (m = re.exec(text));) starts.push({ at: m.index, name: m[1].replace(/^public\./i, '') });
  return starts.map((s, i) => ({ name: s.name, text: text.slice(s.at, i + 1 < starts.length ? starts[i + 1].at : text.length) }));
}

/** Violations in one migration's text: [{ fn, why }]. */
export function houseNamed(sql) {
  const out = [];
  for (const f of functionsIn(sql)) {
    if (MARKER.test(f.text)) continue;
    const code = f.text.replace(/--[^\n]*/g, ' ');
    const m = EQUALS.exec(code) ?? IN_LIST.exec(code);
    if (m) { out.push({ fn: f.name, why: `filters to the house '${m[1]}'` }); continue; }
    const t = BAT_TABLE.exec(code);
    if (t) out.push({ fn: f.name, why: `reads ${t[1]}, which holds one house` });
  }
  return out;
}

function git(args) { return execFileSync('git', args, { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim(); }

function main() {
  const argv = process.argv.slice(2);
  const fi = argv.indexOf('--files');
  let files;
  if (fi >= 0) files = argv.slice(fi + 1).filter((a) => !a.startsWith('--'));
  else {
    const bi = argv.indexOf('--base');
    let base = bi >= 0 ? argv[bi + 1] : null;
    try { base ??= process.env.GITHUB_ACTIONS ? git(['rev-parse', '--verify', 'HEAD^1']) : git(['merge-base', 'origin/main', 'HEAD']); }
    catch { console.error('no-house-in-reader: could not find the base revision (fetch origin/main, or pass --base <rev>)'); process.exit(2); }
    files = git(['diff', '--name-only', '--diff-filter=A', base, 'HEAD']).split('\n').filter((f) => /^supabase\/migrations\/[^/]+\.sql$/.test(f));
  }
  let bad = 0;
  for (const f of files) {
    for (const v of houseNamed(readFileSync(f.startsWith('/') ? f : join(ROOT, f), 'utf8'))) {
      bad++;
      console.error(`${f}: function ${v.fn} ${v.why}.`);
    }
  }
  if (bad) {
    console.error(`\nno-house-in-reader: ${bad} function(s) name one auction house. Read the shared tables for every house and return or take the house as a value;`);
    console.error("or, for a one-house ingest or repair job, add '-- house-ok: <reason>' inside the function's statement.");
    process.exit(1);
  }
  console.log(`no-house-in-reader: ${files.length} new migration(s), no function names a house`);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main();
