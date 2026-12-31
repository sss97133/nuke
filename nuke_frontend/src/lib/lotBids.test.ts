import { describe, expect, it } from 'vitest';
import { lotBids } from './lotBids';

describe('lotBids', () => {
  it('shows the sale on a sold lot whose high_bid is another lot\'s bid', () => {
    expect(lotBids({ outcome: 'sold', winning_bid: 6000, high_bid: 500000 })).toEqual({ winning_bid: 6000, high_bid: 6000 });
    expect(lotBids({ outcome: 'sold', winning_bid: '65500', high_bid: '58000' })).toEqual({ winning_bid: 65500, high_bid: 65500 });
  });
  it('keeps the last bid of a lot that did not sell or is running', () => {
    expect(lotBids({ outcome: 'reserve_not_met', winning_bid: null, high_bid: 8400 })).toEqual({ winning_bid: null, high_bid: 8400 });
    expect(lotBids({ outcome: 'live', high_bid: 100 })).toEqual({ winning_bid: null, high_bid: 100 });
  });
  it('falls back to high_bid when a sold row has no winning_bid, and says nothing when there is neither', () => {
    expect(lotBids({ outcome: 'sold', winning_bid: null, high_bid: 7000 }).high_bid).toBe(7000);
    expect(lotBids(null)).toEqual({ winning_bid: null, high_bid: null });
  });
});
