#!/usr/bin/env node
// Internal, read-only companion to the director board. From the configured checkout:
// dotenvx run -q -- node scripts/discovery/film-motion-research.mjs <vehicle_events.id> [...]
// Use both event IDs from the brief. Results are private research leads. Never
// dispatch, play remote media or infer release rights from a reference.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { gunzipSync } from 'node:zlib';
import { load } from 'cheerio';
import { snapshotBodyIsGzip } from '../lib/snapshot-storage-body.mjs';

const query = readFileSync(new URL('./film-motion-research.sql', import.meta.url), 'utf8');
const qsh = fileURLToPath(new URL('../data/q.sh', import.meta.url));
const budget = 4_000_000;

export function eventSQL(id) {
  if (typeof id !== 'string' || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id))
    throw Error('Expected vehicle_events UUID');
  return query.replaceAll(':event_id', "'" + id + "'::uuid");
}

function galleryText(html) {
  return html.match(/data-video-gallery-items="([^"]*)"/)?.[1];
}

async function offloaded(path, snapshotId) {
  // Retained objects only. Never fetch a URL or arbitrary path found in listing markup.
  if (!/^bat\/\d{4}\/\d{2}\/\d{2}\/[a-f0-9-]+\.html(?:\.gz)?$/.test(path) ||
      !path.split('/').pop().startsWith(snapshotId + '.html')) throw Error('locator_mismatch');
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key) throw Error('storage_unavailable');
  const res = await fetch('https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/listing-snapshots/' + path,
    {headers:{Authorization:'Bearer ' + key}, redirect:'error', signal:AbortSignal.timeout(10000)});
  if (!res.ok) throw Error('storage_unavailable');
  const chunks = [];
  let size = 0;
  for await (const chunk of res.body) {
    size += chunk.length;
    if (size > budget) throw Error('body_budget');
    chunks.push(chunk);
  }
  const bytes = Buffer.concat(chunks);
  const html = snapshotBodyIsGzip(path, null, bytes)
    ? gunzipSync(bytes, {maxOutputLength:budget}) : bytes;
  return html.toString('utf8');
}

// Decode only the attribute and keep a locator within the snapshot. No raw
// comments, signed URLs, player markup or vendor scripts in the result.
export async function research(row, retrieve = offloaded) {
  const {gallery, html_storage_path, over_budget, ...source} = row;
  const result = (status, clips = []) => ({...source, gallery_status:status, clips});
  if (!row.snapshot_id) return result('no_retained_body');
  if (row.binding === 'identity_conflict') return result('identity_conflict');
  if (over_budget) return result('body_budget');
  let raw = gallery;
  if (raw == null && html_storage_path) {
    try { raw = galleryText(await retrieve(html_storage_path, row.snapshot_id)); }
    catch (err) {
      return result(['body_budget','locator_mismatch'].includes(err.message) ? err.message : 'storage_unavailable');
    }
  }
  if (raw == null) return result('no_gallery_field');
  if (raw.length > 500000) return result('gallery_budget');
  let items;
  try {
    const decoded = load('<div data-clips="' + raw + '"></div>', {}, false)('div').attr('data-clips');
    items = JSON.parse(decoded);
  } catch { return result('invalid_gallery'); }
  if (!Array.isArray(items)) return result('invalid_gallery');
  if (!items.length) return result('empty_gallery');
  const clips = [];
  for (const [ordinal, item] of items.entries()) {
    if (!item || !/^[0-9]{1,18}$/.test(String(item.identifier)) ||
        (typeof item.identifier === 'number' && !Number.isSafeInteger(item.identifier)) ||
        !['youtube','mediaos'].includes(item.provider)) continue;
    clips.push({ordinal, identifier:String(item.identifier), provider:item.provider,
      title: typeof item.title === 'string' ? item.title.slice(0,160) : null,
      review:'unverified'});
  }
  return result(items.length === clips.length ? 'review_candidates' : 'unsupported_entries', clips);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const ids = [...new Set(process.argv.slice(2).map(s => s.toLowerCase()))];
  if (!ids.length || ids.length > 16) throw Error('Provide 1 to 16 distinct vehicle event IDs');
  const output = [];
  for (const sql of ids.map(eventSQL)) {
    const rows = JSON.parse(execFileSync(qsh,[sql],{encoding:'utf8',timeout:25000,maxBuffer:6000000}));
    if (!Array.isArray(rows) || rows.length !== 1) throw Error('Event unavailable or read failed');
    output.push(await research(rows[0]));
  }
  console.log(JSON.stringify(output,null,2));
}
