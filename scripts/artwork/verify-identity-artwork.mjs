#!/usr/bin/env node
// Read-only intake verification. No network, database, credentials or artwork selection.
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';

const imageMimes = { jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp' };
const digest = bytes => crypto.createHash('sha256').update(bytes).digest('base64');
const fail = message => { throw new Error(message); };

async function retainedFile(publicRoot, assetPath, expectedHash) {
  if (typeof assetPath !== 'string' || !assetPath.startsWith('/')
    || assetPath.split('/').some(part => part === '..' || part === '.') || assetPath.includes('\\')) fail('Unsafe retained path');
  const root = await fs.realpath(publicRoot);
  const candidate = path.resolve(root, `.${assetPath}`);
  const actual = await fs.realpath(candidate);
  if (!actual.startsWith(`${root}${path.sep}`) || !(await fs.lstat(candidate)).isFile()) fail('Retained file escapes public root or is not a regular file');
  const stat = await fs.stat(actual);
  if (stat.size < 1 || stat.size > 40 * 1024 * 1024) fail('Retained file size outside intake bounds');
  const bytes = await fs.readFile(actual);
  if (typeof expectedHash !== 'string' || digest(bytes) !== expectedHash) fail(`SHA-256 mismatch: ${assetPath}`);
  return bytes;
}

async function verifyFont(asset, bytes, publicRoot, assets) {
  const params = asset.method_parameters;
  const sidecarPath = asset.asset_path.replace(/\.(woff2|otf)$/, '.provenance.json');
  if (asset.width !== null || asset.height !== null || !params
    || !/^\/fonts\/period\/[a-z0-9][a-z0-9-]*\/[A-Za-z0-9][A-Za-z0-9._-]+\.(woff2|otf)$/.test(asset.asset_path)
    || params.authenticity !== 'derived_reference_lettering'
    || params.provenance_path !== sidecarPath || sidecarPath === asset.asset_path) fail('Invalid reference-font dimensions or provenance relationship');
  const signature = bytes.subarray(0, 4).toString('ascii');
  if (asset.mime_type === 'font/woff2') {
    if (!asset.asset_path.endsWith('.woff2') || bytes.length < 48 || signature !== 'wOF2'
      || bytes.readUInt32BE(8) !== bytes.length) fail('Invalid WOFF2 header or length');
  } else if (asset.mime_type === 'font/otf') {
    if (!asset.asset_path.endsWith('.otf') || bytes.length < 12 || signature !== 'OTTO'
      || 12 + bytes.readUInt16BE(4) * 16 > bytes.length) fail('Invalid OpenType header or table directory');
  } else fail('Unsupported font MIME');
  const provenanceBytes = await retainedFile(publicRoot, sidecarPath, params.provenance_sha256_base64);
  const provenance = JSON.parse(provenanceBytes.toString('utf8'));
  if (params.family !== provenance.family || !provenance.glyphs || Array.isArray(provenance.glyphs)) fail('Font family or glyph inventory differs from sidecar');
  const origins = { traced: 0, derived: 0, designed: 0 };
  const codepoints = new Set();
  const witnesses = new Map();
  for (const glyph of Object.values(provenance.glyphs)) {
    if (!Object.hasOwn(origins, glyph.provenance)) fail('Unknown glyph origin');
    origins[glyph.provenance]++;
    // A retained ligature may be unencoded. It contributes provenance, never
    // invented character coverage for the declared supported text.
    if (glyph.unicode !== null) {
      if (!/^U\+[0-9A-Fa-f]{4,6}$/.test(glyph.unicode)) fail('Missing glyph codepoint');
      codepoints.add(Number.parseInt(glyph.unicode.slice(2), 16));
    }
    if (glyph.provenance === 'traced' && (!glyph.source || !glyph.sourceSha256Base64)) fail('Traced glyph has no keyed source bytes');
    if (glyph.source) {
      if (!/^[a-z0-9][a-z0-9._-]+$/.test(glyph.source)) fail('Unsafe glyph source path');
      const sourcePath = `/stacks/makes/${glyph.source}`;
      if (witnesses.has(sourcePath) && witnesses.get(sourcePath) !== glyph.sourceSha256Base64) fail('Conflicting glyph source digests');
      if (!witnesses.has(sourcePath)) await retainedFile(publicRoot, sourcePath, glyph.sourceSha256Base64);
      witnesses.set(sourcePath, glyph.sourceSha256Base64);
    }
  }
  if (origins.traced + origins.derived === 0 || witnesses.size === 0) fail('Reference font has no verified source-derived glyphs');
  if (!params.glyph_origins || Object.keys(params.glyph_origins).length !== 3
    || Object.entries(origins).some(([key, count]) => params.glyph_origins[key] !== count)) fail('Declared glyph counts differ from sidecar');
  if (!Array.isArray(params.supported_text) || params.supported_text.length < 1 || params.supported_text.length > 100
    || params.supported_text.some(text => typeof text !== 'string' || !text.trim() || text.length > 120
      || [...text].some(char => !codepoints.has(char.codePointAt(0))))) fail('Supported text lacks sidecar glyph coverage');
  const glyphSources = [...witnesses].map(([asset_path, sha256_base64]) => {
    const rows = assets.filter(row => row.asset_path === asset_path && row.sha256_base64 === sha256_base64
      && ['source','raster'].includes(row.asset_kind));
    if (rows.length !== 1) fail('Glyph source has no unique artwork revision in verification bundle');
    return { asset_id: rows[0].id, asset_path, sha256_base64 };
  });
  return { provenance_path: sidecarPath, provenance_sha256_base64: digest(provenanceBytes),
    glyph_origins: origins, glyph_sources: glyphSources };
}

/** Verify candidate rows and all original parents together. Selection/fitment is
 * deliberately absent; only the existing sanctioned registrar may admit rows. */
export async function verifyIdentityArtwork(assets, publicRoot) {
  if (!Array.isArray(assets) || assets.length < 1 || assets.length > 100) fail('Expected 1–100 artwork revisions');
  const ids = new Map();
  for (const asset of assets) {
    if (!asset || typeof asset.id !== 'string' || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(asset.id)
      || ids.has(asset.id)) fail('Missing or duplicate artwork revision id');
    ids.set(asset.id, asset);
  }
  const verified = [];
  for (const asset of assets) {
    if (!['source', 'raster', 'font'].includes(asset.asset_kind)) fail('Intake supports original images, raster cutouts and reference fonts');
    if (asset.asset_kind === 'source' ? asset.source_asset_id !== null
      : ids.get(asset.source_asset_id)?.asset_kind !== 'source') fail('A derivative needs its original source revision in the verification bundle');
    const bytes = await retainedFile(publicRoot, asset.asset_path, asset.sha256_base64);
    let details;
    if (asset.asset_kind === 'font') details = await verifyFont(asset, bytes, publicRoot, assets);
    else {
      if (!/^\/stacks\/makes\/(emblems\/)?[a-z0-9][a-z0-9._-]+$/.test(asset.asset_path)) fail('Image outside retained artwork directory');
      const metadata = await sharp(bytes, { limitInputPixels: 40_000_000 }).metadata();
      if (!imageMimes[metadata.format] || imageMimes[metadata.format] !== asset.mime_type
        || metadata.width !== asset.width || metadata.height !== asset.height || (metadata.pages ?? 1) !== 1) fail('Image MIME/dimensions differ from bytes or multiple frames are unsupported');
      details = { width: metadata.width, height: metadata.height, mime_type: asset.mime_type };
    }
    verified.push({ id: asset.id, asset_path: asset.asset_path, sha256_base64: digest(bytes), bytes: bytes.length, ...details });
  }
  return { method: 'retained_identity_artwork_bytes_v1', revisions: verified };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [input, output] = process.argv.slice(2);
  if (!input || !output || process.argv.length !== 4) fail('Usage: node scripts/artwork/verify-identity-artwork.mjs input.json receipt.json');
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../nuke_frontend/public');
  const receipt = await verifyIdentityArtwork(JSON.parse(await fs.readFile(input, 'utf8')), root);
  await fs.writeFile(output, `${JSON.stringify(receipt, null, 2)}\n`, { flag: 'wx', mode: 0o600 });
  console.log(JSON.stringify({ verified_revisions: receipt.revisions.length, receipt: path.resolve(output) }));
}
