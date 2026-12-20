import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const mod = { exports: {} };
new Function('exports', ts.transpileModule(readFileSync(new URL('./boundsQuery.ts', import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText)(mod.exports);
const { parseBoundsQuery } = mod.exports;

test('years and a budget leave the words', () => {
  assert.deepEqual(parseBoundsQuery('Ford Bronco 1966-1977 under 25k'), { words: 'Ford Bronco', yearMin: 1966, yearMax: 1977, priceMax: 25000 });
  assert.deepEqual(parseBoundsQuery('under $25,000 Ford Bronco'), { words: 'Ford Bronco', priceMax: 25000 });
  assert.deepEqual(parseBoundsQuery('Porsche 911 1970-1979'), { words: 'Porsche 911', yearMin: 1970, yearMax: 1979 });
  assert.deepEqual(parseBoundsQuery('1973 Porsche 911 over $50,000'), { words: '1973 Porsche 911', priceMin: 50000 });
});

test('price ranges', () => {
  assert.deepEqual(parseBoundsQuery('mustang $20k-30k'), { words: 'mustang', priceMin: 20000, priceMax: 30000 });
  assert.deepEqual(parseBoundsQuery('mustang 20-30k'), { words: 'mustang', priceMin: 20000, priceMax: 30000 });
  assert.deepEqual(parseBoundsQuery('mustang over 10k under 20k'), { words: 'mustang', priceMax: 20000, priceMin: 10000 });
});

test('names and numbers that are not limits stay words', () => {
  for (const q of ['1973 Porsche 911', 'Porsche 997 GT3', 'BMW M3 E30', 'Mercedes-Benz 300SL', 'Ford F-150', 'C10 under 25',
    'Chevrolet 1500-2500', 'bronco 1977-1966', 'under 25k', '1966-1977', '']) assert.equal(parseBoundsQuery(q), null, q);
});
