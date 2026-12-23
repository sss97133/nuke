import { describe, expect, it } from 'vitest';
import { decodeMarketDay, runningShare } from './useMarketDay';

const read = {
  v: 1, as_of: '2026-12-23T20:00:00+00:00', day: '2026-12-23', weekday: 'Wednesday', houses: [{ source: 'a', label: 'House A', met: 2, unmet: 1, no_reserve_sold: 1, open: 2, awaiting: 0 }, { source: 'b', met: 0, unmet: 0, open: 3 }, 'junk'],
  met: 2, unmet: 1, no_reserve_sold: 1, upcoming: 1, upcoming_no_reserve: 1, awaiting: 0, usual_share: 0.59, state: 'early',
  lots: [['2026-12-23T18:00:00+00:00', 's'], ['2026-12-23T18:02:00+00:00', 'n'], ['2026-12-23T18:05:00+00:00', 'u'], ['2026-12-23T18:10:00+00:00', 's'],
    ['2026-12-23T22:00:00+00:00', 'o'], ['2026-12-23T22:01:00+00:00', 'q'], ['bad', 's'], ['2026-12-23T22:00:00+00:00', 'x']],
  days: [['2026-12-22', 97, 57, 'up_slight'], ['2026-12-21', 72, 39, 'weird']],
};

describe('market day read', () => {
  it('keeps the database verdict and drops malformed lots', () => {
    const d = decodeMarketDay(read)!;
    expect(d.state).toBe('early');
    expect(d.lots.map((l) => l.result)).toEqual(['met', 'no_reserve', 'unmet', 'met', 'open', 'open_no_reserve']);
    expect(d.usualShare).toBe(0.59);
    expect(d.houses).toEqual([{ source: 'a', label: 'House A', lots: 6 }, { source: 'b', label: 'b', lots: 3 }]);
    expect(d.days[0].state).toBe('up_slight');
    expect(d.days[1].state).toBe('unknown');
  });
  it('refuses a read with no day and a share outside 0..1', () => {
    expect(decodeMarketDay({ met: 1 })).toBeNull();
    expect(decodeMarketDay({ ...read, usual_share: 1 })!.usualShare).toBeNull();
  });
  it('scores reserve lots only: a no-reserve sale never moves the line', () => {
    expect(runningShare(decodeMarketDay(read)!.lots).map((p) => p.share)).toEqual([1, 0.5, 2 / 3]);
  });
});
