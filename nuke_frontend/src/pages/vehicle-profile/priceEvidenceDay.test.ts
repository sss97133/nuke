import { expect, it } from 'vitest';
import { priceEvidenceDay } from './priceEvidenceDay';
import { day } from '../../kit/format';

// Calendar fields and instants as returned by the public reader on Dec 13, 2026.
it('keeps the unsold Firebird high bid on the auction day', () => {
  expect(priceEvidenceDay({ price_live: false, price_kind: 'bid', price_as_of: '2026-12-07T00:00:00+00:00',
    bid_on: '2026-12-07', sold_on: null })).toBe('Dec 7, 2026');
});

it('uses the K10 sale day and never borrows a different bid day', () => {
  expect(priceEvidenceDay({ price_live: false, price_kind: 'sold', price_as_of: '2026-12-11T00:00:00+00:00',
    sold_on: '2026-12-11', bid_on: '2026-12-08' })).toBe('Dec 11, 2026');
});

it('localizes a genuine C10 price change, including midnight, and preserves missing evidence', () => {
  for (const clock of ['2026-12-04T00:44:59.401+00:00', '2026-12-04T00:00:00+00:00']) {
    expect(priceEvidenceDay({ price_live: false, price_kind: 'ask', price_as_of: clock,
      bid_on: '2026-12-02', sold_on: '2025-01-02' })).toBe(day(clock));
  }
  expect(priceEvidenceDay({ price_live: false, price_kind: 'bid', price_as_of: null,
    bid_on: null, sold_on: '2025-01-01' })).toBeNull();
  expect(priceEvidenceDay(null)).toBeNull();
});

it('never dates an active bid with the scheduled future close', () => {
  expect(priceEvidenceDay({ price_kind: 'bid', price_live: true, price_as_of: null,
    bid_on: '2026-12-20', sold_on: null })).toBeNull();
  const clock = '2026-12-13T04:30:00+00:00';
  expect(priceEvidenceDay({ price_kind: 'bid', price_live: true, price_as_of: clock,
    bid_on: '2026-12-20', sold_on: null })).toBe(day(clock));
});
