// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const rpc = vi.fn();
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));

import MarketLine, { changeText, houseMovement, isShortRange, paceText, parsePaceSeries, visiblePoints } from './MarketLine';

// The reader's shape (market_pace_series, 20261210113300), with made-up figures for the parser and the renderer.
const days = Array.from({ length: 40 }, (_, i) => {
  const d = new Date(Date.UTC(2026, 10, 1 + i)).toISOString().slice(0, 10);
  const settling = d >= '2026-12-04';
  return [d, 100 + i, 5_000_000 + i * 1000, settling ? null : 120 + i / 10, settling ? null : 6_000_000];
});
const raw = {
  scope: { brand: null, family_key: null }, houses: ['Bring a Trailer', 'Mecum', 'Bonhams'], as_of: '2026-12-10T07:10:00Z',
  fold_day: '2026-12-10', settling_from: '2026-12-04', last_settled: '2026-12-03', window_days: 30,
  days, weeks: [['2026-11-26', 700, 40_000_000, 122, 6_000_000], ['2026-12-03', 720, 41_000_000, 123.2, 6_100_000]],
  ranges: {
    '1w': { start: '2026-11-26', end: '2026-12-03', pace_n_start: 122.5, pace_n_end: 123.2, pace_usd_start: 6_000_000, pace_usd_end: 6_100_000,
      change_n: 0.0057, change_usd: 0.0167, n30_start: 3675, n30_end: 3696, sold: 800, usd: 41_000_000, enough: true },
    '1y': { start: '2025-12-03', end: '2026-12-03', pace_n_start: 100, pace_n_end: 123.2, pace_usd_start: 5_000_000, pace_usd_end: 6_100_000,
      change_n: 0.232, change_usd: 0.22, n30_start: 3000, n30_end: 3696, sold: 40000, usd: 2e9, enough: true },
    all: { start: '2001-06-08', end: '2026-12-03', pace_n_start: 0.3, pace_n_end: 123.2, pace_usd_start: 1, pace_usd_end: 6_100_000,
      change_n: 409, change_usd: 1, n30_start: 9, n30_end: 3696, sold: 1, usd: 1, enough: false },
  },
};

describe('parsePaceSeries', () => {
  it('reads the reader shape and drops what is not a series', () => {
    const s = parsePaceSeries(raw)!;
    expect(s.houses).toEqual(['Bring a Trailer', 'Mecum', 'Bonhams']);
    expect(s.days).toHaveLength(40);
    expect(s.days[35].paceN).toBeNull();
    expect(s.ranges['1w']?.changeN).toBeCloseTo(0.0057);
    expect(s.ranges.all?.enough).toBe(false);
    expect(parsePaceSeries(null)).toBeNull();
    expect(parsePaceSeries([1, 2])).toBeNull();
  });
  it('shows a range from its start, settling days included', () => {
    const s = parsePaceSeries(raw)!;
    const pts = visiblePoints(s, '1w');
    expect(pts[0].day).toBe('2026-11-26');
    expect(pts[pts.length - 1].day).toBe('2026-12-10');
  });
});

describe('text', () => {
  it('formats pace and change', () => {
    expect(paceText(123.2, 'sales')).toBe('123 records/day');
    expect(paceText(3.87, 'sales')).toBe('3.9 records/day');
    expect(paceText(6_340_995, 'usd')).toBe('$6.3M/day');
    expect(changeText(-0.0262)).toBe('▼2.6%');
    expect(changeText(0.232)).toBe('▲23.2%');
    expect(isShortRange('3m')).toBe(true);
    expect(isShortRange('1y')).toBe(false);
  });
});

describe('MarketLine', () => {
  let container: HTMLDivElement;
  let root: Root;
  beforeEach(() => {
    rpc.mockReset();
    (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
  });
  afterEach(() => { act(() => root.unmount()); container.remove(); });
  const show = async (el: React.ReactElement) => { await act(async () => { root.render(el); }); await act(async () => {}); };
  const button = (name: string) => [...container.querySelectorAll('button')].find((b) => b.textContent === name)!;

  it('faces the latest pace and the change over the visible range, and zooms by range', async () => {
    rpc.mockResolvedValue({ data: raw, error: null });
    const onRange = vi.fn();
    await show(<MarketLine brand={null} familyKey={null} scopeLabel="All makes" range="1w" onRange={onRange} />);
    expect(container.querySelector('.market-line__value')?.textContent).toBe('123 records/day');
    expect(container.querySelector('.market-line__change')?.textContent).toBe('▲0.6% vs Nov 26, 2026');
    expect(rpc).toHaveBeenCalledWith('market_pace_series', { p_brand: null, p_family_key: null });
    act(() => button('1Y').click());
    expect(onRange).toHaveBeenCalledWith('1y');
    const picker = container.querySelector<HTMLSelectElement>('select[aria-label="Chart range"]')!;
    expect(picker.value).toBe('1w');
    expect([...picker.options].map(x => x.value)).toEqual(['1w', '1m', '3m', '1y', '5y', 'all']);
    act(() => { picker.value = '5y'; picker.dispatchEvent(new Event('change', { bubbles: true })); });
    expect(onRange).toHaveBeenLastCalledWith('5y');
    await show(<MarketLine brand={null} familyKey={null} scopeLabel="All makes" range="all" onRange={onRange} />);
    expect(container.querySelector('.market-line__few')?.textContent).toBe('too few to tell');
    act(() => button('Dollars').click());
    expect(container.querySelector('.market-line__value')?.textContent).toBe('$6.1M/day');
  });

  it('has no VS selector and no hover-only readout: a key press reads a day', async () => {
    rpc.mockResolvedValue({ data: raw, error: null });
    await show(<MarketLine brand="Ford" familyKey="fam" scopeLabel="Ford Mustang" range="1w" onRange={() => {}} />);
    expect(container.textContent).not.toMatch(/\bVS\b/);
    const plot = container.querySelector('[role="img"]')!;
    act(() => { plot.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true })); });
    expect(container.textContent).toContain('Dec 9, 2026');
    expect(container.textContent).toContain('results still arriving');
  });

  it('shows the net recorded change only when the reader supplies it', async () => {
    const by_house = [
      { house: 'Bring a Trailer', base: 2693, recent: 3302 }, { house: 'Mecum', base: 938, recent: 818 },
      { house: 'Bonhams', base: 58, recent: 0 }, { house: 'Broad Arrow', base: 0, recent: 0 },
    ];
    const sample = { through: '2026-12-11', all_sources: 4652, by_house,
      movement: { house: 'Bring a Trailer', change: 609, others: -178 } };
    const ranges = { '1y': { ...raw.ranges['1y'], start: '2025-12-11', end: sample.through, sample, n30_start: 3689, n30_end: 4120 } };
    const r = parsePaceSeries({ ranges })!.ranges['1y']!;
    const answer = 'Bring a Trailer +609 · Other houses −178';
    expect(houseMovement(r, '1y', 'sales')).toBe(answer);
    expect(houseMovement(r, '1y', 'usd')).toBeNull();
    expect(houseMovement(r, 'all', 'sales')).toBeNull();
    expect(houseMovement({ ...r, enough: false }, '1y', 'sales')).toBeNull();
    expect(houseMovement({ ...r, sample: { ...r.sample!, movement: null } }, '1y', 'sales')).toBeNull();
    rpc.mockResolvedValue({ data: { ...raw, ranges } });
    await show(<MarketLine brand="House test" familyKey={null} scopeLabel="Test" range="1y" onRange={() => {}} />);
    expect(container.querySelector('summary')?.textContent).toContain(answer);
    expect(container.querySelector('table')?.textContent).toContain('Bonhams');
    await act(async () => { Array.from(container.querySelectorAll('button')).find(b => b.textContent === 'Dollars')!.click(); });
    expect(container.querySelector('summary')?.textContent).not.toContain(answer);
    // An older stored response supplies no venue amounts for the dollar view.
    expect(container.querySelector('table')).toBeNull();
  });

  it('keeps the sample scoped to the latest average, even for zero venues and sparse comparisons', async () => {
    const sample = { through: '2026-12-03', all_sources: 4100, by_house: [
      { house: 'A', recent: 3696, base: 2900 }, { house: 'B', recent: 0, base: 100 },
    ] };
    const ranges = { '1y': { ...raw.ranges['1y'], sample, enough: false } };
    rpc.mockResolvedValue({ data: { ...raw, ranges } });
    await show(<MarketLine brand="A" familyKey={null} scopeLabel="A" range="1y" onRange={() => {}} />);
    expect(container.querySelector('summary')?.textContent).toContain('3,696 priced vehicle records');
    expect(container.textContent).toContain('too few to tell');
    expect(container.textContent).toContain('Online market coverage unknown');
    expect(container.querySelector('tbody tr:last-child td:nth-last-child(2)')?.textContent).toBe('0');
    expect(container.querySelector('details')?.textContent).toContain('3,696 of 4,100 dated, priced records');
    expect(parsePaceSeries({ ranges: { '1y': { ...ranges['1y'], end: '2026-12-01' } } })?.ranges['1y']?.sample).toBeNull();
    rpc.mockReturnValue(new Promise(() => {}));
    await show(<MarketLine brand="B" familyKey={null} scopeLabel="B" range="1y" onRange={() => {}} />);
    expect(container.textContent).not.toContain('3,696');
    expect(container.textContent).not.toContain('123 records/day');
  });

  it('keeps venue, dates, dollars and outlier tests together and falls back on a stale or misaligned response', async () => {
    const earlier = { through: '2025-12-03', n: 3000, usd: 120504749, median: 22750, without_two: 117604749 };
    const recent = { through: '2026-12-03', n: 3696, usd: 159964246, median: 23000, without_two: 156012358 };
    const endpoint = { ...raw.ranges['1y'], usd30_start: earlier.usd, usd30_end: recent.usd, change_usd: 0.3275 };
    const zero = { n30_start: 0, n30_end: 0, usd30_start: 0, usd30_end: 0, enough: false };
    const zeros = (points: (string | number | null)[][]) => points.map(([d,,,n]) => [d,0,0,n == null ? null : 0,n == null ? null : 0]);
    const venues = raw.houses.map((house, i) => ({
      house, days: i ? zeros(raw.days) : raw.days, weeks: i ? zeros(raw.weeks) : raw.weeks,
      ranges: { '1y': i ? zero : endpoint },
    }));
    const response = { ...raw, by_venue: venues, ranges: { '1y': endpoint },
      price_windows: [{ ...earlier, house: null }, { ...recent, house: null },
        { ...earlier, house: 'Bring a Trailer' }, { ...recent, house: 'Bring a Trailer', n: 3695 }] };
    expect(parsePaceSeries(raw)?.venues).toEqual([]);
    expect(parsePaceSeries({ ...response, by_venue: venues.slice(1) })?.venues).toEqual([]);
    expect(parsePaceSeries({ ...response, by_venue: [{ ...venues[0], weeks: [] }, ...venues.slice(1)] })?.venues).toEqual([]);
    rpc.mockResolvedValue({ data: response });
    await show(<MarketLine brand="Split" familyKey={null} scopeLabel="Split" range="1y" onRange={() => {}} />);
    expect(container.querySelectorAll('[data-venue]')).toHaveLength(3);
    act(() => button('Dollars').click());
    expect(container.querySelector('.market-line__change')?.textContent).toContain('▲32.75%');
    expect(container.querySelector('summary')?.textContent).toContain('▲32.66% without the top two in each period');
    expect(container.querySelector('tbody')?.textContent).toContain('$22,750');
    const venue = (name: string) => container.querySelector<HTMLButtonElement>(`[aria-label^="${name} "]`)!;
    act(() => venue('Bring a Trailer').click());
    expect(container.querySelectorAll('[data-venue]')).toHaveLength(0);
    expect(container.querySelector('summary')?.textContent).not.toContain('without the top two');
    const plot = container.querySelector('[role="img"]')!;
    act(() => { plot.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true })); });
    expect(container.querySelector('.market-line__value')?.textContent).toBe('$5.0M');
    act(() => venue('Bonhams').click());
    expect(container.querySelector('.market-line__value')?.textContent).toBe('$0/day');
    expect(container.querySelector('.market-line__change')).toBeNull();
    act(() => button('Combined').click());
    expect(container.querySelectorAll('[data-venue]')).toHaveLength(3);
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it('retries a failed read on demand without claiming the market was empty', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: '57014' } })
      .mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce({ data: raw, error: null });
    await show(<MarketLine brand="Nobody" familyKey="small" scopeLabel="Small trucks" range="1y" onRange={() => {}} />);
    expect(container.querySelector('.market-line')).toBeNull();
    expect(container.textContent).toContain('Small trucks · Chart unavailable');
    expect(container.textContent).not.toContain('no measured sales');
    expect(rpc).toHaveBeenCalledTimes(1);
    await act(async () => button('Retry chart').click());
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(container.textContent).toContain('unavailable');
    await act(async () => button('Retry chart').click());
    expect(rpc).toHaveBeenCalledTimes(3);
    expect(rpc).toHaveBeenLastCalledWith('market_pace_series', { p_brand: 'Nobody', p_family_key: 'small' });
    expect(container.textContent).toContain('123 records/day');
    expect(container.textContent).not.toContain('Chart unavailable');
  });

  it('discards a late retry when the visitor switches markets and respects a valid empty result', async () => {
    let finish!: (value: unknown) => void;
    rpc.mockRejectedValueOnce(new Error('unavailable')).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }))
      .mockResolvedValueOnce({ data: { ...raw, days: [], weeks: [], ranges: {} } });
    const view = (brand: string) => <MarketLine brand={brand} familyKey={null} scopeLabel={brand} range="1y" onRange={() => {}} />;
    await show(view('Late'));
    await act(async () => button('Retry chart').click());
    expect(container.textContent).toContain('reading');
    await show(view('No results'));
    await act(async () => finish({ data: raw }));
    expect(container.textContent).not.toContain('123 records/day');
    expect(container.textContent).toContain('no priced records in this range');
    expect(container.textContent).not.toContain('Retry chart');
  });

  it('reuses a successful request briefly and fetches a new fold on a later visit', async () => {
    const clock = vi.spyOn(Date, 'now').mockReturnValue(2000000000000);
    try {
      const view = (brand: string) => <MarketLine brand={brand} familyKey={null} scopeLabel={brand} range="1y" onRange={() => {}} />;
      rpc.mockResolvedValue({ data: raw });
      await show(view('Dated'));
      await show(view('Another'));
      await show(view('Dated'));
      expect(rpc).toHaveBeenCalledTimes(2);
      await show(view('Another'));
      clock.mockReturnValue(2000000300001);
      await show(view('Dated'));
      expect(rpc).toHaveBeenCalledTimes(3);
    } finally { clock.mockRestore(); }
  });
});
