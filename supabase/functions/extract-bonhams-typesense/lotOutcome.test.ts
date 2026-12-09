// Run: deno test supabase/functions/extract-bonhams-typesense/lotOutcome.test.ts
// Documents are the fields read from Bonhams' lots index on 2026-12-09 (department MOT-CAR).
import { bonhamsLotOutcome } from './lotOutcome.ts';

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}

const NOW = new Date('2026-12-09T15:00:00Z');

Deno.test('a bought-in lot with no hammer is unsold, not upcoming (10228-502, 2003)', () => {
  equal(bonhamsLotOutcome({ status: 'BI', price: { hammerPrice: 0 }, hammerTime: { datetime: '2003-07-11T13:30:00+00:00' } }, NOW),
    { auction_status: 'unsold', sale_price: null });
});

Deno.test('the status outranks a hammer: a bought-in lot with a high bid is not a sale (29261-13)', () => {
  equal(bonhamsLotOutcome({ status: 'BI', price: { hammerPrice: 65000 }, hammerTime: { datetime: '2024-02-29T00:00:00+00:00' } }, NOW),
    { auction_status: 'unsold', sale_price: null });
});

Deno.test('a sold lot carries its hammer; a sold lot with a withheld hammer is still sold, unpriced (22177-26)', () => {
  equal(bonhamsLotOutcome({ status: 'SOLD', price: { hammerPrice: 115000.4 } }, NOW), { auction_status: 'sold', sale_price: 115000 });
  equal(bonhamsLotOutcome({ status: 'SOLD', price: { hammerPrice: 0 }, hammerTime: { datetime: '2014-07-12T00:00:00+00:00' } }, NOW),
    { auction_status: 'sold', sale_price: null });
});

Deno.test('a withdrawn lot is withdrawn', () => {
  equal(bonhamsLotOutcome({ status: 'WD', price: { hammerPrice: 0 } }, NOW), { auction_status: 'withdrawn', sale_price: null });
});

Deno.test('a NEW lot is upcoming until 36 h after its sale day, then ended with no known result', () => {
  equal(bonhamsLotOutcome({ status: 'NEW', price: { hammerPrice: 0 }, hammerTime: { datetime: '2026-12-14T14:00:00+00:00' } }, NOW),
    { auction_status: 'upcoming', sale_price: null });
  equal(bonhamsLotOutcome({ status: 'NEW', hammerTime: { datetime: '2026-12-08T14:00:00+00:00' } }, NOW),
    { auction_status: 'upcoming', sale_price: null });
  equal(bonhamsLotOutcome({ status: 'NEW', hammerTime: { datetime: '2026-10-27T17:30:00+00:00' } }, NOW),
    { auction_status: null, sale_price: null });
  equal(bonhamsLotOutcome({ status: 'NEW' }, NOW), { auction_status: 'upcoming', sale_price: null });
});

Deno.test('CS keeps the earlier rule: a hammer is a sale (25565-12)', () => {
  equal(bonhamsLotOutcome({ status: 'CS', price: { hammerPrice: 180000 }, hammerTime: { datetime: '2019-10-11T00:00:00+00:00' } }, NOW),
    { auction_status: 'sold', sale_price: 180000 });
});
