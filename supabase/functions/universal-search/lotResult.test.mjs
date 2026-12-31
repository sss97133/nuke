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
const { laterSale, lotResult, saysUnsold } = mod.exports;

const row = { sale_price: 29200, sale_status: 'not_sold', auction_outcome: 'reserve_not_met' };
const fact = { vehicle_id: 'a', price_kind: 'bid', price_amount: '26000', price_live: false, sold_amount: null, sold_on: null, bid_amount: '26000', bid_on: '2025-08-15' };
const lot = { vehicle_id: 'a', event_type: 'auction', event_status: 'reserve_not_met', final_price: '29200', current_price: '26000', currency_code: 'USD',
  ended_at: '2025-08-15T19:00:00Z', sold_at: '2025-06-12T19:01:00Z', duplicate_of_event_id: null, identity_check: null, source_suspect: null,
  sale_outcome: null, sale_truth_role: null, source_url: 'https://house.test/lot/1', sold_at_precision: null, precision_note: null };
const sale = { ...lot, event_status: 'sold', final_price: '63000', current_price: '63000', ended_at: '2026-11-04T00:00:00Z', sold_at: '2026-11-04T00:00:00Z',
  source_url: 'https://house.test/lot/2' };
const show = (r, f, lots) => { const m = { ...r, ...lotResult(r, f, lots, laterSale(r, lots)) }; return [m.lot_result, m.high_bid, m.sale_price, m.sold_on, m.currency]; };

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
  // Some houses give an unsold lot's day only in sold_at.
  assert.equal(laterSale(row, [lot, sale, { ...lot, event_status: 'bid-goes-on', source_url: 'https://house.test/lot/9', ended_at: null, sold_at: '2026-12-20T00:00:00Z' }]), undefined);
});
test('an ask, a duplicate, mismatched, suspect, undated, unpriced or future sale is not a later sale', () => {
  for (const bad of [{ sale_truth_role: 'ask' }, { sale_truth_role: 'duplicate' }, { sold_at: '2999-01-01T00:00:00Z' }, { duplicate_of_event_id: 'x' }, { identity_check: 'mismatch' }, { source_suspect: ['x'] }, { sold_at: null }, { final_price: null }])
    assert.equal(show(row, fact, [lot, { ...sale, ...bad }])[0], 'RESERVE NOT MET');
});
test('one auction stored twice is not a second lot: three days, the same address, or two prices that day', () => {
  const later = (...lots) => laterSale(row, [lot, ...lots]);
  assert.equal(later({ ...sale, sold_at: '2025-08-18T00:00:00Z' }), undefined);
  assert.equal(later({ ...sale, sold_at: '2025-08-19T00:00:00Z' }).on, '2025-08-19');
  assert.equal(later({ ...sale, source_url: 'https://house.test/lot/1/' }), undefined);
  assert.equal(later(sale, { ...sale, final_price: '58000' }), undefined);
  assert.equal(later(sale, { ...sale, currency_code: 'EUR' }), undefined);
  assert.equal(later(sale, { ...sale, source_url: 'https://other.test/2' }).price, 63000);
});
test('sale_outcome decides what sold means, event_status only where it is empty', () => {
  assert.equal(laterSale(row, [lot, { ...sale, event_status: 'ended', sale_outcome: 'sold' }]).price, 63000);
  assert.equal(laterSale(row, [lot, { ...sale, sale_outcome: 'bid_to' }]), undefined);
  assert.equal(laterSale(row, [{ ...lot, sale_outcome: 'sold' }, sale]), undefined);
});
test('a sale known by its month must be in a later month and shows no day', () => {
  const month = { ...sale, precision_note: 'month_placeholder' };
  assert.equal(laterSale(row, [lot, { ...month, sold_at: '2025-08-31T00:00:00Z' }]), undefined);
  assert.deepEqual(laterSale(row, [lot, { ...month, sold_at: '2025-09-01T00:00:00Z' }]), { price: 63000, on: null, currency: 'USD' });
});
test('without a dated unsold lot the car\'s own auction day is used, and without either there is no later sale', () => {
  assert.equal(laterSale({ ...row, auction_end_date: '2025-08-15T19:00:00Z' }, [sale]).price, 63000);
  assert.equal(laterSale(row, [sale]), undefined);
});
test('a later sale without a recorded currency says sold and its day, no amount', () =>
  assert.deepEqual(show(row, fact, [lot, { ...sale, currency_code: null }]), [undefined, undefined, undefined, '2026-11-04', undefined]));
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
