#!/usr/bin/env node
// Render constructed identity lettering from a spec (scripts/artwork/identity-logotype/*.json) into
// content-addressed SVG and PNG files beside the published capture. No network, database or selection.
//
//   node scripts/artwork/build-identity-logotype.mjs scripts/artwork/identity-logotype/chevrolet-blazer-1977-cover.json
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { markSvg } from './identity-logotype.mjs';

export const emblems = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../nuke_frontend/public/stacks/makes/emblems');
export const PNG_HEIGHT = 240;
const hex = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
// The constructed files' prefix: the capture's name with "capture-<hash>.png" replaced by "constructed-".
export const prefix = mark => mark.capture.replace(/capture-[0-9a-f]{12}\.png$/, 'constructed-');

export async function renderPng(svg, w, h) {
  const width = Math.round(w * PNG_HEIGHT / h);
  return sharp(Buffer.from(svg), { density: 72 * PNG_HEIGHT / h * 2 }).resize(width, PNG_HEIGHT)
    .ensureAlpha().png({ compressionLevel: 9 }).toBuffer();
}

if (process.argv[1] && import.meta.url === new URL(`file://${path.resolve(process.argv[1])}`).href) {
  const spec = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
  for (const [role, mark] of Object.entries(spec.marks)) {
    const { svg, w, h } = markSvg(mark), png = await renderPng(svg, w, h);
    const files = { svg: `${prefix(mark)}${hex(svg).slice(0, 12)}.svg`, png: `${prefix(mark)}${hex(png).slice(0, 12)}.png` };
    for (const old of fs.readdirSync(emblems)) if (old.startsWith(prefix(mark)) && !Object.values(files).includes(old)) fs.rmSync(path.join(emblems, old));
    fs.writeFileSync(path.join(emblems, files.svg), svg);
    fs.writeFileSync(path.join(emblems, files.png), png);
    console.log(JSON.stringify({ role, ...files, viewBox: [w, h], png_size: [Math.round(w * PNG_HEIGHT / h), PNG_HEIGHT] }));
  }
}
