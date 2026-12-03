import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { rebuildMark } from './rebuild-mark.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const directory = path.join(root, 'nuke_frontend/public/stacks/makes/emblems');
const hasPotrace = spawnSync('potrace', ['--version']).status === 0;

test('enclosed keep retains islands in the mark and drops neighbouring print', { skip: !hasPotrace && 'potrace not installed' }, async () => {
  const w = 120, h = 60, rgb = Buffer.alloc(w * h * 3, 255);
  const paint = (x0, y0, x1, y1, v) => { for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) rgb.fill(v, (y * w + x) * 3, (y * w + x) * 3 + 3); };
  paint(20, 15, 100, 55, 0);   // the mark
  paint(40, 25, 60, 45, 255);  // its counter
  paint(46, 31, 54, 39, 0);    // an island inside the counter (a bolt detail)
  paint(104, 2, 116, 8, 0);    // neighbouring print outside the mark
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'rebuild-mark-test-'));
  try {
    const capture = path.join(temporary, 'capture.png');
    await sharp(rgb, { raw: { width: w, height: h, channels: 3 } }).png().toFile(capture);
    const result = await rebuildMark(capture, path.join(temporary, 'mark'),
      { viewport: [0, 0, w, h], keep: 'enclosed', turdsize: 2, height: 80 });
    assert.equal(result.bodies, 3);
    assert.equal(result.kept, 2);
    assert.deepEqual(result.traced_box, [20, 15, 80, 40]);
    const svg = fs.readFileSync(path.join(temporary, 'mark.svg'), 'utf8');
    assert.match(svg, /viewBox="0 0 80 40"/);
    const png = await sharp(path.join(temporary, 'mark.png')).metadata();
    assert.deepEqual([png.width, png.height, png.hasAlpha], [160, 80, true]);
  } finally { fs.rmSync(temporary, { recursive: true, force: true }); }
});

test('retained rebuilt vectors are path-only and content-addressed', () => {
  const rebuilt = fs.readdirSync(directory).filter(name => /-rebuilt-[0-9a-f]{12}\.svg$/.test(name));
  assert.ok(rebuilt.length > 0);
  for (const name of rebuilt) {
    const bytes = fs.readFileSync(path.join(directory, name)), svg = bytes.toString();
    assert.ok(name.includes(crypto.createHash('sha256').update(bytes).digest('hex').slice(0, 12)), name);
    assert.match(svg, /<path\b/);
    assert.doesNotMatch(svg, /<(image|text|script|foreignObject|use)\b|(?:href|onload)\s*=/i);
    const [, vw, vh] = svg.match(/viewBox="0 0 (\d+) (\d+)"/) ?? [];
    assert.ok(vw && svg.includes(`width="${vw}" height="${vh}"`), name);
  }
});
