import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const mod = { exports: {} };
new Function('exports', ts.transpileModule(readFileSync(new URL('./listingUrl.ts', import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText)(mod.exports);
const { canonicalListingUrl, listingUrlKeys } = mod.exports;

test('canonical form matches public.canonical_listing_url', () => {
  assert.equal(canonicalListingUrl('https://www.BringATrailer.com/listing/1973-porsche-911/?utm=x#comments'),
    'https://bringatrailer.com/listing/1973-porsche-911');
  assert.equal(canonicalListingUrl('http://carsandbids.com/auctions/abc/'), 'https://carsandbids.com/auctions/abc');
  assert.equal(canonicalListingUrl('bringatrailer.com/listing/x'), 'https://bringatrailer.com/listing/x');
  assert.equal(canonicalListingUrl('   '), null);
});

test('a pasted link is tried as typed, without its slash, and canonical, once each', () => {
  assert.deepEqual(listingUrlKeys('https://bringatrailer.com/listing/x/'),
    ['https://bringatrailer.com/listing/x/', 'https://bringatrailer.com/listing/x']);
  assert.deepEqual(listingUrlKeys('https://bringatrailer.com/listing/x'), ['https://bringatrailer.com/listing/x']);
  assert.deepEqual(listingUrlKeys('https://newyork.craigslist.org/mnh/cto/d/x/7890.html?lang=en'),
    ['https://newyork.craigslist.org/mnh/cto/d/x/7890.html?lang=en', 'https://newyork.craigslist.org/mnh/cto/d/x/7890.html']);
  assert.deepEqual(listingUrlKeys(''), []);
});
