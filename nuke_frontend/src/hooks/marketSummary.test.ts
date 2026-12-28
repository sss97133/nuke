import { describe, expect, it } from 'vitest';
import { marketSummary, soldShare } from './marketSummary';

const count = { make: 'one', total_listings: 15, median_price: 12340, sell_through_pct: 0.94 };
const make = { make: 'One' };
const computed_at = '2026-10-24T22:17:14-04:00';

describe('market summary evidence', () => {
  it('keeps a timestamp on a prior measurement and preserves the exact group and values', () => {
    const earlier = { last_measured: count, computed_at };
    expect(marketSummary(earlier, make)).toEqual({ ...count, computed_at, measured: 'Last measured 2026-10-25 02:17 UTC' });
    expect(marketSummary({ ...count, computed_at }, make)).toEqual({ ...count, computed_at, measured: 'Measured 2026-10-25 02:17 UTC' });
    expect(marketSummary(count, make)).toEqual(count);
    expect(marketSummary(earlier, { make: 'Elsewhere' })).toBeNull();
    expect(marketSummary(earlier, { year: 2000 })).toBeNull();
  });
  it('does not silently turn an earlier result into a current figure', () => {
    expect(marketSummary({ last_measured: count }, make)).toBeNull();
    expect(marketSummary({ last_measured: count, computed_at: 'unknown' }, make)).toBeNull();
    expect(marketSummary({ ...count, last_measured: count, computed_at }, make)).toBeNull();
    expect(marketSummary(null, make)).toBeNull();
    expect(marketSummary({ ...count, total_listings: -1 }, make)).toBeNull();
  });
  it('keeps an exact year and a measured zero distinct from a missing result', () => {
    const prior = { last_measured: { year: 1990, total_listings: 0 }, computed_at };
    expect(marketSummary(prior, { year: 1990 })?.total_listings).toBe(0);
    expect(marketSummary(prior, { year: 1991 })).toBeNull();
  });
  it('formats the fraction once and keeps zero, a full group and unknown separate', () => {
    expect([0, 0.03, 0.94, 1, null, undefined, -0.5, 50, NaN].map(soldShare))
      .toEqual(['0%', '3%', '94%', '100%', '—', '—', '—', '—', '—']);
  });
});
