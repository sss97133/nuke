#!/usr/bin/env node
// Before the pre-migration dump: recycle idle API connections, then wait for the database host to have FLOOR_MB free.
// Never clears in LIMIT_S: exit 1, so the backup and the migrations of this run do not start (deploy-base.mjs carries
// the files to the next push run).
//
// Why: 2026-12-30 20:20Z the host ran out of memory while a dump was running and production was down 13 minutes.
// What this does NOT do: stop a fall that begins after the dump has started. Replayed over the 139 backups of
// 2026-12-25..30 no floor changed how low memory went later; falls of 1.5 GB in a minute are as common in the minutes
// after a backup as during one. This only keeps a dump from starting while the host is already low or not answering.
//
// The gauge: Supabase's metrics endpoint, which takes a new sample about once a minute (median 62 s). The number read
// right after the recycle is therefore the old one, so only a sample that differs from the first one counts.
//
// FLOOR_MB 2400: the three backups before the outage never read under 2409. In the replay it cost a median wait of 38 s
// and 190 s at most; a floor of 3300 or more would have failed 5% of deploys and more.
//
// A key that is missing or refused (401, 403, 404) is a setup fault, not a low host: warned about, and the deploy goes on
// as it did before this step existed. Anything else that is not a good reading counts as "not clear".
//
// Env: SUPABASE_SERVICE_ROLE_KEY (gauge), SUPABASE_DB_URL (recycle). Neither is ever printed.
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const FLOOR_MB = 2400;
export const LIMIT_S = 300;
export const POLL_S = 10;
const GAUGE_URL = 'https://qkgaybvrernstplzjaam.supabase.co/customer/v1/privileged/metrics';
// Together these say whether a sample is new: memory alone can repeat, these counters only move.
const SAMPLE = ['node_memory_MemAvailable_bytes', 'node_memory_AnonPages_bytes', 'node_vmstat_pgmajfault',
  'node_pressure_cpu_waiting_seconds_total', 'node_pressure_io_stalled_seconds_total'];

/** Metrics text -> { mb, sample }, or null when it holds no free-memory line. */
export function parseGauge(text) {
  const lines = String(text).split('\n');
  const value = (name) => lines.find((l) => l.startsWith(`${name}{`) || l.startsWith(`${name} `))?.trim().split(' ').at(-1);
  const bytes = Number(value(SAMPLE[0]) ?? NaN);
  return Number.isFinite(bytes) ? { mb: Math.round(bytes / 1048576), sample: SAMPLE.map(value).join('|') } : null;
}

/** One reading: { mb, sample }, { refused: status } or { failed: why }. The key goes in a header and into no message. */
export async function readGauge(key, fetchFn = fetch) {
  if (!key) return { refused: 'no key' };
  try {
    const r = await fetchFn(GAUGE_URL, { redirect: 'error', signal: AbortSignal.timeout(15000),
      headers: { Authorization: `Basic ${Buffer.from(`service_role:${key}`).toString('base64')}` } });
    if ([401, 403, 404].includes(r.status)) return { refused: `HTTP ${r.status}` };
    if (!r.ok) return { failed: `HTTP ${r.status}` };
    return parseGauge(await r.text()) ?? { failed: 'no memory line' };
  } catch (e) {
    return { failed: e?.name || 'error' };
  }
}

/** Returns { ok, why, mb, waited }. */
export async function waitForMemory({ read, recycle, sleep, now, log, floorMb = FLOOR_MB, limitS = LIMIT_S, pollS = POLL_S }) {
  const began = now();
  const waited = () => Math.round((now() - began) / 1000);
  let first = await read();
  if (first.refused) return { ok: true, why: 'unreadable', detail: first.refused, waited: waited() };
  log(first.sample ? `free memory before the recycle: ${first.mb} MB` : `gauge did not answer (${first.failed})`);
  log(`API connections recycled: ${await recycle()}`);
  let seen = first.sample;
  let last = null;
  while (waited() + pollS <= limitS) {
    await sleep(pollS * 1000);
    const r = await read();
    if (!r.sample) { log(`${waited()} s: gauge did not answer (${r.failed || r.refused})`); continue; }
    if (seen === undefined) { seen = r.sample; continue; } // the first answer may be a sample from before the recycle
    if (r.sample === seen) continue;
    seen = r.sample;
    last = r.mb;
    log(`${waited()} s: ${r.mb} MB free, floor ${floorMb} MB`);
    if (r.mb >= floorMb) return { ok: true, why: 'clear', mb: r.mb, waited: waited() };
  }
  return { ok: false, why: 'never cleared', mb: last, waited: waited() };
}

/** Closes idle API connections; the count, or why not. Never fatal: a cron does the same every minute. */
export function recycleApi(url, run = spawnSync) {
  if (!url) return 'skipped, no database URL';
  // 30 s: the function may wait 12 s for an idle connection, over the postgres role's 10 s default.
  const session = fileURLToPath(new URL('./psql-session.sh', import.meta.url));
  const r = run('bash', [session, '30s', '-', url, '-X', '-qAt', '-c', "select public.recycle_api_backends(interval '30 seconds')"],
    { encoding: 'utf8', timeout: 45000, env: { ...process.env, PGCONNECT_TIMEOUT: '15', SUPABASE_SERVICE_ROLE_KEY: '' } });
  const n = (r.stdout || '').trim().split('\n').at(-1);
  return r.status === 0 && /^\d+$/.test(n) ? n : `failed (exit ${r.status})`; // psql's own message can name the host and user
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const out = await waitForMemory({ read: () => readGauge(key), recycle: () => recycleApi(process.env.SUPABASE_DB_URL),
    sleep: (ms) => new Promise((r) => setTimeout(r, ms)), now: Date.now, log: (m) => console.log(m) });
  if (out.why === 'unreadable') console.log(`::warning::database memory not checked: the gauge refused this workflow (${out.detail}). The backup runs without the check.`);
  else if (out.ok) console.log(`clear after ${out.waited} s: ${out.mb} MB free`);
  else {
    console.log(`::error::database host not clear after ${out.waited} s (${out.mb === null ? 'no reading' : `${out.mb} MB free`}, floor ${FLOOR_MB} MB). Nothing was applied; re-run this job, or the next push run carries these migrations.`);
    process.exitCode = 1;
  }
}
