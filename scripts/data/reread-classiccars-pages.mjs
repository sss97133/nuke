#!/usr/bin/env node
/** One-off: read stored classiccars.com listing pages again for the specs the 2026-03 import left out. No page is fetched
 * from the publisher and no model is called. Run from the repo root, once; new listings already land with their specs.
 *   dotenvx run -q -- node scripts/data/reread-classiccars-pages.mjs seed  --state <file outside git> [--pages 500] [--apply]
 *   dotenvx run -q -- node scripts/data/reread-classiccars-pages.mjs drain [--batches 1] [--size 25] [--apply]
 * seed walks listing_page_snapshots by URL and queues each vehicle still missing a spec in snapshot_extraction_queue (one
 * row per vehicle; a row already there is left alone). drain calls batch-extract-snapshots, which keeps each reading as a
 * listing observation and fills only blank columns. Without --apply seed counts and drain asks the function for a dry run
 * (its claimed rows return to pending after 5 minutes). */
import { readFileSync, writeFileSync } from 'node:fs';

const [mode, ...rest] = process.argv.slice(2);
const opt = (name, dflt) => { const i = rest.indexOf(`--${name}`); return i < 0 ? dflt : rest[i + 1]; };
const apply = rest.includes('--apply');
const base = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!base || !key || !['seed', 'drain'].includes(mode)) throw Error('Usage: seed --state <file> | drain, under dotenvx run');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function call(path, init = {}) {
  const res = await fetch(`${base}${path}`, { ...init, headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...init.headers } });
  const text = await res.text();
  if (!res.ok) throw Error(`${path.split('?')[0]} ${res.status}: ${text.slice(0, 200)}`);
  return text ? JSON.parse(text) : null;
}

const PREFIX = 'https://classiccars.com/listings/view/';
const SPECS = ['transmission', 'engine_type', 'mileage', 'color', 'interior_color', 'vin', 'description', 'drivetrain'];
const blank = (v) => v === null || v === undefined || String(v).trim() === '';

async function seed() {
  const file = opt('state');
  if (!file) throw Error('--state is required');
  let state = { after: PREFIX, pages: 0, urls: 0, vehicles: 0, missing: 0, queued: 0 };
  try { state = JSON.parse(readFileSync(file, 'utf8')); } catch (e) { if (e.code !== 'ENOENT') throw e; }
  for (let left = Number(opt('pages', 500)); left > 0; left--) {
    const q = new URLSearchParams({ select: 'listing_url', platform: 'eq.classiccars', success: 'is.true', order: 'listing_url.asc', limit: '200' });
    q.append('listing_url', `gt.${state.after}`); q.append('listing_url', `like.${PREFIX}*`);
    const rows = await call(`/rest/v1/listing_page_snapshots?${q}`);
    if (!rows.length) { console.log('walk finished'); break; }
    const urls = [...new Set(rows.map((r) => r.listing_url))];
    const found = new Map();
    const lookups = [];
    for (let i = 0; i < urls.length; i += 40) {
      const list = `in.(${urls.slice(i, i + 40).map((u) => `"${u}"`).join(',')})`;
      for (const col of ['listing_url', 'discovery_url']) lookups.push([col, new URLSearchParams({ select: `id,${col},${SPECS.join(',')}`, [col]: list, deleted_at: 'is.null' })]);
    }
    // At most 10 small indexed reads at once.
    for (const [col, vs] of await Promise.all(lookups.map(async ([col, v]) => [col, await call(`/rest/v1/vehicles?${v}`)]))) {
      for (const row of vs) if (!found.has(row.id)) found.set(row.id, { ...row, url: row[col] });
    }
    const need = [...found.values()].filter((v) => SPECS.some((f) => blank(v[f])));
    if (apply && need.length) {
      const made = await call('/rest/v1/snapshot_extraction_queue?on_conflict=vehicle_id&select=vehicle_id', {
        method: 'POST', headers: { Prefer: 'resolution=ignore-duplicates,return=representation' },
        body: JSON.stringify(need.map((v) => ({ vehicle_id: v.id, platform: 'classiccars', snapshot_url: v.url, status: 'pending' }))),
      });
      state.queued += made.length;
    }
    state.after = urls[urls.length - 1]; state.pages++; state.urls += urls.length; state.vehicles += found.size; state.missing += need.length;
    writeFileSync(file, JSON.stringify(state));
    if (state.pages % 20 === 0) console.log(JSON.stringify(state));
    await sleep(150);
  }
  console.log(JSON.stringify({ apply, ...state }));
}

async function drain() {
  const total = {};
  for (let left = Number(opt('batches', 1)); left > 0; left--) {
    const r = await call('/functions/v1/batch-extract-snapshots', {
      method: 'POST', body: JSON.stringify({ platform: 'classiccars', batch_size: Number(opt('size', 25)), use_queue: true, no_ai: true, dry_run: !apply }),
    });
    if (r.queue_empty) { console.log('queue empty'); break; }
    for (const [k, v] of Object.entries(r)) if (typeof v === 'number') total[k] = (total[k] ?? 0) + v;
    if (!apply) { console.log(JSON.stringify(r, null, 1)); break; }
    console.log(JSON.stringify({ at: new Date().toISOString(), extracted: r.extracted, skipped: r.skipped, errors: r.errors, ms: r.duration_ms }));
    // Stop on a bad batch instead of burning through the queue.
    if ((r.errors ?? 0) > Number(opt('size', 25)) / 5) throw Error(`stopped: ${JSON.stringify(r).slice(0, 800)}`);
    await sleep(1000);
  }
  console.log(JSON.stringify(total));
}

await (mode === 'seed' ? seed() : drain());
