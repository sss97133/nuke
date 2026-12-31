// live-bands.mjs against a server that drops connections: a read is tried again, the write to hammer_predictions never is.
// The archive's part is a stand-in duckdb that prices the one lot, so nothing here needs the archive or the network.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { chmodSync, mkdtempSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { delimiter, join } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const LOT = '11111111-1111-4111-8111-111111111111';
const bin = mkdtempSync(join(tmpdir(), 'live-bands-test-'));
writeFileSync(join(bin, 'duckdb'), `#!/usr/bin/env node
const sql = require('fs').readFileSync(0, 'utf8');
require('fs').writeFileSync(/'([^']*bands\\.csv)'/.exec(sql)[1], 'vehicle_id,p10,p25,p50,p75,p90,n_comps,n_eff,share,basis,cohort,variant_level,variant_words\\n${LOT},1,2,3,4,5,6,6,1,page,,0,\\n');
`);
chmodSync(join(bin, 'duckdb'), 0o755);

/** Runs the script; `drops` says how many times each path loses its connection, `status` which path answers an error. */
async function run(drops, status = {}) {
  const calls = {};
  const server = createServer((req, res) => {
    const path = req.url.split('?')[0].replace('/rest/v1/', '');
    const name = `${req.method} ${path}`;
    calls[name] = (calls[name] ?? 0) + 1;
    req.resume().on('end', () => {
      if (calls[name] <= (drops[name] ?? 0)) return req.socket.destroy();
      res.writeHead(status[name] ?? (name === 'POST hammer_predictions' ? 201 : 200), { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(path === 'rpc/market_pulse_live'
        ? { synced_at: '2026-12-31T07:00:00Z', auctions: [[LOT, , , , 100, '2027-01-02T00:00:00Z', , , , true, , '1965 Ford Mustang']] }
        : path === 'rpc/nuke_build_class_titles' ? [[]] : []));
    });
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const child = spawn(process.execPath, [fileURLToPath(new URL('./live-bands.mjs', import.meta.url))], {
    env: { PATH: bin + delimiter + process.env.PATH, HOME: process.env.HOME, VITE_SUPABASE_URL: `http://127.0.0.1:${server.address().port}`, VITE_SUPABASE_ANON_KEY: 'a', SUPABASE_SERVICE_ROLE_KEY: 's' },
  });
  let out = '';
  child.stdout.on('data', (d) => { out += d; });
  child.stderr.on('data', (d) => { out += d; });
  const code = await new Promise((r) => child.on('close', r));
  server.close();
  return { code, calls, out };
}

test('each read survives two dropped connections', async () => {
  const { code, calls, out } = await run({ 'POST rpc/market_pulse_live': 1, 'GET hammer_predictions': 2, 'POST rpc/nuke_build_class_titles': 1 });
  assert.equal(code, 0, out);
  assert.deepEqual(calls, { 'POST rpc/market_pulse_live': 2, 'GET hammer_predictions': 3, 'POST rpc/nuke_build_class_titles': 2, 'POST hammer_predictions': 1 });
  assert.match(out, /"inserted":1/);
});

test('a third drop ends the run before anything is written', async () => {
  const { code, calls } = await run({ 'GET hammer_predictions': 3 });
  assert.notEqual(code, 0);
  assert.equal(calls['GET hammer_predictions'], 3);
  assert.equal(calls['POST hammer_predictions'], undefined);
});

test('a dropped write is not sent again', async () => {
  const { code, calls } = await run({ 'POST hammer_predictions': 1 });
  assert.notEqual(code, 0);
  assert.equal(calls['POST hammer_predictions'], 1);
});

test('an error the server answered with is not repeated', async () => {
  const { code, calls } = await run({}, { 'GET hammer_predictions': 500 });
  assert.notEqual(code, 0);
  assert.equal(calls['GET hammer_predictions'], 1);
});
