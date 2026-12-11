#!/usr/bin/env node
// Load Mecum's own sale roster (auction -> lots, lot type, stated result) from a pull of its public Algolia index
// (wp_posts_lot) into sale_events + source_targets through record_sale_event_roster (migration 20261210071100).
// The live index is read daily by extract-mecum action sale_roster; this loads a saved pull (one ndjson hit per line,
// as ~/nuke-logs/mecum-index-20261015/pull.mjs writes it), so history the live index reads once is not read again.
//
//   node scripts/market/mecum-sale-roster.mjs --file <index.ndjson> --read-at 2026-10-15T00:15:00Z --dry-run
//   dotenvx run -- node scripts/market/mecum-sale-roster.mjs --file <index.ndjson> --read-at 2026-10-15T00:15:00Z
//
// --read-at is when the pull was taken (its pull.json "started"): a sale whose last day is before it is read with its
// results. A newer read of the same lot or sale (the live job) wins over this one in the writer.
import fs from 'node:fs';
import readline from 'node:readline';
import { pathToFileURL } from 'node:url';

const arg = (name, fallback = null) => {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : fallback;
};

/** One index hit -> the lot row the writer takes, or null when the hit names no sale or no lot URL. */
export function rosterLot(hit, readAt) {
  const term = hit?.taxonomies?.auction_tax?.[0];
  if (!term?.slug || typeof hit.permalink !== 'string' || !/^\/lots\/[A-Za-z0-9-]+\//.test(hit.permalink)) return null;
  const first = (k) => { const v = hit.taxonomies?.[k]; return Array.isArray(v) ? v[0] : v; };
  const [, , endEpoch] = String(term.name ?? '').split('|');
  const ended = Number(endEpoch) > 0 && Number(endEpoch) * 1000 < Date.parse(readAt);
  const result = hit.sold === 1 ? 'sold' : hit.bid_goes_on === 1 ? 'bid_goes_on' : ended ? 'not_sold' : null;
  const runDay = first('run_date')?.name;
  return {
    url: `https://www.mecum.com${hit.permalink}`,
    sale_event_key: term.slug,
    sale_at: /^\d{4}-\d{2}-\d{2}$/.test(runDay ?? '') ? `${runDay}T00:00:00Z` : null,
    lot_kind: first('lot_type')?.name ?? null,
    roster_result: result,
    read_at: readAt,
  };
}

/** The sale an auction_tax term names ("Name|startEpoch|endEpoch"), or null. */
export function rosterEvent(term, readAt) {
  const [name, start, end] = String(term?.name ?? '').split('|');
  const day = (s) => new Date(Number(s) * 1000).toISOString().slice(0, 10);
  if (!term?.slug || !name || !(Number(end) > 0)) return null;
  return { sale_event_key: term.slug, name, starts_on: Number(start) > 0 ? day(start) : null, ends_on: day(end), stated_lots: 0, read_at: readAt };
}

async function rpc(body) {
  const url = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error('SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required (run under dotenvx)');
  for (let attempt = 1; ; attempt++) {
    const res = await fetch(`${url}/rest/v1/rpc/record_sale_event_roster`, { // guardrail-allow: raw-fetch (PostgREST RPC)
      method: 'POST',
      headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', Prefer: 'params=single-object' },
      body: JSON.stringify(body),
    });
    if (res.ok) return res.json();
    const text = await res.text();
    if (attempt >= 4) throw new Error(`record_sale_event_roster: HTTP ${res.status} ${text.slice(0, 300)}`);
    await new Promise((r) => setTimeout(r, 3000 * attempt));
  }
}

async function main() {
  const file = arg('file');
  const readAt = arg('read-at');
  const dry = process.argv.includes('--dry-run');
  const batch = Number(arg('batch', '2000'));
  // Sales that ended before --since are history the 24-month market windows never read (default 2024-01-01).
  const since = Date.parse(arg('since', '2024-01-01')) / 1000;
  if (!file || !readAt || !Number.isFinite(Date.parse(readAt))) throw new Error('--file and --read-at are required');
  const events = new Map();
  const lots = [];
  const rl = readline.createInterface({ input: fs.createReadStream(file), crlfDelay: Infinity });
  for await (const line of rl) {
    if (!line.trim()) continue;
    const hit = JSON.parse(line);
    const lot = rosterLot(hit, readAt);
    if (!lot) continue;
    if (!(Number(String(hit.taxonomies.auction_tax[0].name).split('|')[2]) >= since)) continue;
    const ev = events.get(lot.sale_event_key) ?? rosterEvent(hit.taxonomies.auction_tax[0], readAt);
    if (!ev) continue;
    ev.stated_lots += 1;
    events.set(ev.sale_event_key, ev);
    lots.push(lot);
  }
  // Lots grouped by sale, so each call names only its own events.
  lots.sort((a, b) => a.sale_event_key.localeCompare(b.sale_event_key));
  console.log(JSON.stringify({ file, read_at: readAt, events: events.size, lots: lots.length }));
  if (dry) return;
  const total = { events: 0, lots_updated: 0, lots_inserted: 0 };
  for (let i = 0; i < lots.length; i += batch) {
    const chunk = lots.slice(i, i + batch);
    const keys = new Set(chunk.map((l) => l.sale_event_key));
    const out = await rpc({ p_source_slug: 'mecum', p_method: 'mecum_algolia_snapshot', p_events: [...keys].map((k) => events.get(k)), p_lots: chunk });
    total.events += out.events; total.lots_updated += out.lots_updated; total.lots_inserted += out.lots_inserted;
    if ((i / batch) % 10 === 0) console.log(new Date().toISOString(), i + chunk.length, '/', lots.length, JSON.stringify(total));
  }
  console.log('DONE', JSON.stringify(total));
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => { console.error(e.message); process.exit(1); });
}
