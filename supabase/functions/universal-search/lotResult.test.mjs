import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const mod = { exports: {} };
new Function('exports', ts.transpileModule(readFileSync(new URL('./lotResult.ts', import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText)(mod.exports);
const { lotResult, saysUnsold } = mod.exports;

const row = { sale_price: 29200, sale_status: 'not_sold', auction_outcome: 'reserve_not_met' };
const fact = { vehicle_id: 'a', price_kind: 'bid', price_amount: '26000', price_live: false, sold_amount: null, sold_on: null, bid_amount: '26000', bid_on: '2025-08-15' };
const lot = { vehicle_id: 'a', event_type: 'auction', event_status: 'reserve_not_met', final_price: '29200', current_price: '26000', currency_code: 'USD',
  ended_at: '2025-08-15T19:00:00Z', sold_at: '2025-06-12T19:01:00Z', duplicate_of_event_id: null, identity_check: null, source_suspect: null };
const sale = { ...lot, event_status: 'sold', final_price: '63000', current_price: '63000', ended_at: '2026-11-04T00:00:00Z', sold_at: '2026-11-04T00:00:00Z' };
const show = (...a) => { const m = { ...a[0], ...lotResult(...a) }; return [m.lot_result, m.high_bid, m.sale_price, m.sold_on, m.currency]; };

test('an unsold lot shows its word and its own bid, not the sale price', () =>
  assert.deepEqual(show(row, fact, [lot]), ['RESERVE NOT MET', 26000, undefined, undefined, 'USD']));
test('the bid keeps the currency its lot records', () =>
  assert.equal(show(row, fact, [{ ...lot, currency_code: 'GBP' }])[4], 'GBP'));
test('without a reserve word the lot is not sold; without a bid the word stands alone', () => {
  assert.deepEqual(show({ ...row, auction_outcome: 'no_sale' }, { ...fact, price_kind: 'estimate', price_amount: 42000, bid_amount: null }, []), ['NOT SOLD', undefined, undefined, undefined, undefined]);
  assert.deepEqual(show(row, undefined, []), ['RESERVE NOT MET', undefined, undefined, undefined, undefined]);
});
test('a row marked sold over an unsold lot stops saying sold', () => {
  const m = lotResult({ ...row, sale_status: 'sold' }, fact, [lot]);
  assert.equal(m.sale_status, 'not_sold'); assert.equal(m.lot_result, 'RESERVE NOT MET');
});
test('an earlier sale is not the lot\'s number; a later one is shown with its day', () => {
  assert.deepEqual(show(row, fact, [lot, { ...sale, sold_at: '2020-08-03T00:00:00Z' }]).slice(0, 4), ['RESERVE NOT MET', 26000, undefined, undefined]);
  assert.deepEqual(show(row, fact, [lot, sale]), [undefined, undefined, 63000, '2026-11-04', 'USD']);
  assert.deepEqual(show(row, { ...fact, bid_amount: null, bid_on: null }, [lot, sale]).slice(2, 4), [63000, '2026-11-04']);
  assert.equal(show(row, fact, [lot, sale, { ...lot, ended_at: '2026-12-20T00:00:00Z' }])[0], 'RESERVE NOT MET');
});
test('a duplicate, mismatched, suspect, undated or unpriced sale is not a later sale', () => {
  for (const bad of [{ duplicate_of_event_id: 'x' }, { identity_check: 'mismatch' }, { source_suspect: ['x'] }, { sold_at: null }, { final_price: null }])
    assert.equal(show(row, fact, [lot, { ...sale, ...bad }])[0], 'RESERVE NOT MET');
});
test('a car offered again shows its ask', () => {
  const m = lotResult(row, { ...fact, price_kind: 'ask', price_amount: 31000 }, [lot]);
  assert.deepEqual([m.lot_result, m.asking_price, m.for_sale, m.sale_price], [undefined, 31000, true, undefined]);
});
test('a sold car and an open lot are left alone', () => {
  assert.equal(saysUnsold({ sale_status: 'sold', auction_outcome: 'sold' }), false);
  assert.equal(saysUnsold({ sale_status: 'auction_live', auction_outcome: 'reserve_not_met' }), false);
  assert.equal(saysUnsold({ sale_status: 'available' }), false);
  assert.equal(saysUnsold({ sale_status: 'sold', auction_outcome: 'no_sale' }), true);
});
