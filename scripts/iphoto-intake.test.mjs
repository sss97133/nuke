import test from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const a = 'aaaaaaaa-1111-4111-8111-111111111111', b = 'bbbbbbbb-2222-4222-8222-222222222222';
const photo = (uuid, name, latitude) => ({
  uuid, original_filename: name, filename: uuid + '.jpg', latitude, longitude: 7,
  date_original: '2021-01-02T03:04:05Z', date: '2026-01-01T00:00:00Z',
});
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const red = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC', 'base64');
const blue = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC', 'base64');

// Exercise the actual CLI entry points. Replace only the external boundaries.
// No shell, Photos, auth client, resolver, credentials or server is needed.
let run = 0;
async function album(t) {
  const dir = mkdtempSync(join(tmpdir(), 'album-test-'));
  const cwd = process.cwd(), argv = process.argv;
  const f = {
    photos: [], exports: {}, calls: [], updates: [], objects: new Map(), uploads: 0, downloads: 0,
    rows: [], appearances: [], holds: [], logs: [], probes: 0, primaryCount: 1, dir,
  };
  const bucket = {
    getPublicUrl: path => ({ data: { publicUrl: 'https://storage.invalid/' + path } }),
    async exists(path) {
      f.probes++;
      return { data: f.objects.has(path) };
    },
    async upload(path, bytes, opts) {
      f.uploads++;
      assert.equal(opts.upsert, false);
      if (f.objects.has(path)) return { error: { statusCode: 409 } };
      f.objects.set(path, bytes);
      return { data: { path } };
    },
    async download(path) {
      f.downloads++;
      return f.objects.has(path) ? { data: new Blob([f.objects.get(path)]) } : { error: 'absent' };
    },
  };
  const db = {
    storage: { from: () => bucket },
    from(table) {
      const tables = { vehicles: [], vehicle_images: f.rows, image_appearances: f.appearances,
        vehicle_image_byte_mismatches: f.holds };
      let rows = tables[table], primary = false, patch;
      assert.ok(rows);
      const q = {
        select(_fields, options) { primary = options?.head; return q; },
        eq(key, value) {
          rows = rows.filter(r => r[key] === value);
          return q;
        },
        in(key, values) { rows = rows.filter(r => values.includes(r[key])); return q; },
        is(key, value) { return q.eq(key, value); },
        neq(key, v) { rows = rows.filter(r => r[key] !== v); return q; },
        range() { return q; },
        order() { return q; },
        limit(n) { rows = rows.slice(0, n); return q; },
        single() { return { data: rows[0] }; },
        update(value) { patch = value; return q; },
        then(yes, no) {
          if (patch) f.updates.push({ patch, ids: rows.map(r => r.id) });
          const count = primary ? f.primaryCount : rows.length + Number(f.partial === table);
          return Promise.resolve({ data: rows, count }).then(yes, no);
        },
      };
      return q;
    },
    async rpc(name, args) {
      if (name === 'photo_copy_matches') return { data: f.blanked?.[args.p_stored_sha256] === args.p_original_sha256, error: null };
      const { p_payload: p } = args;
      assert.equal(name, 'ingest_image_identity_first');
      f.calls.push(p);
      if (f.refuse) return { error: { message: 'unavailable' } };
      const h = p.content_sha256;
      let row = f.rows.find(r => r.file_hash === h && r.user_id === p.user_id);
      const reused = !!row;
      if (!row) {
        row = { id: 'row-' + h, image_identity_id: 'identity-' + h, file_hash: h,
          file_size: p.file_size_bytes, storage_path: p.storage_path, image_url: p.image_url,
          user_id: p.user_id, source: p.source, is_superseded: false, superseded_by: null,
          uuid: p.exif_data.uuid, 'exif_data->>uuid': p.exif_data.uuid };
        f.rows.push(row);
      }
      const id = 'appearance-' + h + '-' + p.source_identifier;
      if (!f.appearances.some(r => r.id === id)) f.appearances.push({
        id, source_identifier: p.source_identifier, content_hash: h, image_identity_id: row.image_identity_id,
        seen_by: p.user_id, source_type: p.source_type, 'metadata->>channel': p.source,
      });
      if (f.dropReply) { f.dropReply = false; return { error: { message: 'lost' } }; }
      return { data: { ok: true, processing_mode: 'automatic', image_id: row.id, identity_id: row.image_identity_id,
        appearance_id: f.wrongReceipt ? f.appearances[0].id : id, reused_leaf: reused } };
    },
  };
  const spawn = (cmd, args) => {
    if (cmd === 'sips') {
      writeFileSync(args[args.indexOf('--out') + 1], readFileSync(args[3]));
      return { status: 0 };
    }
    assert.equal(cmd, 'osxphotos');
    if (args[0] === 'query') return { status: 0, stdout: JSON.stringify(f.photos) };
    assert.equal(args[0], 'export');
    assert.equal(args[args.indexOf('--filename') + 1], '{uuid}');
    assert.ok(!args.includes('--overwrite'));
    assert.ok(args[1].startsWith(dir + '/'));
    for (const [file, bytes] of Object.entries(f.exports)) writeFileSync(join(args[1], file), bytes);
    return { status: 0 };
  };
  const stubs = {
    'child_process': 'export const execSync=()=>{throw Error("unexpected command")}, spawnSync=(...a)=>globalThis.albumTest.spawn(...a)',
    '@supabase/supabase-js': 'export const createClient=()=>globalThis.albumTest.db',
    'node-fetch': 'export default ()=>{throw Error("unexpected network")}',
    os: 'export default {tmpdir:()=>globalThis.albumTest.dir}',
    dns: 'export default {Resolver:class {setServers(){}},lookup(){}}',
  };
  const hooks = registerHooks({ resolve(name, ctx, next) {
    if (!Object.hasOwn(stubs, name)) return next(name, ctx);
    return { shortCircuit: true, url: 'data:text/javascript,' + encodeURIComponent(stubs[name]) };
  } });
  globalThis.albumTest = { dir, db, spawn };
  process.chdir(dir);
  t.mock.method(console, 'log', (...args) => f.logs.push(args.join(' ')));
  t.mock.method(console, 'warn', (...args) => f.logs.push(args.join(' ')));
  t.mock.method(globalThis, 'setTimeout', fn => queueMicrotask(fn));
  t.after(() => {
    hooks.deregister();
    delete globalThis.albumTest;
    process.argv = argv;
    process.chdir(cwd);
    rmSync(dir, { recursive: true, force: true });
  });
  f.run = async (...flags) => {
    process.argv = ['node', 'iphoto-intake.mjs', '--album', 'Fixture', '--vehicle-id', 'target', ...flags];
    await import('./iphoto-intake.mjs?test=' + ++run);
  };
  return f;
}

for (const flags of [[], ['--sync']]) {
  test((flags[0] ?? '--album') + ' keeps same-name assets distinct and retries without another transfer', async t => {
    const f = await album(t);
    f.photos = [photo(a, 'same.png', 0), photo(b, 'same.png', 12)];
    f.exports = { [a.toUpperCase() + '.PNG']: red, [b + '.png']: blue };
    f.rows.push({ file_name: 'same.png', source: 'iphoto', vehicle_id: 'target', file_hash: sha(Buffer.from('other')) });
    await f.run(...flags);
    assert.equal(f.calls.length, 2);
    for (const [id, bytes, lat] of [[a, red, 0], [b, blue, 12]]) {
      const p = f.calls.find(x => x.source_identifier === id);
      assert.equal(p.content_sha256, sha(bytes));
      assert.equal(p.library_object_md5, createHash('md5').update(bytes).digest('hex'));
      assert.deepEqual(f.objects.get(p.storage_path), bytes);
      assert.equal(p.gps_latitude, lat);
      assert.equal(p.original_filename, 'same.png');
      assert.equal(p.exif_data.uuid, id);
      assert.equal(p.taken_at, '2021-01-02T03:04:05Z');
      assert.equal(p.owner_verified, true);
      assert.equal(p.exif_data.suggested_vehicle_id, 'target');
      assert.equal('vehicle_id' in p || 'documented_by_user_id' in p, false);
    }
    await f.run(...flags);
    assert.deepEqual([f.uploads, f.downloads, f.calls.length, f.probes], [2, 0, 2, 2]);
  });
}

test('two Photos assets with identical bytes get separate appearances, including after a lost response', async t => {
  const f = await album(t);
  f.dropReply = true;
  f.photos = [photo(a, 'first.png', 1), photo(b, 'second.png', 2)];
  f.exports = { [a + '.png']: red, [b + '.png']: red };
  await f.run();
  assert.equal(f.rows.length, 1);
  assert.deepEqual(f.appearances.map(r => r.source_identifier).sort(), [a, b]);
  assert.deepEqual([f.uploads, f.downloads, f.calls.length], [1, 0, 3]);
  await f.run('--sync');
  assert.deepEqual([f.uploads, f.downloads, f.calls.length], [1, 0, 3]);
});

test('HEIC conversion cannot overwrite a JPEG or confuse the original with an edit', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.HEIC', 1), photo(b, 'same.jpg', 2)];
  f.exports = { [a + '.HEIC']: red, [b + '.jpg']: blue, [a + '_edited.jpeg']: blue };
  await f.run('--sync');
  assert.equal(f.objects.size, 2);
  assert.equal(f.calls.length, 3);
  assert.deepEqual(f.calls.filter(p => p.source_identifier === a).map(p => p.content_sha256).sort(), [sha(red), sha(blue)].sort());
  for (const p of f.calls) {
    assert.equal(p.library_object_md5, createHash('md5').update(f.objects.get(p.storage_path)).digest('hex'));
  }
  assert.equal(f.calls.find(p => p.source_identifier === b).gps_latitude, 2);
  assert.equal(f.calls.find(p => p.content_sha256 === sha(red)).original_filename, 'same.HEIC');
});

test('ambiguous and unidentified items never reach storage or a legacy placeholder', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.jpg', 1), photo(a.toUpperCase(), 'same.jpg', 2), photo(null, 'same.jpg', 3)];
  f.exports = { [a + '.jpg']: red, 'same.jpg': blue };
  f.rows.push({ id: 'legacy', file_name: 'same.jpg', source: 'iphoto', vehicle_id: 'target', latitude: null,
    image_url: 'https://placeholder.nuke.app/unknown' });
  await f.run('--sync');
  assert.deepEqual([f.uploads, f.calls.length, f.updates.length], [0, 0, 0]);
  assert.ok(f.logs.some(line => line.includes('2 held')));
});

test('a different UUID needs an appearance even when the file is confirmed. A byte hold blocks reuse', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1), photo(b, 'same.png', 2)];
  f.exports = { [a + '.png']: red };
  await f.run();
  assert.ok(f.logs.some(line => line.includes('Missing usable exports for 1')));
  f.exports = { [b + '.png']: red };
  await f.run();
  assert.deepEqual([f.uploads, f.calls.length, f.appearances.length], [1, 2, 2]);
  f.holds.push({ image_id: f.rows[0].id });
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  assert.equal(f.calls.length, 2);
  Object.assign(f.rows[0], { vehicle_id: 'target', latitude: null, longitude: null });
  await f.run('--backfill-gps');
  assert.equal(f.updates.length, 0);
});

test('oldest placeholder stays untouched, GPS only backfills a single verified appearance', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 0), photo(b, 'same.png', 2)];
  f.exports = { [a + '.png']: red };
  await f.run();
  const row = f.rows[0];
  const blank = { vehicle_id: 'target', latitude: null, longitude: null, file_name: 'same.png' };
  Object.assign(row, blank);
  const placeholder = { ...blank, id: 'legacy', user_id: row.user_id, source: 'iphoto',
    image_url: 'https://placeholder.invalid/unbound' };
  f.rows.unshift(placeholder);
  f.primaryCount = 0;
  f.exports[b + '.png'] = blue;
  await f.run();
  await f.run('--sync');
  assert.deepEqual(f.updates, []);
  await f.run('--backfill-gps');
  assert.deepEqual(f.updates, [{ patch: { latitude: 0, longitude: 7 }, ids: [row.id] }]);
  // Repeat with a shared leaf. The fixture leaves the coordinates empty.
  f.exports[b + '.png'] = red;
  await f.run('--sync');
  await f.run('--backfill-gps');
  assert.equal(f.appearances.length, 3);
  assert.equal(f.updates.length, 1);
});

test('a stopped import retries the RPC from byte-verified storage without another upload', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1)];
  f.exports = { [a + '.png']: red };
  f.refuse = true;
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  assert.deepEqual([f.uploads, f.calls.length, f.rows.length], [1, 3, 0]);
  f.refuse = false;
  const [path] = f.objects.keys();
  f.objects.set(path, blue);
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  assert.equal(f.calls.length, 3);
  f.objects.set(path, red);
  await f.run('--sync');
  await f.run();
  assert.deepEqual([f.uploads, f.downloads, f.calls.length, f.rows.length], [1, 2, 4, 1]);
});

test('incomplete reads and a reused appearance ID cannot acknowledge another asset', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1), photo(b, 'same.png', 2)];
  f.exports = { [a + '.png']: red };
  await f.run();
  f.exports[b + '.png'] = red;
  f.partial = 'image_appearances';
  await assert.rejects(f.run('--sync'), /incomplete_receipt_read/);
  assert.deepEqual([f.uploads, f.calls.length], [1, 1]);
  f.partial = null;
  f.wrongReceipt = true;
  await f.run('--sync');
  assert.ok(f.logs.at(-1).includes('1 confirmed, 1 held'));
  assert.equal(f.uploads, 1);
});

test('legacy paths need matching bytes and inactive or ambiguous leaves cannot confirm delivery', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1)];
  f.exports = { [a + '.png']: red };
  await f.run();
  const row = f.rows[0];
  row.storage_path = row.storage_path.replace(sha(red), 'same');
  row.image_url = 'https://storage.invalid/' + row.storage_path;
  f.objects.set(row.storage_path, blue);
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  f.blanked = { [sha(blue)]: sha(red) }; // the same file, stored without its place
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 confirmed'));
  f.blanked = undefined;
  f.objects.set(row.storage_path, red);
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 confirmed'));
  row.is_superseded = true;
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  row.is_superseded = false;
  f.rows.push({ ...row, id: 'conflict' });
  await f.run();
  assert.ok(f.logs.at(-1).includes('1 held'));
  assert.deepEqual([f.uploads, f.downloads, f.calls.length], [1, 3, 1]);
});

test('a placeholder matching the digest still cannot authorize a sync or GPS update', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1)];
  f.exports = { [a + '.png']: red };
  await f.run();
  Object.assign(f.rows[0], { vehicle_id: 'target', latitude: null, longitude: null,
    image_url: 'https://placeholder.invalid/unbound', file_name: 'same.png' });
  await f.run('--sync');
  assert.ok(f.logs.at(-1).includes('1 held'));
  await f.run('--backfill-gps');
  assert.deepEqual([f.uploads, f.calls.length, f.updates.length], [1, 1, 0]);
});

test('another account’s appearance and a previous rendition cannot satisfy the current asset', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.png', 1)];
  f.exports = { [a + '.png']: red };
  await f.run();
  f.appearances[0].seen_by = 'another-account';
  f.appearances[0].id = 'foreign-appearance';
  await f.run();
  assert.deepEqual([f.uploads, f.downloads, f.calls.length, f.appearances.length], [1, 1, 2, 2]);
  f.exports[a + '.png'] = blue;
  await f.run('--sync');
  await f.run();
  assert.deepEqual(f.calls.map(c => c.content_sha256), [sha(red), sha(red), sha(blue)]);
  assert.equal(f.uploads, 2);
});

test('map-only preserves same-name UUIDs and earlier unowned mappings across retry and sync', async t => {
  const f = await album(t);
  f.photos = [photo(a, 'same.jpg', 1), photo(b, 'same.jpg', 2)];
  f.exports = { [a + '.jpg']: red, [b + '.jpg']: blue };
  const dir = join(f.dir, 'data', 'iphoto-mappings');
  mkdirSync(dir, { recursive: true });
  const path = join(dir, 'target.json');
  const prior = { file_name: 'same.jpg', latitude: 9 };
  writeFileSync(path, JSON.stringify([prior]));
  await f.run('--map-only');
  await f.run('--map-only');
  await f.run('--sync');
  const rows = JSON.parse(readFileSync(path));
  assert.deepEqual(rows[0], prior);
  assert.deepEqual(rows.slice(1).map(r => r.photos_asset_uuid), [a, b]);
});
