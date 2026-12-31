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
const { asLaterSale, lotResult, saysUnsold } = mod.exports;

const row = { sale_price: 29200, sale_status: 'not_sold', auction_outcome: 'reserve_not_met' };
const fact = { vehicle_id: 'a', price_kind: 'bid', price_amount: '26000', price_live: false, sold_amount: null, sold_on: null, bid_amount: '26000', bid_on: '2025-08-15' };
const lot = { vehicle_id: 'a', event_type: 'auction', event_status: 'reserve_not_met', final_price: '29200', current_price: '26000', currency_code: 'USD',
  duplicate_of_event_id: null, identity_check: null, source_suspect: null, sale_outcome: null, sale_truth_role: null };
// vehicle_later_sales decides whether there is a later sale; these tests cover only what the card shows of its answer.
const later = { vehicle_id: 'a', amount: '63000', currency_code: 'USD', sold_on: '2026-11-04', source_url: 'https://house.test/lot/2', house: 'house' };
const show = (r, f, lots, l) => { const m = { ...r, ...lotResult(r, f, lots, asLaterSale(l)) }; return [m.lot_result, m.high_bid, m.sale_price, m.sold_on, m.currency]; };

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
test('a later sale takes the place of the bid, with its day and currency', () => {
  assert.deepEqual(show(row, fact, [lot], later), [undefined, undefined, 63000, '2026-11-04', 'USD']);
  assert.deepEqual(show(row, undefined, [], { ...later, currency_code: 'GBP' }).slice(2), [63000, '2026-11-04', 'GBP']);
});
test('a later sale whose day is not recorded shows no day; without a recorded currency it shows no amount', () => {
  assert.deepEqual(show(row, fact, [lot], { ...later, sold_on: null }).slice(2), [63000, undefined, 'USD']);
  assert.deepEqual(show(row, fact, [lot], { ...later, currency_code: null }), [undefined, undefined, undefined, '2026-11-04', undefined]);
});
test('no answer, or one without an amount, leaves the lot at its own word', () => {
  assert.equal(show(row, fact, [lot], undefined)[0], 'RESERVE NOT MET');
  assert.equal(show(row, fact, [lot], { ...later, amount: null })[0], 'RESERVE NOT MET');
});
test('a car offered again shows its ask while the offer is up', () => {
  for (const price_live of [true, null, undefined]) {
    const m = lotResult(row, { ...fact, price_kind: 'ask', price_amount: 31000, price_live }, [lot]);
    assert.deepEqual([m.lot_result, m.asking_price, m.for_sale, m.sale_price], [undefined, 31000, true, undefined]);
  }
  const past = lotResult(row, { ...fact, price_kind: 'ask', price_amount: 31000, price_live: false }, [lot]);
  assert.deepEqual([past.lot_result, past.high_bid, past.asking_price, past.for_sale, past.sale_price], ['RESERVE NOT MET', 26000, undefined, undefined, undefined]);
});
test('a sold car and an open lot are left alone', () => {
  assert.equal(saysUnsold({ sale_status: 'sold', auction_outcome: 'sold' }), false);
  assert.equal(saysUnsold({ sale_status: 'auction_live', auction_outcome: 'reserve_not_met' }), false);
  assert.equal(saysUnsold({ sale_status: 'available' }), false);
  assert.equal(saysUnsold({ sale_status: 'sold', auction_outcome: 'no_sale' }), true);
});
