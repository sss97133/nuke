#!/usr/bin/env node
// Internal production input. Run once per edition, outside the viewer request.
//   node scripts/discovery/film-market-brief.mjs YYYY-MM > /private/edition.json
//   node scripts/discovery/film-market-brief.mjs --check /private/edition.json
// A check re-reads both months. Review the new comparison if inputs changed.
// Volume measures recorded sold lots. Venue coverage, days and venue mix can
// change. This does not measure demand, price, unique vehicles or completeness.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const query = readFileSync(new URL('./film-market-brief.sql', import.meta.url), 'utf8');

export function monthlySQL(month) {
  if (typeof month !== 'string' || !/^20\d\d-(0[1-9]|1[0-2])$/.test(month)) {
    throw Error('Expected YYYY-MM');
  }
  return query.replaceAll(':month', "'" + month + "-01'");
}

export function edition(month, read, saved) {
  const rows = read(monthlySQL(month));
  if (!Array.isArray(rows) || !rows.length) throw Error('Need two completed UTC months with records');
  const observed_at = rows[0].observed_at;
  const readings = rows.map(({observed_at: at, ...r}) => {
    if (!at || at !== observed_at) throw Error('Mixed observations');
    return r;
  });
  const totals = readings.filter(r => r.overall === 1);
  if (totals.length !== 2 || totals[1].period_start !== month+'-01' ||
      totals[0].period_end !== totals[1].period_start ||
      totals.some(t => t.matches_reader !== true || t.resolved === 0)) {
    throw Error('Incomplete period or disagreement with auction_sell_through');
  }
  for (const t of totals) {
    const venues = readings.filter(r => !r.overall && r.period_start === t.period_start);
    for (const key of ['lots','sold','resolved','unresolved']) {
      if (!Number.isSafeInteger(t[key]) || venues.reduce((n,r) => n+r[key],0) !== t[key])
        throw Error('Venue population mismatch');
    }
  }
  const result = {month, reader:'auction_sell_through', unit:'auction lots', readings};
  if (saved !== undefined) {
    const {observed_at: previousRead, ...prior} = saved;
    if (!previousRead || !isDeepStrictEqual(prior, result)) throw Error('Rebuild before reuse');
  }
  return {observed_at, ...result};
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const check = args[0] === '--check';
  if (args.length !== (check ? 2 : 1)) throw Error('Expected YYYY-MM or --check <saved edition>');
  const saved = check ? JSON.parse(readFileSync(args[1], 'utf8')) : undefined;
  const read = sql => JSON.parse(execFileSync(fileURLToPath(new URL('../data/q.sh', import.meta.url)),
    [sql], {encoding:'utf8', timeout:25000}));
  console.log(JSON.stringify(edition(check ? saved.month : args[0], read, saved), null, 2));
}
