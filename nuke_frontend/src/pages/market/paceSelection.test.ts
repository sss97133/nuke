import { describe, expect, it, vi } from 'vitest';
import { buckets, comparisonBasis, initialInspection, inspectionParams, inspectionUrl, readInspection, withoutVenue } from './paceSelection';
import { offsetDay } from './marketRecords';
import type { PaceSeries, Venue } from './MarketLine';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
const day = '2024-03-15';
const history = (n: number) => Array.from({ length: 62 }, (_, i) => ({
  day: offsetDay(day, i - 60), n, usd: n * 100, paceN: i === 61 ? null : n, paceUsd: i === 61 ? null : n * 100,
}));
const ends = { n30Start: 120, n30End: 90, usd30Start: 12000, usd30End: 9000,
  enough: true, changeN: -0.25, changeUsd: -0.25 };
const part: Venue = { house: 'A', days: history(1), weeks: [],
  ranges: { '1y': { ...ends, n30Start: 80, n30End: 30, usd30Start: 8000, usd30End: 3000 } } };
const range = { ...ends, start: offsetDay(day, -365), end: day, sold: 0, usd: 0, paceNStart: 4, paceNEnd: 3,
  paceUsdStart: 400, paceUsdEnd: 300, sample: null };
const data: PaceSeries = {
  asOf: day, lastSettled: day, settlingFrom: offsetDay(day, 1), windowDays: 30, days: history(3),
  weeks: [{ day: offsetDay(day, -420), n: 2, usd: 920, paceN: 0.1, paceUsd: 33 },
    { day, n: 21, usd: 2100, paceN: 3, paceUsd: 300 }],
  ranges: { '1y': range, '5y': { ...range, start: offsetDay(day, -1826) } },
  prices: [], houses: ['A', 'B'], venues: [part],
};

describe('a committed market selection', () => {
  it('shares only a scoped expression and ignores private or unrelated state', () => {
    const p = new URLSearchParams('favorites=mine&tab=market&paceHouse=old');
    const v = { ...initialInspection, measure: 'usd', house: 'A + B', exclude: true,
      pin: { day, view: 'out' }, check: '1'.repeat(64), peer: 'e'.repeat(64), basis: '1.2024-03-15_4_50' } as const;
    const active = inspectionParams(p, v);
    expect(active.get('favorites')).toBe('mine');
    expect(active.has('paceHouse')).toBe(false);
    const shared = new URL(inspectionUrl('A&B', 'F', '1m', v), 'https://example.test');
    expect(shared.searchParams.get('make')).toBe('A&B');
    expect(shared.searchParams.get('family')).toBe('F');
    expect(shared.searchParams.get('range')).toBe('1m');
    expect(shared.searchParams.has('favorites')).toBe(false);
    expect(readInspection(shared.searchParams)).toEqual(v);
    expect(readInspection(inspectionParams(active, initialInspection))).toEqual(initialInspection);
  });
  it('rejects invalid dates, unknown units, ambiguous scope and a detached revision', () => {
    for (const raw of ['paceDay=2024-02-31&paceView=day', 'paceUnit=bad', 'paceView=window',
      'paceWithout=A&paceHouse=B', 'paceHouse=A&paceHouse=B', 'paceHouse=A&family=f',
      'paceHouse=A&range=invalid', 'paceHouse=A&make=&family=f', 'paceHouse=A&make=all&family=f', 'paceCheck=unbound', 'paceBasis=1.28', 'pacePeer=123', 'paceDay=2024-02-29&paceView=invalid'])
      expect(readInspection(new URLSearchParams(raw))).toBeNull();
  });
  it('checks both measured periods and the opposite day, independently of chart assembly time', () => {
    const target = (s: PaceSeries) => comparisonBasis(buckets(s, null, '1y', day), 'window', day, s, null, '1y');
    const original = target(data);
    expect(target({ ...data, asOf: '2024-03-16T00:00:00Z' })).toBe(original);
    expect(target({ ...data, ranges: { '1y': { ...range, usd30Start: 12001 } } })).not.toBe(original);
    const changed = data.days.map(p => p.day === offsetDay(day, -30) ? { ...p, n: p.n + 1 } : p);
    expect(target({ ...data, days: changed })).not.toBe(original);
    const selection = { ...initialInspection, pin: { day, view: 'window' }, check: 'a'.repeat(64), basis: original } as const;
    expect(readInspection(inspectionParams(new URLSearchParams(), selection))).toEqual(selection);
  });
  it('distinguishes days entering and leaving a rolling window across leap day', () => {
    const opts = buckets(data, null, '1y', day);
    expect(opts.map(o => [o.view, o.bucket.through, o.bucket.days])).toEqual([
      ['day', day, 1], ['out', '2024-02-14', 1], ['window', day, 30],
    ]);
    expect(opts[2].bucket.expected).toEqual({ n: 90, usd: 9000 });
    expect(buckets(data, null, '1y', '2024-03-16')).toEqual([]);
    expect(buckets(data, null, '1y', '2024-02-29').at(-1)?.bucket.expected).toEqual({ n: 90, usd: 9000 });
  });
  it('keeps seven-day bars and sparse 30-day rates distinct', () => {
    const opts = buckets(data, null, '5y', data.weeks[0].day);
    expect(opts.map(o => [o.view, o.bucket.days, o.bucket.expected])).toEqual([
      ['week', 7, { n: 2, usd: 920 }], ['window', 30, { paceN: 0.1, paceUsd: 33 }],
    ]);
    const anniversary = data.ranges['5y']!.start;
    expect(buckets(data, null, '5y', anniversary)).toEqual([
      { view: 'window', bucket: { through: anniversary, days: 30, expected: { n: 120, usd: 12000 } } },
    ]);
    expect(buckets(data, null, '5y', offsetDay(anniversary, 1))).toEqual([]);
    expect(buckets(data, null, '5y', day).map(o => o.view)).toEqual(['week', 'day', 'out', 'window']);
  });
  it('removes a venue on both sides and withholds unsupported lookback, sparse rates and long exclusions', () => {
    const rest = withoutVenue(data, part, '1y')!;
    expect(rest.ranges['1y']).toMatchObject({ n30Start: 40, n30End: 60, changeN: .5, changeUsd: .5 });
    expect(rest.days[0].paceUsd).toBeNull();
    expect(rest.days[59].paceN).toBe(2);
    expect(rest.days[61].paceN).toBeNull();
    expect(buckets(data, rest, '1y', day).at(-1)?.bucket.expected).toEqual({ n: 60, usd: 6000 });
    expect(withoutVenue(data, part, '5y')).toBeNull();
    expect(withoutVenue(data, { ...part, days: history(4) }, '1y')).toBeNull();
    const thin = { ...part, ranges: { '1y': { ...part.ranges['1y']!, n30Start: 119, usd30Start: 11900 } } };
    expect(withoutVenue(data, thin, '1y')?.ranges['1y']).toMatchObject({ enough: false, changeN: null, changeUsd: null });
  });
});
