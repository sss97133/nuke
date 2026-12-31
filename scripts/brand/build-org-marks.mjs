#!/usr/bin/env node
// Builds every organization's logo set from its published artwork, and the rows that describe it.
//
//   node scripts/brand/build-org-marks.mjs            write nuke_frontend/public/org-marks and org-marks.json
//   node scripts/brand/build-org-marks.mjs --check    rebuild in memory, fail if any file or row differs
//
// In: nuke_frontend/public/source-logos/*.png (one hosted copy per house) and scripts/brand/vectors/*.svg (a house's own
// published vector, used instead of the PNG). Out, per house:
//   <mark>.png|svg          the mark on a light ground, empty margin trimmed off
//   <mark>-on-dark.png|svg  the same mark on a dark ground: near-black ink turned white, every colour kept.
//                           Written only when the mark has dark ink; otherwise one file serves both grounds.
// own_ground is measured, not typed: a squarish mark whose opaque pixels reach along its own edges is a tile (an app
// icon). A tile is a picture of a button, so organization_mark_placements never lets one inside a control.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
const sharp = createRequire(import.meta.url)('sharp');

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..');
const SRC = path.join(ROOT, 'nuke_frontend/public/source-logos');
const VEC = path.join(ROOT, 'scripts/brand/vectors');
const OUT = path.join(ROOT, 'nuke_frontend/public/org-marks');
const check = process.argv.includes('--check');
// Same artwork under a second file name; a crop with no readable mark left in it.
const SKIP = new Set(['ebay_motors', 'collectible-classics']);

const dark = (r, g, b) => {
  const max = Math.max(r, g, b), min = Math.min(r, g, b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b < 110 && (max < 60 || (max - min) / max < 0.25);
};

async function trimmed(input) {
  const { data, info } = await sharp(input).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  let l = info.width, t = info.height, r = -1, b = -1;
  for (let y = 0; y < info.height; y++) for (let x = 0; x < info.width; x++) {
    if (data[(y * info.width + x) * 4 + 3] < 24) continue;
    l = Math.min(l, x); r = Math.max(r, x); t = Math.min(t, y); b = Math.max(b, y);
  }
  const region = { left: l, top: t, width: r - l + 1, height: b - t + 1 };
  return sharp(input).ensureAlpha().extract(region).raw().toBuffer({ resolveWithObject: true });
}

function measure({ data, info: { width: w, height: h } }) {
  let ink = 0, darkInk = 0, lightInk = 0, edge = 0, probes = 0;
  for (let i = 0; i < w * h; i++) {
    if (data[i * 4 + 3] < 128) continue;
    const [r, g, b] = [data[i * 4], data[i * 4 + 1], data[i * 4 + 2]];
    ink++; if (dark(r, g, b)) darkInk++; else if (Math.min(r, g, b) > 190) lightInk++;
  }
  for (let k = 0; k < 200; k++) for (const [x, y] of [[k / 199, 0.02], [k / 199, 0.98], [0.02, k / 199], [0.98, k / 199]]) {
    probes++; if (data[(Math.round((h - 1) * y) * w + Math.round((w - 1) * x)) * 4 + 3] >= 128) edge++;
  }
  const aspect = +(w / h).toFixed(3), edgeShare = +(edge / probes).toFixed(2);
  return { aspect, dark_share: +(darkInk / ink).toFixed(2), light_share: +(lightInk / ink).toFixed(2), edge_share: edgeShare, own_ground: aspect < 1.5 && edgeShare >= 0.7 };
}

const png = ({ data, info }) => sharp(data, { raw: { width: info.width, height: info.height, channels: 4 } })
  .png({ compressionLevel: 9 }).toBuffer();

function onDark({ data, info }) {
  const out = Buffer.from(data);
  for (let i = 0; i < out.length; i += 4) if (dark(out[i], out[i + 1], out[i + 2])) out[i] = out[i + 1] = out[i + 2] = 255;
  return { data: out, info };
}

const files = new Map(), rows = [];
for (const file of fs.readdirSync(SRC).filter(f => f.endsWith('.png')).sort()) {
  const mark = path.basename(file, '.png');
  if (SKIP.has(mark)) continue;
  const vector = path.join(VEC, `${mark}.svg`);
  const isVector = fs.existsSync(vector);
  let art, ext, light, night;
  if (isVector) {
    const svg = fs.readFileSync(vector, 'utf8');
    // A one-ink vector: `currentColor` in the source, printed once in each ink.
    if (!svg.includes('currentColor') || /<(image|script|foreignObject)|href=/i.test(svg)) throw new Error(`${mark}.svg must be plain one-ink paths`);
    light = Buffer.from(svg.replaceAll('currentColor', '#191919'));
    night = Buffer.from(svg.replaceAll('currentColor', '#FFFFFF'));
    art = await trimmed(await sharp(light, { density: 600 }).png().toBuffer()); ext = 'svg';
  } else {
    art = await trimmed(path.join(SRC, file)); ext = 'png'; light = await png(art);
  }
  const m = measure(art);
  // A badge that already carries white (a shield, a roundel) reads on dark as published; flipping it would fill it in.
  const flips = !m.own_ground && m.dark_share >= 0.1 && m.light_share < 0.04;
  if (!isVector && flips) night = await png(onDark(art));
  const add = (ground, name, body) => {
    files.set(name, body);
    rows.push({ mark_key: mark, ground, file_path: `/org-marks/${name}`, is_vector: isVector, ...m });
  };
  add(flips ? 'light' : 'any', `${mark}.${ext}`, light);
  if (flips) add('dark', `${mark}-on-dark.${ext}`, night);
}
files.set('org-marks.json', Buffer.from('[\n' + rows.map(r => '  ' + JSON.stringify(r)).join(',\n') + '\n]\n'));

fs.mkdirSync(OUT, { recursive: true });
const stale = fs.readdirSync(OUT).filter(f => !files.has(f));
const changed = [...files].filter(([n, b]) => { const p = path.join(OUT, n); return !fs.existsSync(p) || !fs.readFileSync(p).equals(b); });
if (check) {
  if (stale.length || changed.length) { console.error('org-marks out of date:', [...stale, ...changed.map(c => c[0])].join(', ')); process.exit(1); }
} else {
  for (const [n, b] of changed) fs.writeFileSync(path.join(OUT, n), b);
  for (const f of stale) fs.unlinkSync(path.join(OUT, f));
}
const by = k => rows.filter(k).length;
console.log(`org-marks: ${new Set(rows.map(r => r.mark_key)).size} houses, ${rows.length} files, ${by(r => r.ground === 'dark')} drawn again for dark, ${by(r => r.own_ground)} tiles, ${new Set(rows.filter(r => r.is_vector).map(r => r.mark_key)).size} vector`);
