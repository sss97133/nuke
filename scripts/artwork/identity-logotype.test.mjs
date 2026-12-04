import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { word, markSvg } from './identity-logotype.mjs';
import { emblems, prefix, PNG_HEIGHT } from './build-identity-logotype.mjs';

const specs = path.join(path.dirname(fileURLToPath(import.meta.url)), 'identity-logotype');
const hex = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
const pngChunks = bytes => { const out = []; for (let i = 8; i < bytes.length; ) { const n = bytes.readUInt32BE(i); out.push(bytes.toString('latin1', i + 4, i + 8)); i += 12 + n; } return out; };

test('glyphs are drawn from parameters with lines and arcs only', () => {
  const g = { T: 0, Bb: 100, S: 30, Ot: 30, Ob: 32, Mb: 18, C: 50 };
  const { E } = word(g, { E: { x: 0, xt: 90, xm: 70, xb: 88 } });
  assert.equal(E, 'M0 0L90 0L90 30L30 30L30 41L70 41L70 59L30 59L30 68L88 68L88 100L0 100Z');
  assert.throws(() => word(g, { B: { x: 0, xr: 100, rx1: 40, ry1: 30, yb1: 40, rx2: 30, ry2: 10, yt2: 90, rx3: 30, ry3: 5, rx4: 40, ry4: 30, cu: 60, cl: 60, dv: 0 } }), /bowls do not meet/);
});

for (const file of fs.readdirSync(specs).filter(name => name.endsWith('.json'))) {
  const spec = JSON.parse(fs.readFileSync(path.join(specs, file), 'utf8'));
  for (const [role, mark] of Object.entries(spec.marks)) {
    test(`${file} ${role}: published vector reproduces from its parameters; capture and raster are custody-clean`, async () => {
      const built = fs.readdirSync(emblems).filter(name => name.startsWith(prefix(mark)));
      const svgName = built.find(name => name.endsWith('.svg')), pngName = built.find(name => name.endsWith('.png'));
      assert.equal(built.length, 2, `exactly one vector and one raster for ${prefix(mark)}`);
      const { svg, w, h } = markSvg(mark), bytes = fs.readFileSync(path.join(emblems, svgName));
      assert.equal(bytes.toString(), svg, 'run build-identity-logotype.mjs after changing the spec');
      assert.ok(svgName.endsWith(`${hex(bytes).slice(0, 12)}.svg`), svgName);
      assert.match(svg, new RegExp(`viewBox="0 0 ${w} ${h}" width="${w}" height="${h}"`));
      assert.doesNotMatch(svg, /<(image|text|script|foreignObject|use|style)\b|(?:href|onload)\s*=/i);
      for (const [, d] of svg.matchAll(/ d="([^"]*)"/g)) assert.match(d, /^(?:[MLAQ][-\d. ]+|Z)+$/);
      const png = fs.readFileSync(path.join(emblems, pngName)), meta = await sharp(png).metadata();
      assert.ok(pngName.endsWith(`${hex(png).slice(0, 12)}.png`), pngName);
      assert.deepEqual([meta.width, meta.height, meta.hasAlpha], [Math.round(w * PNG_HEIGHT / h), PNG_HEIGHT, true]);
      const capture = fs.readFileSync(path.join(emblems, mark.capture)), cm = await sharp(capture).metadata();
      assert.ok(mark.capture.endsWith(`${hex(capture).slice(0, 12)}.png`), mark.capture);
      assert.deepEqual([cm.width, cm.height], mark.viewport.slice(2), 'capture is the stated viewport of the photograph');
      assert.deepEqual(pngChunks(capture).filter(c => !['IHDR', 'pHYs', 'IDAT', 'IEND'].includes(c)), [], 'capture carries no metadata');
    });
  }
}
