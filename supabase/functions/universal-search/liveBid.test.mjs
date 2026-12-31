import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const mod = { exports: {} };
new Function('exports', ts.transpileModule(readFileSync(new URL('./liveBid.ts', import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText)(mod.exports);
const { liveBids, intervalMs } = mod.exports;

const now = Date.parse('2026-12-31T00:00:00Z');
const lot = { vehicle_id: 'a', event_type: 'auction', bid_count: 4, source_platform: 'bat', current_price: '50000', currency_code: 'USD',
  ended_at: '2027-01-03T18:00:00Z', sold_at: null, final_price: null, duplicate_of_event_id: null, identity_check: null, source_suspect: null, updated_at: '2026-12-30T20:00:00Z' };
const read = (events, ends = {}, houses = []) => liveBids(events, new Map(Object.entries(ends)), houses, now).get('a');
const ebay = { ...lot, event_type: 'listing', source_platform: 'ebay_motors', ended_at: null };
const house = { house: 'ebay-motors', bid_max_age: '36:00:00', last_full_read_at: '2026-12-30T23:00:00Z', last_full_read_lots: [] };

test('a live lot with a bid carries the bid, its currency and its close', () => {
  assert.deepEqual(read([lot]), { current_bid: 50000, currency: 'USD', auction_end_date: '2027-01-03T18:00:00Z' });
  assert.equal(read([{ ...lot, currency_code: 'GBP' }]).currency, 'GBP');
});
test('a live lot without a bid carries none', () => {
  assert.equal(read([{ ...lot, current_price: null }]), undefined);
  assert.equal(read([{ ...lot, current_price: 0 }]), undefined);
});
test('an ended lot without a sale carries none', () => assert.equal(read([{ ...lot, ended_at: '2026-12-30T18:00:00Z' }]), undefined));
test('a sold lot carries none', () => {
  assert.equal(read([{ ...lot, final_price: 50000 }]), undefined);
  assert.equal(read([{ ...lot, sold_at: '2026-12-30T18:00:00Z' }]), undefined);
});
test('two open lots, a duplicate and another car\'s lot are not a bid', () => {
  assert.equal(read([lot, { ...lot, current_price: '79250' }]), undefined);
  assert.equal(read([{ ...lot, duplicate_of_event_id: 'x' }]), undefined);
  assert.equal(read([{ ...lot, identity_check: 'mismatch' }]), undefined);
  assert.equal(read([{ ...lot, vehicle_id: 'b' }]), undefined);
});
test('an event with no close uses the car\'s, and gives nothing without one', () => {
  assert.equal(read([ebay], { a: '2027-01-03T18:00:00Z' }).current_bid, 50000);
  assert.equal(read([ebay], { a: '2026-12-30T18:00:00Z' }), undefined);
  assert.equal(read([ebay]), undefined);
});
test('an eBay listing price that counts no bid is an ask', () => {
  for (const bid_count of [null, 0]) assert.equal(read([{ ...ebay, bid_count }], { a: '2027-01-03T18:00:00Z' }), undefined);
});
test('a bid past its house\'s limit is withheld unless the last complete read confirmed it', () => {
  const old = { ...ebay, updated_at: '2026-12-28T00:00:00Z' }, ends = { a: '2027-01-03T18:00:00Z' };
  assert.equal(read([old], ends, [house]), undefined);
  assert.equal(read([old], ends, [{ ...house, last_full_read_lots: ['a'] }]).current_bid, 50000);
  assert.equal(read([old], ends).current_bid, 50000);
});
test('intervals as PostgREST prints them', () => {
  assert.equal(intervalMs('36:00:00'), 129600000);
  assert.equal(intervalMs('1 day 12:00:00'), 129600000);
  assert.equal(intervalMs(null), null);
});
