import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { expect, it } from 'vitest';

/** The text between a call's opening bracket and the bracket that closes it. */
function inside(code: string, from: number): string {
  for (let i = from, depth = 1; i < code.length; i++) {
    if (code[i] === '(') depth++;
    else if (code[i] === ')' && --depth === 0) return code.slice(from, i);
  }
  return code.slice(from);
}
/** `*`, the stored column, or a computed column over the whole row: read text from `vehicle_observations_read` instead. */
const rawText = (columns: string) =>
  /(^|[\s,'"`(])\*/.test(columns) || /(?<!\w)(content_text|text_for_viewer)(?!\w)/.test(columns);

function rawReads(code: string): number {
  let raw = 0;
  for (const m of code.matchAll(/\.from\(\s*['"`]vehicle_observations['"`]\s*\)\s*\.select\(/g)) {
    let columns = inside(code, m.index + m[0].length);
    const name = columns.trim().match(/^[A-Za-z_]\w*$/)?.[0];
    if (name) {
      const at = code.search(new RegExp(`const ${name}\\s*=`));
      if (at < 0) { raw++; continue; }
      columns = code.slice(at, code.indexOf(';', at));
    }
    if (rawText(columns)) raw++;
  }
  for (const m of code.matchAll(/vehicle_observations(?:![\w!]+)?\s*\(/g)) {
    if (rawText(inside(code, m.index + m[0].length))) raw++;
  }
  return raw;
}

it('the scan sees a bare column, a star, a named list and an embed', () => {
  const from = ".from('vehicle_observations')";
  expect(rawReads(`${from}.select('id, content_text, kind')`)).toBe(1);
  expect(rawReads(`${from}\n  .select('*').in('id', ids)`)).toBe(1);
  expect(rawReads(`const C = 'id,content_text'; x${from}.select(C)`)).toBe(1);
  expect(rawReads(`${from}.select(ELSEWHERE)`)).toBe(1);
  expect(rawReads('.select(`role, observation:vehicle_observations!observation_id( id, content_text )`)')).toBe(1);
  expect(rawReads('.select(`role, vehicle_observations(*)`)')).toBe(1);
  expect(rawReads(`${from}.select('id, content_text:text_for_viewer, kind')`)).toBe(1);
  expect(rawReads(`${from}.select('id, structured_data, kind')`)).toBe(0);
  expect(rawReads(".from('vehicle_observations_read').select('id, content_text, kind')")).toBe(0);
  expect(rawReads('.select(`o:vehicle_observations_read!inner( id, content_text )`)')).toBe(0);
});

it('no browser code reads stored observation text', () => {
  const src = join(__dirname, '..');
  const offenders = (readdirSync(src, { recursive: true }) as string[])
    .filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file))
    .filter((file) => rawReads(readFileSync(join(src, file), 'utf8')) > 0);
  expect(offenders).toEqual([]);
});
