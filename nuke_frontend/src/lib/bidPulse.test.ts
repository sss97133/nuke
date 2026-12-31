import { describe, expect, it } from 'vitest';
import { freshBids } from './bidPulse';

const now = Date.parse('2026-12-31T23:00:00Z'), at = (s: number) => new Date(now - s * 1000).toISOString();
describe('freshBids', () => {
  it('measures a jump against the bid before it and never repeats one', () => {
    const seen = new Set<string>(), last = new Map<string, number>();
    const rows = [{ id: 'b', vehicle_id: 'v', amount: 11000, event_kind: 'bid', bid_at: at(10) }, { id: 'a', vehicle_id: 'v', amount: 10000, event_kind: 'bid', bid_at: at(60) }];
    expect(freshBids(rows, seen, last, now).map(b => [b.amount, Math.round(b.jump * 100)])).toEqual([[10000, 2], [11000, 10]]);
    expect(freshBids(rows, seen, last, now)).toEqual([]);
  });
  it('is hot only for a bid placed in the last two minutes of its auction', () => {
    const bid = (id: string, left: number) => ({ id, vehicle_id: id, amount: 5, event_kind: 'bid', bid_at: at(20), end_at: at(20 - left) });
    expect(freshBids([bid('a', 90), bid('b', 600), bid('c', -5)], new Set(), new Map(), now).map(b => b.hot)).toEqual([true, false, false]);
  });
  it('leaves out price snapshots and old bids that arrived late, but remembers their price', () => {
    const last = new Map<string, number>();
    expect(freshBids([{ id: 'p', vehicle_id: 'x', amount: 9, event_kind: 'price_snapshot', bid_at: at(5) }, { id: 'o', vehicle_id: 'v', amount: 7, event_kind: 'bid', bid_at: at(9000) }], new Set(), last, now)).toEqual([]);
    expect([...last]).toEqual([['v', 7]]);
  });
});
