#!/usr/bin/env node
// Rebuild a printed identity mark as clean vector paths from a capture of the original literature.
// Read-only on the capture: no network, database or artwork selection. The capture may be private
// (an owner's photo carrying location metadata); only the derived SVG and PNG are written.
//
//   node scripts/artwork/rebuild-mark.mjs capture.jpg out-stem options.json
//
// options: {
//   "viewport": [x, y, w, h],          capture pixels holding the mark
//   "level": 0,                         degrees to rotate the viewport so the baseline is level
//   "channel": "l" | "r" | "g" | "b" | "min", ink separation (l = Rec.709 luminance, min = whiteness)
//   "polarity": "dark" | "light",       ink darker or lighter than its ground
//   "threshold": 128,                   ink where the channel is past this value
//   "keep": "enclosed" | "area",        enclosed: the largest ink body plus ink islands enclosed in its
//                                       counters (drops neighbouring print); area: every body >= minArea
//   "minArea": 0,
//   "turdsize": 8, "opttolerance": 0.2, "alphamax": 1, potrace parameters
//   "height": 240                       PNG raster height rendered from the vector
// }
// Writes <out-stem>.svg (black paths, viewBox in capture pixels) and <out-stem>.png (black, alpha).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import sharp from 'sharp';

export async function rebuildMark(capture, stem, options) {
  const { viewport, level = 0, channel = 'l', polarity = 'dark', threshold = 128, keep = 'area', minArea = 0,
    turdsize = 8, opttolerance = 0.2, alphamax = 1, height: pngHeight = 240 } = options;
  const [X, Y, W, H] = viewport;
  let image = sharp(capture).extract({ left: X, top: Y, width: W, height: H });
  if (level) image = sharp(await image.png().toBuffer()).rotate(level, { background: polarity === 'dark' ? '#fff' : '#000' });
  const { data, info } = await image.removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const w = info.width, h = info.height, n = w * h;
  const value = i => {
    const r = data[i * 3], g = data[i * 3 + 1], b = data[i * 3 + 2];
    return channel === 'r' ? r : channel === 'g' ? g : channel === 'b' ? b
      : channel === 'min' ? Math.min(r, g, b) : 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  const ink = new Uint8Array(n);
  for (let i = 0; i < n; i++) ink[i] = polarity === 'dark' ? value(i) < threshold : value(i) > threshold;

  // 8-connected ink bodies.
  const label = new Int32Array(n).fill(-1), bodies = [];
  for (let s = 0; s < n; s++) {
    if (!ink[s] || label[s] >= 0) continue;
    const id = bodies.length, stack = [s]; let area = 0; label[s] = id;
    while (stack.length) {
      const p = stack.pop(), x = p % w, y = (p / w) | 0; area++;
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        const nx = x + dx, ny = y + dy; if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        const q = ny * w + nx; if (ink[q] && label[q] < 0) { label[q] = id; stack.push(q); }
      }
    }
    bodies.push({ id, area });
  }
  let kept;
  if (keep === 'enclosed') {
    // Ground reachable from the viewport edge (4-connected) is outside; a body touching it is separate print,
    // except the largest body, the mark itself. Islands inside the mark's counters never touch outside ground.
    const outside = new Uint8Array(n), queue = [];
    const push = q => { if (!ink[q] && !outside[q]) { outside[q] = 1; queue.push(q); } };
    for (let x = 0; x < w; x++) { push(x); push((h - 1) * w + x); }
    for (let y = 0; y < h; y++) { push(y * w); push(y * w + w - 1); }
    for (let k = 0; k < queue.length; k++) {
      const p = queue[k], x = p % w, y = (p / w) | 0;
      if (x) push(p - 1); if (x + 1 < w) push(p + 1); if (y) push(p - w); if (y + 1 < h) push(p + w);
    }
    const touches = new Uint8Array(bodies.length);
    for (let p = 0; p < n; p++) if (ink[p]) {
      const x = p % w, y = (p / w) | 0;
      if ((x && outside[p - 1]) || (x + 1 < w && outside[p + 1]) || (y && outside[p - w]) || (y + 1 < h && outside[p + w])
        || x === 0 || y === 0 || x === w - 1 || y === h - 1) touches[label[p]] = 1;
    }
    const largest = bodies.reduce((a, b) => (b.area > a.area ? b : a)).id;
    kept = new Set(bodies.filter(b => b.id === largest || (!touches[b.id] && b.area >= minArea)).map(b => b.id));
  } else kept = new Set(bodies.filter(b => b.area >= minArea).map(b => b.id));

  let x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (let p = 0; p < n; p++) if (ink[p] && kept.has(label[p])) {
    const x = p % w, y = (p / w) | 0; x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y);
  }
  if (x1 < 0) throw new Error('No ink kept');
  const tw = x1 - x0 + 1, th = y1 - y0 + 1, stride = Math.ceil(tw / 8), bits = Buffer.alloc(stride * th);
  for (let y = 0; y < th; y++) for (let x = 0; x < tw; x++) {
    const p = (y + y0) * w + (x + x0);
    if (ink[p] && kept.has(label[p])) bits[y * stride + (x >> 3)] |= 128 >> (x & 7);
  }
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'rebuild-mark-'));
  try {
    const pbm = path.join(temporary, 'mark.pbm');
    fs.writeFileSync(pbm, Buffer.concat([Buffer.from(`P4\n${tw} ${th}\n`), bits]));
    const traced = spawnSync('potrace', ['--svg', '--flat', '--resolution', '72', '--turdsize', String(turdsize),
      '--opttolerance', String(opttolerance), '--alphamax', String(alphamax), '--color', '#000000', '--output', '-', pbm], { encoding: 'utf8' });
    if (traced.status !== 0) throw new Error(`potrace: ${traced.stderr}`);
    const group = traced.stdout.match(/<g[\s\S]*<\/g>/)?.[0];
    if (!group) throw new Error('potrace produced no paths');
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${tw} ${th}" width="${tw}" height="${th}">\n${group}\n</svg>\n`;
    fs.writeFileSync(`${stem}.svg`, svg);
    const width = Math.round(tw * pngHeight / th);
    await sharp(Buffer.from(svg), { density: Math.max(72, 72 * pngHeight / th * 2) })
      .resize(width, pngHeight).ensureAlpha().png({ compressionLevel: 9 }).toFile(`${stem}.png`);
    const potraceVersion = spawnSync('potrace', ['--version'], { encoding: 'utf8' }).stdout.split('\n')[0];
    return {
      capture_sha256_hex: crypto.createHash('sha256').update(fs.readFileSync(capture)).digest('hex'),
      viewport, level, channel, polarity, threshold, keep, minArea, turdsize, opttolerance, alphamax,
      traced_box: [x0, y0, tw, th], bodies: bodies.length, kept: kept.size, png: [width, pngHeight], potrace: potraceVersion,
    };
  } finally { fs.rmSync(temporary, { recursive: true, force: true }); }
}

if (process.argv[1] && import.meta.url === new URL(`file://${path.resolve(process.argv[1])}`).href) {
  const [capture, stem, options] = process.argv.slice(2);
  if (!capture || !stem || !options) throw new Error('Usage: node scripts/artwork/rebuild-mark.mjs capture out-stem options.json');
  console.log(JSON.stringify(await rebuildMark(capture, stem, JSON.parse(fs.readFileSync(options, 'utf8')))));
}
