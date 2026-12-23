import { describe, expect, it } from 'vitest';
import { decodeMarketDay, runningShare } from './useMarketDay';

const read = {
  v: 1, as_of: '2026-12-23T20:00:00+00:00', day: '2026-12-23', houses: ['Bring a Trailer', 'Cars & Bids'],
  sold: 2, unsold: 1, upcoming: 1, awaiting: 0, usual_share: 0.75, usual_days: 90, state: 'early',
  lots: [['2026-12-23T18:00:00+00:00', 's'], ['2026-12-23T18:05:00+00:00', 'u'], ['2026-12-23T18:10:00+00:00', 's'], ['2026-12-23T22:00:00+00:00', 'o'], ['bad', 's'], ['2026-12-23T22:00:00+00:00', 'x']],
  days: [['2026-12-22', 173, 58, 'normal'], ['2026-12-21', 154, 45, 'weird']],
};

describe('market day read', () => {
  it('keeps the database verdict and drops malformed lots', () => {
    const d = decodeMarketDay(read)!;
    expect(d.state).toBe('early');
    expect(d.lots.map((l) => l.result)).toEqual(['sold', 'unsold', 'sold', 'open']);
    expect(d.usualShare).toBe(0.75);
    expect(d.days[1].state).toBe('unknown');
  });
  it('refuses a read with no day and a share outside 0..1', () => {
    expect(decodeMarketDay({ sold: 1 })).toBeNull();
    expect(decodeMarketDay({ ...read, usual_share: 1 })!.usualShare).toBeNull();
  });
  it('draws the running sold share over closed lots only', () => {
    expect(runningShare(decodeMarketDay(read)!.lots).map((p) => p.share)).toEqual([1, 0.5, 2 / 3]);
  });
});
