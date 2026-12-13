#!/usr/bin/env node
// Run one read against Nuke and send a single private receipt to stdout.
// node scripts/discovery/market-sale-reconciliation.mjs --day YYYY-MM-DD[THH]
// node scripts/discovery/market-sale-reconciliation.mjs --vehicle UUID
// The day selects recorded UTC cutoffs. The vehicle drill adds bid clocks
// and consecutive eligible hammer price differences. Neither is settlement.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const [flag, value, ...extra] = process.argv.slice(2);
const [date, hour] = (value ?? '').split('T');
const day = flag === '--day' && /^\d{4}-\d\d-\d\d(?:T(?:[01]\d|2[0-3]))?$/.test(value)
  && Number.isFinite(Date.parse(date)) && new Date(date).toISOString().slice(0, 10) === date;
const vehicle = flag === '--vehicle' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
if ((!day && !vehicle) || extra.length) {
  console.error('Use --day YYYY-MM-DD[THH] or --vehicle UUID');
  process.exit(2);
}

// q.sh accepts one statement. Only the two strictly validated literal
// formats above enter it. The SQL itself also accepts native $1/$2/$3 binds.
const sql = readFileSync(new URL('./market-sale-reconciliation.sql', import.meta.url), 'utf8')
  .replaceAll('$1', day ? "'" + date + "'" : 'NULL')
  .replaceAll('$2', vehicle ? "'" + value + "'" : 'NULL')
  .replaceAll('$3', day && hour ? hour : 'NULL');
const run = fileURLToPath(new URL('../data/q.sh', import.meta.url));
try {
  const rows = JSON.parse(execFileSync(run, [sql], {
    encoding: 'utf8', stdio: 'pipe', maxBuffer: 8 * 1024 * 1024, timeout: 20000,
  }));
  const receipt = rows?.[0]?.receipt;
  if (rows?.length !== 1 || receipt?.contract !== 'market_sale_reconciliation_v1') {
    throw new Error('unexpected_response');
  }
  process.stdout.write(JSON.stringify(receipt) + '\n');
  if (receipt.state !== 'complete') process.exitCode = 1;
} catch {
  // Avoid printing raw API responses, command arguments or credentials on failure.
  console.error('No reconciliation receipt returned. Check q.sh access and the query time budget.');
  process.exitCode = 1;
}
