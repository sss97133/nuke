import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const mod = { exports: {} };
new Function('exports', ts.transpileModule(readFileSync(new URL('./regionQuery.ts', import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText)(mod.exports);
const { parseRegionQuery } = mod.exports;

test('state by name and by code', () => {
  assert.deepEqual(parseRegionQuery('Ford Bronco in Texas'), { words: 'Ford Bronco', state: 'TX' });
  assert.deepEqual(parseRegionQuery('Porsche in California'), { words: 'Porsche', state: 'CA' });
  assert.deepEqual(parseRegionQuery('porsche 911 in ca'), { words: 'porsche 911', state: 'CA' });
  assert.deepEqual(parseRegionQuery('1967 mustang in New Mexico'), { words: '1967 mustang', state: 'NM' });
  assert.deepEqual(parseRegionQuery('in Texas'), { words: '', state: 'TX' });
});

test('zip with and without a radius', () => {
  assert.deepEqual(parseRegionQuery('trucks within 100 mi of 89101'), { words: 'trucks', zip: '89101', radiusMi: 100 });
  assert.deepEqual(parseRegionQuery('c10 50 miles from 89101'), { words: 'c10', zip: '89101', radiusMi: 50 });
  assert.deepEqual(parseRegionQuery('bronco near 89101'), { words: 'bronco', zip: '89101' });
  assert.deepEqual(parseRegionQuery('within 900 mi of 89101'), { words: '', zip: '89101', radiusMi: 500 });
});

test('city with state, with radius, and alone', () => {
  assert.deepEqual(parseRegionQuery('Porsche near Las Vegas, NV'), { words: 'Porsche', city: 'Las Vegas', state: 'NV' });
  assert.deepEqual(parseRegionQuery('Porsche in Las Vegas NV'), { words: 'Porsche', city: 'Las Vegas', state: 'NV' });
  assert.deepEqual(parseRegionQuery('trucks within 25 mi of Austin, Texas'), { words: 'trucks', city: 'Austin', state: 'TX', radiusMi: 25 });
  assert.deepEqual(parseRegionQuery('k5 blazer near Phoenix'), { words: 'k5 blazer', city: 'Phoenix' });
});

test('model names that are places stay model searches', () => {
  assert.equal(parseRegionQuery('Chevrolet Colorado'), null);
  assert.equal(parseRegionQuery('Dodge Dakota'), null);
  assert.equal(parseRegionQuery('Hyundai Santa Fe'), null);
  assert.equal(parseRegionQuery('Lincoln Continental'), null);
  assert.equal(parseRegionQuery('1JCCN18N8BT123456'), null);
});

test('the last preposition is the region', () => {
  assert.deepEqual(parseRegionQuery('Chevrolet Colorado in Colorado'), { words: 'Chevrolet Colorado', state: 'CO' });
});
