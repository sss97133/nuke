#!/usr/bin/env node
/**
 * iPhoto / Apple Photos intake for Nuke vehicle data platform
 *
 * Usage:
 *   node scripts/iphoto-intake.mjs --list                          # list all vehicle albums
 *   node scripts/iphoto-intake.mjs --album "1977 K5 Chevrolet Blazer"
 *   node scripts/iphoto-intake.mjs --vehicle-id <uuid> --album "..."
 *   node scripts/iphoto-intake.mjs --all                           # process all unmatched albums
 *
 * Inserts go through ingest_image_identity_first (same chokepoint as
 * photo-sync-daemon.mjs). vehicle_id is not stamped at ingest; album
 * context is recorded only as exif_data.suggested_vehicle_id / album_name
 * for a later visual-identity or capture-set filer.
 *
 * Requires: osxphotos, @supabase/supabase-js, dotenvx
 */

import { execSync, spawnSync } from 'child_process';
import { createClient } from '@supabase/supabase-js';
import { readFileSync, writeFileSync, readdirSync, mkdtempSync, mkdirSync, rmSync, existsSync } from 'fs';
import { join } from 'path';
import { createHash } from 'node:crypto';
import { isPlistExport } from './photos/reject-plist-export.mjs';
import os from 'os';
import dns from 'dns';
import { libraryObjectMd5, uploadLibraryBytes, storedIsPhoto, buildIdentityFirstPayload, personalLibraryStoragePath } from './lib/ingest-image-identity-payload.mjs';

// ─── DNS fix: bypass broken macOS system resolver using Google DNS ──────────
const resolver = new dns.Resolver();
resolver.setServers(['8.8.8.8', '1.1.1.1']);
const origLookup = dns.lookup.bind(dns);
dns.lookup = function(hostname, options, callback) {
  if (typeof options === 'function') { callback = options; options = {}; }
  resolver.resolve4(hostname, (err, addresses) => {
    if (err || !addresses || addresses.length === 0) {
      return origLookup(hostname, options, callback);
    }
    if (options && options.all) {
      callback(null, addresses.map(a => ({ address: a, family: 4 })));
    } else {
      callback(null, addresses[0], 4);
    }
  });
};
// Use node-fetch (respects dns.lookup) instead of built-in fetch (undici, doesn't)
const nodeFetch = (await import('node-fetch')).default;

const supabase = createClient(process.env.VITE_SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, {
  global: { fetch: nodeFetch }
});
const BUCKET = 'vehicle-photos';
const RECEIPT_BATCH = 32;
const USER_ID = '0b9f107a-d124-49de-9ded-94698f63c1c4'; // skylar's user_id
const INTAKE_SLUG = 'iphoto-intake';

const assetId = value => typeof value === 'string' && value !== '00000000-0000-0000-0000-000000000000' &&
  /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value)
  ? value.toLowerCase() : null;
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const objectPath = (sha, suffix) => personalLibraryStoragePath(USER_ID, INTAKE_SLUG, sha + suffix);

// The identity writer shares a leaf by account, source and SHA. It records
// each Photos asset separately as a local_filesystem appearance, even when
// the leaf is still unfiled. Neither the suggested vehicle nor a name is a key.
async function readAll(query) {
  const { data, count, error } = await query;
  if (error || !Array.isArray(data) || count !== data.length) throw new Error('incomplete_receipt_read');
  return data;
}

async function currentReceipts(hashes) {
  const rows = await readAll(supabase.from('vehicle_images')
    .select('id,user_id,source,file_hash,file_size,image_url,storage_path,image_identity_id,is_superseded,superseded_by,is_sensitive,mode:ai_scan_metadata->processing_policy->>mode', { count: 'exact' })
    .eq('source', 'iphoto').eq('user_id', USER_ID).in('file_hash', hashes));
  const result = new Map();
  if (!rows.length) return result;
  const roots = [...new Set(rows.map(r => r.image_identity_id).filter(Boolean))];
  const held = await readAll(supabase.from('vehicle_image_byte_mismatches')
    .select('image_id', { count: 'exact' }).in('image_id', rows.map(r => r.id)));
  const appearances = roots.length ? await readAll(supabase.from('image_appearances')
    .select('id,image_identity_id,source_identifier,content_hash', { count: 'exact' })
    .eq('seen_by', USER_ID).eq('source_type', 'local_filesystem').eq('metadata->>channel', 'iphoto')
    .in('image_identity_id', roots).in('content_hash', hashes)) : [];
  for (const row of rows) {
    const sha = row.file_hash;
    const path = row.storage_path;
    if (result.has(sha) || !row.id || !row.image_identity_id || row.user_id !== USER_ID || row.source !== 'iphoto' ||
        row.is_superseded !== false || row.superseded_by != null || row.is_sensitive || row.mode === 'subscription_review' ||
        held.some(h => h.image_id === row.id) || !path?.startsWith('users/' + USER_ID + '/') ||
        path.includes('..') || row.image_url !== supabase.storage.from(BUCKET).getPublicUrl(path).data.publicUrl) {
      result.set(sha, { held: true });
      continue;
    }
    const assets = new Map();
    let sourceCount = 0;
    for (const a of appearances) {
      if (a.image_identity_id !== row.image_identity_id || a.content_hash !== sha) continue;
      sourceCount++;
      const uuid = assetId(a.source_identifier);
      if (!uuid) continue; // Old path-based identifiers cannot prove an asset.
      if (!a.id || assets.has(uuid)) {
        result.set(sha, { held: true });
        break;
      }
      assets.set(uuid, a.id);
    }
    if (!result.has(sha)) result.set(sha, { row, assets, sourceCount });
  }
  return result;
}

async function ingestThroughIdentityFirst(item, receipt, albumName, suggestedVehicleId) {
  const { filename, filePath, mimeType, meta, sha, size } = item;
  const uuid = assetId(meta.uuid);
  if (!uuid || receipt.held || (receipt.row && Number(receipt.row.file_size) !== size)) {
    return { ok: false, err: 'source_receipt_requires_reconciliation' };
  }

  const bucket = supabase.storage.from(BUCKET);
  const target = objectPath(sha, mimeType === 'image/png' ? '.png' : '.jpg');
  if (!receipt.storagePath) {
    const path = receipt.row?.storage_path ?? target;
    if (receipt.row && path === target && receipt.assets.size) {
      receipt.storagePath = path;
    } else if (receipt.row || (await bucket.exists(path)).data) {
      // Old name-based objects may contain other bytes. A prior run may
      // also have landed storage before losing the RPC. Verify before reuse.
      const { data, error } = await bucket.download(path);
      if (error || !data || !await storedIsPhoto(supabase, Buffer.from(await data.arrayBuffer()), sha)) {
        return { ok: false, err: 'unconfirmed_existing_object' };
      }
      receipt.storagePath = path;
    } else {
      const bytes = readFileSync(filePath);
      if (digest(bytes) !== sha) return { ok: false, err: 'export_changed' };
      const landed = await uploadLibraryBytes(bucket, target, bytes, mimeType, { db: supabase });
      if (!landed.ok) return landed;
      receipt.storagePath = landed.storagePath;
    }
  }
  if (receipt.assets.has(uuid)) return { ok: true, skipped: true };
  const storagePath = receipt.storagePath;
  const payload = buildIdentityFirstPayload({
    contentSha256: sha,
    // Match the exact content-addressed album key or its collision alternative.
    // Other legacy leaf paths retain their existing verified SHA-only route.
    objectMd5: storagePath === target || storagePath === target.replace('/' + sha + '.', '/' + sha + '/' + sha + '.')
      ? item.objectMd5 : undefined,
    publicUrl: bucket.getPublicUrl(storagePath).data.publicUrl,
    storagePath, filename, mimeType, fileSize: size, userId: USER_ID, meta,
    albumName, suggestedVehicleId, syncedBy: 'iphoto-intake', sourcePath: filePath,
  });
  const { data, error } = await supabase.rpc('ingest_image_identity_first', { p_payload: payload });
  if (error || data?.ok !== true || data.processing_mode !== 'automatic' || typeof data.reused_leaf !== 'boolean' ||
      !data.image_id || !data.identity_id || !data.appearance_id ||
      (receipt.row && (!data.reused_leaf || receipt.row.id !== data.image_id ||
        receipt.row.image_identity_id !== data.identity_id)) ||
      [...receipt.assets.values()].includes(data.appearance_id)) {
    return { ok: false, err: 'unconfirmed_asset_receipt' };
  }
  receipt.assets.set(uuid, data.appearance_id);
  receipt.row ??= { id: data.image_id, image_identity_id: data.identity_id, file_size: size };
  return { ok: true, dup: data.reused_leaf === true };
}

// ─── CLI args ────────────────────────────────────────────────────────────────

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const arg = (name) => { const i = args.indexOf(name); return i !== -1 ? args[i + 1] : null; };

// ─── Album enumeration ───────────────────────────────────────────────────────

function listAlbums() {
  const raw = execSync('osxphotos albums 2>/dev/null', { encoding: 'utf8' });
  const albums = [];
  for (const line of raw.split('\n')) {
    const m = line.match(/^  '?([\d].*?)'?\s*:\s*(\d+)/);
    if (m) {
      const name = m[1].trim();
      const count = parseInt(m[2]);
      // Only vehicle-ish albums: starts with a year
      if (/^\d{4}\s/.test(name) && count > 0) {
        albums.push({ name, count });
      }
    }
  }
  return albums;
}

function parseAlbumName(name) {
  // Patterns:
  //   "1984 Chevrolet K20 LWB"  → year=1984, make=Chevrolet, model=K20
  //   "1977 K5 Chevrolet Blazer" → year=1977, make=Chevrolet, model=K5 Blazer
  //   "1972 K10 Chevrolet SWB"   → year=1972, make=Chevrolet, model=K10 SWB
  const yearMatch = name.match(/^(\d{4})\s+(.+)$/);
  if (!yearMatch) return null;
  const year = parseInt(yearMatch[1]);
  const rest = yearMatch[2].trim();

  const MAKES = ['Chevrolet', 'GMC', 'Ford', 'Dodge', 'Pontiac', 'Jaguar', 'Porsche',
    'Ferrari', 'Mercedes', 'Nissan', 'Lexus', 'Lincoln', 'Buick', 'DMC', 'DeLorean'];

  let make = null;
  let modelParts = rest.split(' ');
  for (const m of MAKES) {
    const idx = modelParts.findIndex(p => p.toLowerCase() === m.toLowerCase());
    if (idx !== -1) {
      make = m;
      modelParts.splice(idx, 1);
      break;
    }
  }
  if (!make) {
    // First word might be model series (K5, C10, etc.), second might be make
    make = 'Unknown';
  }
  const model = modelParts.join(' ').replace(/\s+/g, ' ').trim();
  return { year, make, model };
}

// ─── Retry helper ───────────────────────────────────────────────────────────

async function withRetry(fn, label = '', retries = 3) {
  for (let attempt = 1; attempt <= retries; attempt++) {
    try {
      return await fn();
    } catch (e) {
      if (attempt === retries) throw e;
      const delay = attempt * 2000;
      console.log(`  Retry ${attempt}/${retries} (${label}): ${e.message} — waiting ${delay}ms`);
      await new Promise(r => setTimeout(r, delay));
    }
  }
}

// ─── Vehicle cache (pre-loaded at startup to avoid per-album DNS failures) ──

let vehicleCache = null; // Array of {id, year, make, model, vin}

async function loadVehicleCache(albums = null) {
  if (vehicleCache) return;
  console.log('Loading vehicle cache...');

  // Scope by owner — bootstraps cleanly even before any iphoto ingestion exists.
  // Previous strategy (filter by vehicle_images.source='iphoto') had a chicken-and-egg
  // failure: on first run the cache was empty and every album was skipped as unmatched.
  vehicleCache = [];
  let offset = 0;
  while (true) {
    const { data } = await withRetry(async () => {
      const r = await supabase.from('vehicles')
        .select('id, year, make, model, vin, discovery_source')
        .eq('owner_id', USER_ID)
        // Never match into merged/soft-deleted records. The K5 doppelganger
        // (e04bf9c5, GAA scrape) absorbed 1,196 of Skylar's photos because the
        // fuzzy matcher saw it as "Skylar's 1977 Blazer". Receipt:
        // docs/wiring/receipts/2026-06-11_k5-doppelganger-reattribution.md
        .neq('status', 'merged')
        .is('deleted_at', null)
        .range(offset, offset + 999);
      if (r.error) throw new Error(r.error.message);
      return r;
    }, 'owned-vehicles');
    if (!data || data.length === 0) break;
    vehicleCache.push(...data);
    if (data.length < 1000) break;
    offset += 1000;
  }

  console.log(`  Cached ${vehicleCache.length} vehicles (owner_id=${USER_ID})`);
}

function findVehicleCached(year, make, model, albumName = null) {
  // Tier 1: exact discovery_source match (vehicle created from this album).
  if (albumName) {
    const sourceTag = `iphoto_album:${albumName}`;
    const exact = vehicleCache.filter(v => v.discovery_source === sourceTag);
    if (exact.length === 1) return exact[0];
  }

  // Tier 2: fuzzy year + make + model_first_word.
  const modelFirst = model.split(' ')[0].toLowerCase();
  const makeLower = make.toLowerCase();
  const matches = vehicleCache.filter(v =>
    v.year === year &&
    v.make?.toLowerCase().includes(makeLower) &&
    v.model?.toLowerCase().includes(modelFirst)
  );
  if (matches.length === 1) return matches[0];
  if (matches.length > 1) {
    console.log(`  ⚠ AMBIGUOUS: ${matches.length} vehicles match "${year} ${make} ${model}":`);
    for (const m of matches) {
      console.log(`    - ${m.year} ${m.make} ${m.model} (${m.vin || 'no VIN'}) → ${m.id}`);
    }
    console.log(`  Skipping — use --vehicle-id <uuid> to specify which vehicle.`);
    return null;
  }
  return null;
}

async function findVehicle(year, make, model, albumName = null) {
  // Use cache if populated (preferred — avoids DNS issues during long runs)
  if (vehicleCache && vehicleCache.length > 0) return findVehicleCached(year, make, model, albumName);

  // Fallback to live query (scoped to owner)
  const { data: exact } = await supabase
    .from('vehicles')
    .select('id, year, make, model, vin')
    .eq('owner_id', USER_ID)
    .neq('status', 'merged')      // see loadVehicleCache: no merged/soft-deleted targets
    .is('deleted_at', null)
    .eq('year', year)
    .ilike('make', `%${make}%`)
    .ilike('model', `%${model.split(' ')[0]}%`)
    .limit(5);

  if (exact && exact.length === 1) return exact[0];
  if (exact && exact.length > 1) {
    console.log(`  ⚠ AMBIGUOUS: ${exact.length} vehicles match "${year} ${make} ${model}":`);
    for (const m of exact) {
      console.log(`    - ${m.year} ${m.make} ${m.model} (${m.vin || 'no VIN'}) → ${m.id}`);
    }
    console.log(`  Skipping — use --vehicle-id <uuid> to specify which vehicle.`);
    return null;
  }
  return null;
}

// ─── Photo metadata from osxphotos ──────────────────────────────────────────

function queryAlbumMetadata(albumName) {
  console.log(`  Querying osxphotos metadata for "${albumName}"...`);
  const result = spawnSync('osxphotos', [
    'query', '--album', albumName, '--json',
  ], { encoding: 'utf8', stdio: 'pipe', maxBuffer: 100 * 1024 * 1024 });

  if (result.status !== 0) {
    console.error('  osxphotos query error:', result.stderr?.slice(0, 200));
    return new Map();
  }

  let photos;
  try {
    photos = JSON.parse(result.stdout);
  } catch (e) {
    console.error('  Failed to parse osxphotos JSON');
    return new Map();
  }

  const metaMap = new Map();
  let unbound = 0;
  for (const photo of photos) {
    const id = assetId(photo.uuid);
    if (!id) { unbound++; continue; }
    // Duplicate metadata for one UUID is ambiguous, including after case folding.
    if (metaMap.has(id)) unbound += metaMap.get(id) ? 2 : 1;
    metaMap.set(id, metaMap.has(id) ? null : extractPhotoMeta(photo));
  }
  if (unbound) console.warn(`  Held ${unbound} metadata records without a unique asset UUID`);
  console.log(`  Metadata: ${photos.length} items`);
  return metaMap;
}

function extractPhotoMeta(p) {
  // osxphotos place is a nested object: { name, address_str, address: { city, state_province, street, ... } }
  const place = p.place || {};
  let locationName = null;
  if (typeof place === 'string') {
    locationName = place;
  } else if (place.address_str) {
    locationName = place.address_str;
  } else if (place.name) {
    locationName = place.name;
  } else {
    const addr = place.address || {};
    const parts = [addr.street, addr.city, addr.state_province, addr.country].filter(Boolean);
    if (parts.length > 0) locationName = parts.join(', ');
  }

  // Build EXIF-style metadata object
  const exifData = {};
  const exif = p.exif_info || {};
  if (exif.camera_make) exifData.camera_make = exif.camera_make;
  if (exif.camera_model) exifData.camera_model = exif.camera_model;
  if (exif.lens_model) exifData.lens_model = exif.lens_model;
  if (exif.focal_length) exifData.focal_length = exif.focal_length;
  if (exif.aperture) exifData.aperture = exif.aperture;
  if (exif.iso) exifData.iso = exif.iso;
  if (exif.shutter_speed) exifData.shutter_speed = exif.shutter_speed;
  if (exif.flash_fired != null) exifData.flash_fired = exif.flash_fired;
  // GPS data stored in exif for downstream processing
  if (p.latitude != null) exifData.location = { latitude: p.latitude, longitude: p.longitude };
  // Dimensions
  if (p.height) exifData.height = p.height;
  if (p.width) exifData.width = p.width;
  // osxphotos-specific enrichments
  if (p.score) exifData.score = p.score;
  if (p.labels) exifData.labels = p.labels;

  // True capture instant: prefer osxphotos' `date_original` (never-rewritten
  // EXIF DateTimeOriginal), then exif_info.date (same value, nested), and
  // only fall back to `p.date` — Apple's MUTABLE internal date, which gets
  // reset on iCloud restore/migration/library merge and does not represent
  // when the photo was actually taken.
  const takenAt = p.date_original || exif.date || p.date || null;

  return {
    uuid: p.uuid,
    original_filename: p.original_filename || p.filename,
    latitude: p.latitude ?? null,
    longitude: p.longitude ?? null,
    taken_at: takenAt,
    location_name: locationName,
    exif_data: Object.keys(exifData).length > 0 ? exifData : null,
  };
}

// ─── Photo export ────────────────────────────────────────────────────────────

function exportAlbum(albumName, destDir, downloadFromICloud = false) {
  mkdirSync(destDir, { recursive: true });
  console.log(`  Exporting "${albumName}" → ${destDir}${downloadFromICloud ? ' (downloading from iCloud)' : ''}`);

  // Ask the exporter for an asset-bound name before it can collide. Preserve
  // both original and edited renditions. No overwrite or shell interpolation.
  const result = spawnSync('osxphotos', [
    'export', destDir, '--album', albumName, '--filename', '{uuid}', '--edited-suffix', '_edited',
    ...(downloadFromICloud ? ['--download-missing'] : []),
  ], { stdio: ['pipe', 'ignore', 'ignore'], ...(downloadFromICloud && { input: 'y\n', timeout: 1800000 }) });
  if (result.status !== 0) console.error('  Album export did not finish. No uploads attempted.');
  return result.status === 0;
}

function prepareFile(srcDir, destDir, file, metaMap) {
  const match = /^([a-f0-9-]+)(_edited)?\.(heic|jpe?g|png)$/i.exec(file);
  const meta = match && metaMap.get(assetId(match[1]));
  if (!meta) return null;
  let filePath = join(srcDir, file);
  const filename = file.replace(/\.heic$/i, '.jpg');
  if (filename !== file) {
    // Never mix converted files with copied JPEGs, even for one rendition.
    const out = join(destDir, file + '.jpg');
    if (existsSync(out)) return null;
    const converted = spawnSync('sips', ['-s', 'format', 'jpeg', filePath, '--out', out, '-s', 'formatOptions', '85']);
    if (converted.status !== 0) return null;
    filePath = out;
  }
  const bytes = readFileSync(filePath);
  if (!bytes.length || isPlistExport(bytes)) return null;
  return { filename, filePath, meta, sha: digest(bytes), objectMd5: libraryObjectMd5(bytes), size: bytes.length,
    mimeType: /\.png$/i.test(filename) ? 'image/png' : 'image/jpeg' };
}

async function uploadPhotos(vehicleId, srcDir, destDir, metaMap, albumName, sync) {
  const files = readdirSync(srcDir).filter(f => /\.(heic|jpe?g|png)$/i.test(f));
  const missing = new Set([...metaMap].filter(([, meta]) => /\.(heic|jpe?g|png)$/i.test(meta?.original_filename))
    .map(([id]) => id));
  let uploaded = 0, reused = 0, skipped = 0, errors = 0, consecutiveErrors = 0;
  const receipts = new Map();
  const confirmed = new Set();
  // Keep the existing serial transfer bound. Batch only indexed receipt
  // reads, and retain hashes and receipts in memory, never the album bytes.
  for (let i = 0; i < files.length; i += RECEIPT_BATCH) {
    const batch = [];
    for (const file of files.slice(i, i + RECEIPT_BATCH)) {
      let item;
      try { item = prepareFile(srcDir, destDir, file, metaMap); }
      catch { /* Count unreadable exports as held alongside failed conversions. */ }
      if (item) {
        missing.delete(assetId(item.meta.uuid));
        batch.push(item);
      } else errors++;
    }
    const hashes = [...new Set(batch.map(item => item.sha).filter(hash => !receipts.has(hash)))];
    if (hashes.length) {
      const current = await withRetry(() => currentReceipts(hashes), 'album receipts');
      for (const hash of hashes) receipts.set(hash, current.get(hash) ?? { assets: new Map() });
    }
    for (const item of batch) {
      const receipt = receipts.get(item.sha);
      const result = await withRetry(async () => {
        const outcome = await ingestThroughIdentityFirst(item, receipt, albumName, vehicleId);
        if (!outcome.ok && !receipt.held && !['export_changed', 'source_receipt_requires_reconciliation',
          'unconfirmed_existing_object', 'library_object_conflict', 'invalid_library_object_proof',
          'unconfirmed_library_object', 'library_object_digest_conflict'].includes(outcome.err)) throw new Error('intake failed');
        return outcome;
      }, 'album intake').catch(() => ({ ok: false }));
      if (!result.ok) {
        errors++;
        if (++consecutiveErrors >= 30) throw new Error('30 consecutive intake failures. Remaining files held for retry.');
        continue;
      }
      consecutiveErrors = 0;
      confirmed.add(receipt.row.id);
      if (result.skipped) skipped++;
      else if (result.dup) reused++;
      else uploaded++;
    }
  }
  if (missing.size) console.warn(`  Missing usable exports for ${missing.size} expected Photos items. Retry the album.`);
  console.log(`  Done: ${uploaded} new, ${reused} additional appearances, ${skipped} confirmed, ${errors} held`);
  const summary = { uploaded, reused, skipped, errors, missing: missing.size, total: files.length };
  if (sync || !uploaded) return summary;

  // Set primary if none exists
  const { count: primaryCount } = await supabase
    .from('vehicle_images')
    .select('*', { count: 'exact', head: true })
    .eq('vehicle_id', vehicleId)
    .eq('is_primary', true);

  if (primaryCount === 0) {
    const { data: first } = await supabase
      .from('vehicle_images')
      .select('id,file_hash,image_url')
      .eq('vehicle_id', vehicleId)
      .eq('user_id', USER_ID)
      .eq('source', 'iphoto')
      .order('created_at', { ascending: true })
      .limit(1)
      .single();
    // The oldest row could be a placeholder left by an earlier import.
    const receipt = receipts.get(first?.file_hash);
    if (first && confirmed.has(first.id) && receipt?.row?.id === first.id &&
        first.image_url === supabase.storage.from(BUCKET).getPublicUrl(receipt.storagePath).data.publicUrl) {
      await supabase.from('vehicle_images').update({ is_primary: true })
        .eq('id', first.id).eq('vehicle_id', vehicleId).eq('user_id', USER_ID).eq('source', 'iphoto')
        .eq('file_hash', first.file_hash).eq('image_url', first.image_url)
        .eq('is_superseded', false).is('superseded_by', null);
    }
  }

  return summary;
}

// ─── Vehicle/Album mismatch guard ────────────────────────────────────────────

async function validateVehicleAlbumMatch(vehicleId, albumName) {
  const parsed = parseAlbumName(albumName);
  if (!parsed) return; // Can't validate unparseable album names

  // Fetch the target vehicle
  const { data: vehicle, error } = await supabase
    .from('vehicles')
    .select('id, year, make, model, vin')
    .eq('id', vehicleId)
    .single();

  if (error || !vehicle) {
    console.error(`  ⚠ Vehicle ${vehicleId} not found in database!`);
    process.exit(1);
  }

  // Check year match
  if (vehicle.year && parsed.year !== vehicle.year) {
    console.error(`  ⚠ MISMATCH: Album year ${parsed.year} ≠ vehicle year ${vehicle.year}`);
    console.error(`    Album:   "${albumName}"`);
    console.error(`    Vehicle: ${vehicle.year} ${vehicle.make} ${vehicle.model} (${vehicle.vin || 'no VIN'})`);
    console.error(`    Pass --force to override this check.`);
    process.exit(1);
  }

  // Check model match (first word, case-insensitive)
  const albumModelFirst = parsed.model.split(' ')[0].toLowerCase();
  const vehicleModelFirst = (vehicle.model || '').split(' ')[0].toLowerCase();
  if (vehicleModelFirst && albumModelFirst !== vehicleModelFirst) {
    console.error(`  ⚠ MISMATCH: Album model "${parsed.model}" ≠ vehicle model "${vehicle.model}"`);
    console.error(`    Album:   "${albumName}" → ${parsed.year} ${parsed.make} ${parsed.model}`);
    console.error(`    Vehicle: ${vehicle.year} ${vehicle.make} ${vehicle.model} (${vehicle.vin || 'no VIN'})`);
    console.error(`    These look like different vehicles. Pass --force to override this check.`);
    process.exit(1);
  }

  console.log(`  ✓ Album matches vehicle: ${vehicle.year} ${vehicle.make} ${vehicle.model} (${vehicle.vin || 'no VIN'})`);
}

// ─── Main ────────────────────────────────────────────────────────────────────

async function processAlbum(albumName, vehicleId = null) {
  console.log(`\nAlbum: "${albumName}"`);

  if (!vehicleId) {
    const parsed = parseAlbumName(albumName);
    if (!parsed) {
      console.log('  Could not parse album name, skipping');
      return null;
    }
    console.log(`  Parsed: ${parsed.year} ${parsed.make} ${parsed.model}`);
    const match = await findVehicle(parsed.year, parsed.make, parsed.model, albumName);
    if (!match) {
      console.log(`  No vehicle match found in DB — skipping (add vehicle first or pass --vehicle-id)`);
      return null;
    }
    vehicleId = match.id;
    console.log(`  Matched: ${match.year} ${match.make} ${match.model} (${match.vin || 'no VIN'}) → ${match.id}`);
  } else if (!flag('--force')) {
    // Explicit vehicle-id provided — validate it matches the album
    await validateVehicleAlbumMatch(vehicleId, albumName);
  }

  return importAlbum(albumName, vehicleId, false);
}

async function importAlbum(albumName, vehicleId, sync) {
  const metaMap = queryAlbumMetadata(albumName);
  if (!metaMap.size) { console.warn('  No identified assets. Album held.'); return null; }
  const temp = mkdtempSync(join(os.tmpdir(), 'iphoto_intake_'));
  try {
    const exported = join(temp, 'export');
    if (!exportAlbum(albumName, exported, sync || flag('--download-missing'))) return null;
    return await uploadPhotos(vehicleId, exported, temp, metaMap, albumName, sync);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}

// ─── GPS Backfill for existing images ────────────────────────────────────────

async function backfillAlbumGps(albumName, vehicleId = null) {
  console.log(`\nBackfill GPS: "${albumName}"`);

  if (!vehicleId) {
    const parsed = parseAlbumName(albumName);
    if (!parsed) { console.log('  Could not parse album name, skipping'); return 0; }
    const match = await findVehicle(parsed.year, parsed.make, parsed.model);
    if (!match) { console.log('  No vehicle match found in DB — skipping'); return 0; }
    vehicleId = match.id;
    console.log(`  Vehicle: ${match.year} ${match.make} ${match.model} → ${match.id}`);
  } else if (!flag('--force')) {
    await validateVehicleAlbumMatch(vehicleId, albumName);
  }

  // Get existing iphoto images missing GPS
  const { data: images, error } = await supabase
    .from('vehicle_images')
    .select('id,file_hash,uuid:exif_data->>uuid')
    .eq('user_id', USER_ID)
    .eq('vehicle_id', vehicleId)
    .eq('source', 'iphoto')
    .is('latitude', null);

  if (error || !images?.length) {
    console.log(`  ${images?.length === 0 ? 'All images already have GPS' : 'Error fetching images'}`);
    return 0;
  }
  console.log(`  ${images.length} images missing GPS`);

  // Query osxphotos metadata
  const metaMap = queryAlbumMetadata(albumName);
  if (metaMap.size === 0) { console.log('  No metadata available'); return 0; }

  let updated = 0, noMatch = 0;
  for (let i = 0; i < images.length; i += RECEIPT_BATCH) {
    const batch = images.slice(i, i + RECEIPT_BATCH);
    const hashes = batch.filter(img => metaMap.get(assetId(img.uuid)) && /^[a-f0-9]{64}$/.test(img.file_hash))
      .map(img => img.file_hash);
    const receipts = hashes.length ? await currentReceipts(hashes) : new Map();
    for (const img of batch) {
      const uuid = assetId(img.uuid);
      const meta = metaMap.get(uuid);
      const receipt = receipts.get(img.file_hash);
      // A file name cannot authorize GPS or credit. Leave shared leaves,
      // legacy rows and any existing testimony alone.
      if (meta?.latitude == null || meta.longitude == null || !img.id || receipt?.row?.id !== img.id ||
          receipt.sourceCount !== 1 || !receipt.assets.has(uuid) ||
          !['.jpg', '.png'].some(ext => receipt.row.storage_path === objectPath(img.file_hash, ext))) {
        noMatch++;
        continue;
      }
      const { error: upErr, data } = await supabase.from('vehicle_images')
        .update({ latitude: meta.latitude, longitude: meta.longitude })
        .eq('id', img.id).eq('user_id', USER_ID).eq('source', 'iphoto').eq('vehicle_id', vehicleId)
        .eq('file_hash', img.file_hash).eq('image_identity_id', receipt.row.image_identity_id)
        .eq('image_url', receipt.row.image_url).eq('exif_data->>uuid', img.uuid)
        .eq('is_superseded', false).is('superseded_by', null)
        .is('latitude', null).is('longitude', null).select('id');
      if (!upErr && data?.[0]?.id === img.id) updated++;
      else noMatch++;
    }
  }
  console.log(`  Updated ${updated}/${images.length} images with GPS (${noMatch} no metadata match)`);
  return updated;
}

// ─── Map-only mode (GPS metadata without image upload) ──────────────────────

async function mapOnlyAlbum(albumName, vehicleId = null) {
  console.log(`\nMap-only: "${albumName}"`);

  if (!vehicleId) {
    const parsed = parseAlbumName(albumName);
    if (!parsed) { console.log('  Could not parse album name, skipping'); return 0; }
    const match = await findVehicle(parsed.year, parsed.make, parsed.model);
    if (!match) { console.log('  No vehicle match in DB — skipping'); return 0; }
    vehicleId = match.id;
    console.log(`  Vehicle: ${match.year} ${match.make} ${match.model} → ${match.id}`);
  } else if (!flag('--force')) {
    await validateVehicleAlbumMatch(vehicleId, albumName);
  }

  const metaMap = queryAlbumMetadata(albumName);
  if (metaMap.size === 0) { console.log('  No metadata available'); return 0; }

  const mappings = [];
  for (const [uuid, meta] of metaMap) {
    if (meta?.latitude == null || meta.longitude == null) continue;
    mappings.push({
      photos_asset_uuid: uuid,
      file_name: uuid + '.jpg',
      original_filename: meta.original_filename,
      latitude: meta.latitude,
      longitude: meta.longitude,
      ...(meta.location_name && { location_name: meta.location_name }),
      ...(meta.taken_at && { taken_at: meta.taken_at }),
      ...(meta.exif_data && { exif_data: meta.exif_data }),
    });
  }

  // Write to local JSON file instead of DB (no more placeholder URLs)
  const mappingDir = join(process.cwd(), 'data', 'iphoto-mappings');
  if (!existsSync(mappingDir)) mkdirSync(mappingDir, { recursive: true });
  const mappingFile = join(mappingDir, `${vehicleId}.json`);

  // Unattributed legacy entries stay untouched. A damaged file is never
  // replaced with an empty map, and two UUIDs can share an original name.
  const saved = existsSync(mappingFile) ? JSON.parse(readFileSync(mappingFile, 'utf8')) : [];
  const existing = new Set(saved.map(r => assetId(r.photos_asset_uuid)));
  const added = mappings.filter(r => !existing.has(r.photos_asset_uuid));
  if (added.length) writeFileSync(mappingFile, JSON.stringify([...saved, ...added], null, 2), { mode: 0o600 });
  console.log(`  Saved ${added.length} additional asset mappings`);
  return added.length;
}

// Sync uses the same UUID-bound intake. A legacy placeholder's name is
// insufficient to authorize a write to its row or removal of a local map.
async function syncAlbum(albumName, vehicleId = null) {
  console.log(`\nSync: "${albumName}"`);

  if (!vehicleId) {
    const parsed = parseAlbumName(albumName);
    if (!parsed) { console.log('  Could not parse album name, skipping'); return null; }
    const match = await findVehicle(parsed.year, parsed.make, parsed.model);
    if (!match) { console.log('  No vehicle match in DB — skipping'); return null; }
    vehicleId = match.id;
    console.log(`  Vehicle: ${match.year} ${match.make} ${match.model} → ${match.id}`);
  } else if (!flag('--force')) {
    await validateVehicleAlbumMatch(vehicleId, albumName);
  }

  return importAlbum(albumName, vehicleId, true);
}

// ─── Entry point ─────────────────────────────────────────────────────────────

if (flag('--backfill-gps')) {
  const albumName = arg('--album');
  const vehicleId = arg('--vehicle-id');
  if (albumName) {
    await backfillAlbumGps(albumName, vehicleId);
  } else {
    // Backfill ALL albums
    const albums = listAlbums();
    console.log(`Backfilling GPS for ${albums.length} vehicle albums...`);
    let total = 0;
    for (const a of albums) {
      const count = await backfillAlbumGps(a.name);
      total += count;
    }
    console.log(`\nTotal backfilled: ${total} images`);
  }

} else if (flag('--sync')) {
  const albumName = arg('--album');
  const vehicleId = arg('--vehicle-id');
  const albums = albumName ? null : listAlbums();
  await loadVehicleCache(albums || [{ name: albumName }]);
  if (albumName) {
    await syncAlbum(albumName, vehicleId);
  } else {
    console.log(`Syncing ${albums.length} vehicle albums (download from iCloud → upload)...`);
    let totalUploaded = 0, totalReused = 0, albumsDone = 0;
    for (const a of albums) {
      const result = await syncAlbum(a.name);
      if (result) {
        totalUploaded += result.uploaded;
        totalReused += result.reused;
        albumsDone++;
      }
    }
    console.log(`\nTotal: ${totalUploaded} new photos, ${totalReused} additional appearances across ${albumsDone} albums`);
  }

} else if (flag('--map-only')) {
  const albumName = arg('--album');
  if (albumName) {
    const vehicleId = arg('--vehicle-id');
    await mapOnlyAlbum(albumName, vehicleId);
  } else {
    const albums = listAlbums();
    console.log(`Mapping GPS for ${albums.length} vehicle albums (no image upload)...`);
    let total = 0, albumsDone = 0;
    for (const a of albums) {
      const count = await mapOnlyAlbum(a.name);
      total += count;
      if (count > 0) albumsDone++;
    }
    console.log(`\nTotal: ${total} photo pins mapped across ${albumsDone} albums`);
  }

} else if (flag('--list')) {
  const albums = listAlbums();
  console.log(`\n${albums.length} vehicle albums:\n`);
  for (const a of albums) {
    const parsed = parseAlbumName(a.name);
    const tag = parsed ? `${parsed.year} ${parsed.make} ${parsed.model}` : '?';
    console.log(`  [${a.count.toString().padStart(4)}] "${a.name}" → ${tag}`);
  }

} else if (flag('--album')) {
  const albumName = arg('--album');
  const vehicleId = arg('--vehicle-id');
  if (!albumName) { console.error('--album requires a value'); process.exit(1); }
  await processAlbum(albumName, vehicleId);

} else if (flag('--all')) {
  const albums = listAlbums();
  await loadVehicleCache(albums);
  console.log(`Processing ${albums.length} vehicle albums...`);
  let matched = 0, skipped = 0;
  for (const a of albums) {
    const result = await processAlbum(a.name);
    if (result) matched++;
    else skipped++;
  }
  console.log(`\nDone: ${matched} matched, ${skipped} skipped`);

} else {
  console.log(`
iPhoto intake for Nuke

Usage:
  node scripts/iphoto-intake.mjs --list
  node scripts/iphoto-intake.mjs --album "1977 K5 Chevrolet Blazer"
  node scripts/iphoto-intake.mjs --album "..." --vehicle-id <uuid>
  node scripts/iphoto-intake.mjs --all

GPS backfill (update existing images with GPS from Apple Photos):
  node scripts/iphoto-intake.mjs --backfill-gps                          # all albums
  node scripts/iphoto-intake.mjs --backfill-gps --album "1984 Chevrolet K20 LWB "

Map-only mode (GPS metadata without image upload — works with iCloud-only photos):
  node scripts/iphoto-intake.mjs --map-only                              # all albums
  node scripts/iphoto-intake.mjs --map-only --album "1968 Porsche 911"

Full sync (download from iCloud → convert → identity-first upload):
  node scripts/iphoto-intake.mjs --sync                                  # all albums
  node scripts/iphoto-intake.mjs --sync --album "1977 K5 Chevrolet Blazer"
  `);
}
