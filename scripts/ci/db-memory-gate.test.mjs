import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseGauge, readGauge, waitForMemory, recycleApi, FLOOR_MB, LIMIT_S } from './db-memory-gate.mjs';

const KEY = 'stub-key-never-printed';
const text = (mb, n) => `# HELP x\nnode_memory_MemAvailable_bytes{h="db"} ${mb * 1048576}\nnode_memory_AnonPages_bytes{h="db"} 1e+09\nnode_vmstat_pgmajfault{h="db"} ${n}\n`;
const g = (mb, n) => parseGauge(text(mb, n));

// readings: one per call, the last repeats. Time moves only in sleep.
async function gate(readings, recycle = async () => '1') {
  let t = 0, i = 0, recycled = 0;
  const log = [];
  const out = await waitForMemory({ read: async () => readings[Math.min(i++, readings.length - 1)],
    recycle: async () => { recycled += 1; return recycle(); }, sleep: async (ms) => { t += ms; }, now: () => t, log: (m) => log.push(m) });
  return { ...out, recycled, log, reads: i };
}

test('a new sample over the floor clears', async () => {
  const out = await gate([g(4000, 1), g(3000, 2)]);
  assert.deepEqual([out.ok, out.mb, out.recycled], [true, 3000, 1]);
});

test('the sample from before the recycle never counts, however high', async () => {
  const out = await gate([g(4000, 1), g(4000, 1), g(4000, 1), g(1059, 2), g(1059, 2), g(2721, 3)]);
  assert.deepEqual([out.ok, out.mb, out.waited], [true, 2721, 50]);
  assert.equal((await gate([g(4000, 1)])).ok, false);
});

test('the floor itself clears, one megabyte under does not', async () => {
  assert.equal((await gate([g(1, 1), g(FLOOR_MB, 2)])).ok, true);
  assert.equal((await gate([g(1, 1), g(FLOOR_MB - 1, 2)])).ok, false);
});

test('a host that stays low fails at the limit, with the last reading', async () => {
  let n = 0;
  const low = Array.from({ length: 60 }, () => g(1075, ++n));
  const out = await gate(low);
  assert.deepEqual([out.ok, out.why, out.mb], [false, 'never cleared', 1075]);
  assert.ok(out.waited <= LIMIT_S && out.waited > LIMIT_S - 20);
});

test('a gauge that does not answer is not clear; its first answer may be old, the next sample counts', async () => {
  assert.equal((await gate([{ failed: 'TimeoutError' }])).ok, false);
  const out = await gate([{ failed: 'HTTP 522' }, g(4000, 1), g(4000, 1), g(3900, 2)]);
  assert.deepEqual([out.ok, out.mb, out.waited], [true, 3900, 30]);
});

test('a refused key is a setup fault: no wait, no failure, said out loud', async () => {
  const out = await gate([{ refused: 'HTTP 401' }]);
  assert.deepEqual([out.ok, out.why, out.reads], [true, 'unreadable', 1]);
});

test('a recycle that fails does not decide', async () => {
  assert.equal((await gate([g(1, 1), g(3000, 2)], async () => 'failed (exit 1)')).ok, true);
});

test('reading: statuses, a page without the line, the key only in the header', async () => {
  let sent;
  const answer = (status, body = '') => async (url, init) => { sent = { url, init }; return { status, ok: status < 300, text: async () => body }; };
  assert.equal((await readGauge(KEY, answer(200, text(2500, 1)))).mb, 2500);
  assert.equal(Buffer.from(sent.init.headers.Authorization.slice(6), 'base64').toString(), `service_role:${KEY}`);
  assert.ok(!sent.url.includes(KEY) && sent.init.redirect === 'error');
  for (const s of [401, 403, 404]) assert.deepEqual(await readGauge(KEY, answer(s)), { refused: `HTTP ${s}` });
  assert.deepEqual(await readGauge(KEY, answer(503)), { failed: 'HTTP 503' });
  assert.deepEqual(await readGauge(KEY, answer(200, 'nothing here')), { failed: 'no memory line' });
  assert.deepEqual(await readGauge(KEY, async () => { throw new Error(`boom ${KEY}`); }), { failed: 'Error' });
  assert.deepEqual(await readGauge('', answer(200)), { refused: 'no key' });
});

test('recycle: its count, and no database URL or error text in what it returns', () => {
  const url = 'postgresql://u:secret@host/db';
  let args;
  assert.equal(recycleApi(url, (_c, a, o) => { args = a; assert.equal(o.env.SUPABASE_SERVICE_ROLE_KEY, ''); return { status: 0, stdout: '3\n' }; }), '3');
  assert.equal(args[1], '30s');
  assert.equal(recycleApi(url, () => ({ status: 2, stdout: '', stderr: `cannot reach ${url}` })), 'failed (exit 2)');
  assert.equal(recycleApi(url, () => ({ status: null, stdout: '' })), 'failed (exit null)');
});

test('the deploy waits before the backup, only with migrations, and a failure stops the run', () => {
  const steps = readFileSync(new URL('../../.github/workflows/supabase-deploy.yml', import.meta.url), 'utf8').split(/\n {6}- name: /);
  const at = (n) => steps.findIndex((s) => s.startsWith(n));
  const i = at('Wait for free database memory');
  assert.ok(i > 0);
  assert.equal(at('Pre-migration backup'), i + 1);
  assert.ok(at('Apply migrations') > i + 1);
  assert.match(steps[i], /if: steps\.plan\.outputs\.has_migrations == 'true'/);
  assert.match(steps[i], /run: node scripts\/ci\/db-memory-gate\.mjs/);
  assert.doesNotMatch(steps[i], /continue-on-error|\|\| true/);
  for (const n of ['Pre-migration backup', 'Upload pre-migration backup', 'Apply migrations']) assert.doesNotMatch(steps[at(n)], /if:.*(always|failure)\(\)/);
});
