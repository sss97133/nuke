import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { verifyIdentityArtwork } from './verify-identity-artwork.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../nuke_frontend/public');
const sha = bytes => crypto.createHash('sha256').update(bytes).digest('base64');
const catalog = JSON.parse(await fs.readFile(path.join(root, 'stacks/makes/vehicle-identities.json')));
const clone = value => structuredClone(value);

async function imageRow(file, hash, kind = 'source', parent = null) {
  const assetPath = `/stacks/makes/${file}`;
  const bytes = await fs.readFile(path.join(root, assetPath));
  const meta = await sharp(bytes).metadata();
  return { id: crypto.randomUUID(), source_asset_id: parent, asset_kind: kind, asset_path: assetPath,
    sha256_base64: hash ?? sha(bytes), mime_type: `image/${meta.format}`, width: meta.width, height: meta.height };
}

async function retainedCase(file, text) {
  const entry = catalog.find(row => row.file === file);
  assert.ok(entry?.cutout, 'Retained crop must name its original');
  const source = await imageRow(entry.cutout.from, entry.sourceSha256Base64);
  const raster = await imageRow(file, entry.localSha256Base64, 'raster', source.id);
  const fontManifest = JSON.parse(await fs.readFile(path.join(root, 'fonts/period/manifest.json')));
  const assetPath = `/fonts/period/${fontManifest[entry.font].files[0]}`;
  const provenancePath = assetPath.replace('.woff2', '.provenance.json');
  const bytes = await fs.readFile(path.join(root, assetPath));
  const sidecar = await fs.readFile(path.join(root, provenancePath));
  const provenance = JSON.parse(sidecar);
  const origins = { traced: 0, derived: 0, designed: 0 };
  for (const g of Object.values(provenance.glyphs)) origins[g.provenance]++;
  const font = { id: crypto.randomUUID(), source_asset_id: source.id, asset_kind: 'font', asset_path: assetPath,
    sha256_base64: sha(bytes), mime_type: 'font/woff2', width: null, height: null,
    method_parameters: { family: provenance.family, authenticity: 'derived_reference_lettering',
      provenance_path: provenancePath, provenance_sha256_base64: sha(sidecar),
      supported_text: [text], glyph_origins: origins } };
  const assets = [source, raster, font];
  for (const g of Object.values(provenance.glyphs)) if (g.source
    && !assets.some(a => a.asset_path === `/stacks/makes/${g.source}`)) assets.push(await imageRow(g.source, g.sourceSha256Base64));
  return assets;
}

test('retained year, maker and model files verify through original/cutout/font/source-revision relationships', async () => {
  for (const [file, text] of [
    ['pontiac-1973-full-line-year-cut.png', '1973'],
    ['pontiac-firebird-tail-letters-1970-1973-cut.png', 'PONTIAC'],
    ['pontiac-firebird-fender-script-1971-1981-cut.png', 'Firebird'],
  ]) {
    const assets = await retainedCase(file, text);
    const before = JSON.stringify(assets);
    const result = await verifyIdentityArtwork(assets, root);
    assert.equal(result.revisions.length, assets.length);
    const font = result.revisions.find(r => r.glyph_origins);
    assert.ok(font.glyph_sources.length > 0);
    assert.ok(font.glyph_sources.every(w => assets.some(a => a.id === w.asset_id)));
    assert.equal(JSON.stringify(assets), before, 'Verification cannot select, admit or rewrite the input');
  }
});

test('refuses changed bytes, dimensions, MIME, duplicate ids and missing original', async () => {
  const assets = await retainedCase('pontiac-firebird-fender-script-1971-1981-cut.png', 'Firebird');
  const badHash = clone(assets); badHash[1].sha256_base64 = sha(Buffer.from('other bytes'));
  await assert.rejects(verifyIdentityArtwork(badHash, root), /SHA-256 mismatch/);
  const badSize = clone(assets); badSize[1].width++;
  await assert.rejects(verifyIdentityArtwork(badSize, root), /MIME\/dimensions/);
  const badMime = clone(assets); badMime[1].mime_type = 'image/jpeg';
  await assert.rejects(verifyIdentityArtwork(badMime, root), /MIME\/dimensions/);
  await assert.rejects(verifyIdentityArtwork([...assets, assets[0]], root), /duplicate artwork revision/);
  await assert.rejects(verifyIdentityArtwork(assets.slice(1), root), /original source revision/);
});

test('refuses provenance digest, origin-count, family, text and source-key mismatches', async () => {
  const assets = await retainedCase('pontiac-firebird-fender-script-1971-1981-cut.png', 'Firebird');
  for (const [change, error] of [
    [{ provenance_sha256_base64: sha(Buffer.from('other sidecar')) }, /SHA-256 mismatch/],
    [{ provenance_path: '/fonts/period/unrelated/Other.provenance.json' }, /provenance relationship/],
    [{ family: 'Unrelated family' }, /family or glyph inventory/],
    [{ glyph_origins: { traced: 1, derived: 1, designed: 1 } }, /glyph counts/],
    [{ supported_text: ['SUPER DUTY 455'] }, /glyph coverage/],
  ]) {
    const candidate = clone(assets);
    Object.assign(candidate[2].method_parameters, change);
    await assert.rejects(verifyIdentityArtwork(candidate, root), error);
  }
  await assert.rejects(verifyIdentityArtwork(assets.filter(a => a !== assets[1]), root), /unique artwork revision/);
});

test('rejects traversal and symlinks escaping retained public files', async () => {
  const temp = await fs.mkdtemp(path.join(os.tmpdir(), 'artwork-intake-'));
  try {
    const inside = path.join(temp, 'public'); await fs.mkdir(inside);
    const outside = path.join(temp, 'outside.png'); await fs.writeFile(outside, 'outside');
    await fs.symlink(outside, path.join(inside, 'escape.png'));
    const candidate = { id: crypto.randomUUID(), asset_kind: 'source', source_asset_id: null,
      asset_path: '/escape.png', sha256_base64: sha(Buffer.from('outside')) };
    await assert.rejects(verifyIdentityArtwork([candidate], inside), /escapes public root/);
    candidate.asset_path = '/../outside.png';
    await assert.rejects(verifyIdentityArtwork([candidate], inside), /Unsafe retained path/);
  } finally { await fs.rm(temp, { recursive: true, force: true }); }
});
