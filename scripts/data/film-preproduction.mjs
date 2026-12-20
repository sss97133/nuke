#!/usr/bin/env node
// Internal preproduction reader. Keep board files outside git.
// node scripts/data/film-preproduction.mjs <statement UUID> [...] > ~/nuke-logs/board.json
// node scripts/data/film-preproduction.mjs --check ~/nuke-logs/board.json
// Checks all selected stories against fresh rows, including missing/withdrawn
// evidence. Reuse the returned current rows. This never approves a render.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { isDeepStrictEqual } from 'node:util';
import { fileURLToPath } from 'node:url';

const [first, ...rest] = process.argv.slice(2);
const check = first === '--check';
const saved = check && rest.length === 1 ? JSON.parse(readFileSync(rest[0], 'utf8')) : null;
if (check && !Array.isArray(saved)) throw Error('Expected --check <saved JSON board>');
const ids = [...new Set(check ? saved.filter(row => row.story_key).map(row => row.statement_id) : [first, ...rest])];
if (!ids.length || ids.length > 32 || ids.some(id => typeof id !== 'string' ||
  !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id))) {
  throw Error('Provide 1 to 32 statement UUIDs or --check a board containing at least one story');
}
const rows = JSON.parse(execFileSync(fileURLToPath(new URL('./q.sh', import.meta.url)), [
  `SELECT p.* FROM (VALUES ${ids.map(id => "('" + id + "'::uuid)").join(',')}) AS s(id)
     CROSS JOIN LATERAL public.film_preproduction(s.id) p
     ORDER BY p.statement_id, p.part_ord`
], {encoding:'utf8', maxBuffer: 8 * 1024 * 1024}));
if (!Array.isArray(rows)) throw Error('Preproduction read failed');
for (const id of ids) {
  const current = rows.filter(r => r.statement_id === id.toLowerCase());
  if (!current.length || (check && (!current[0].revision ||
      !isDeepStrictEqual(current, saved.filter(r => r.statement_id === id))))) {
    throw Error(`Rebuild before use: ${id} (${current[0]?.hold_reason ?? (current.length ? 'changed' : 'unavailable')})`);
  }
}
console.log(JSON.stringify(rows, null, 2));
