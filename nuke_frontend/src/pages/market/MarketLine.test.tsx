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
    expect(paceText(123.2, 'sales')).toBe('123 sales/day');
    expect(paceText(3.87, 'sales')).toBe('3.9 sales/day');
    expect(paceText(6_340_995, 'usd')).toBe('$6.3M/day');
    expect(changeText(-0.0262)).toBe('▼2.6%');
    expect(changeText(0.232)).toBe('▲23%');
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
    expect(container.querySelector('.market-line__value')?.textContent).toBe('123 sales/day');
    expect(container.querySelector('.market-line__change')?.textContent).toBe('▲0.6%');
    expect(rpc).toHaveBeenCalledWith('market_pace_series', { p_brand: null, p_family_key: null });
    act(() => button('1Y').click());
    expect(onRange).toHaveBeenCalledWith('1y');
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
    expect(container.textContent).toContain('settling: lots ended and not all landed');
  });

  it('explains the net recorded change only when both windows reconcile', async () => {
    const by_house = [
      { house: 'Bring a Trailer', base: 2693, recent: 3302 }, { house: 'Mecum', base: 938, recent: 818 },
      { house: 'Bonhams', base: 58, recent: 0 }, { house: 'Broad Arrow', base: 0, recent: 0 },
    ];
    const sample = { through: '2026-12-11', all_sources: 4652, by_house };
    const ranges = { '1y': { ...raw.ranges['1y'], start: '2025-12-11', end: sample.through, sample, n30_start: 3689, n30_end: 4120 } };
    const r = parsePaceSeries({ ranges })!.ranges['1y']!;
    const answer = 'Bring a Trailer +609 · Other houses −178';
    expect(houseMovement(r, '1y', 'sales')).toBe(answer);
    expect(houseMovement(r, '1y', 'usd')).toBeNull();
    expect(houseMovement(r, 'all', 'sales')).toBeNull();
    expect(houseMovement({ ...r, enough: false }, '1y', 'sales')).toBeNull();
    expect(houseMovement({ ...r, n30End: 4119 }, '1y', 'sales')).toBeNull();
    const inverse = by_house.map(h => ({ house: h.house, recent: h.base, base: h.recent }));
    expect(houseMovement({ ...r, n30Start: 4120, n30End: 3689,
      sample: { ...r.sample!, byHouse: inverse } }, '1y', 'sales')).toBe('Bring a Trailer −609 · Other houses +178');
    expect(houseMovement({ ...r, sample: { ...r.sample!, byHouse: [...by_house, by_house[3]] } }, '1y', 'sales')).toBeNull();
    rpc.mockResolvedValue({ data: { ...raw, ranges } });
    await show(<MarketLine brand="House test" familyKey={null} scopeLabel="Test" range="1y" onRange={() => {}} />);
    expect(container.querySelector('summary')?.textContent).toContain(answer);
    await act(async () => { Array.from(container.querySelectorAll('button')).find(b => b.textContent === 'Dollars')!.click(); });
    expect(container.querySelector('summary')?.textContent).not.toContain(answer);
    expect(container.querySelector('table')?.textContent).toContain('Bonhams');
  });

  it('keeps the sample scoped to the latest average, even for zero venues and sparse comparisons', async () => {
    const sample = { through: '2026-12-03', all_sources: 4100, by_house: [
      { house: 'A', recent: 3696, base: 2900 }, { house: 'B', recent: 0, base: 100 },
    ] };
    const ranges = { '1y': { ...raw.ranges['1y'], sample, enough: false } };
    rpc.mockResolvedValue({ data: { ...raw, ranges } });
    await show(<MarketLine brand="A" familyKey={null} scopeLabel="A" range="1y" onRange={() => {}} />);
    expect(container.querySelector('summary')?.textContent).toBe('3,696 of 4,100 priced sales · 30 days');
    expect(container.textContent).toContain('too few to tell');
    expect(container.textContent).toContain('Total market share unknown');
    expect(container.querySelector('tbody tr:last-child td:last-child')?.textContent).toBe('0');
    expect(container.querySelector('details')?.textContent).toContain('3,000 measured sales');
    expect(parsePaceSeries({ ranges: { '1y': { ...ranges['1y'], end: '2026-12-01' } } })?.ranges['1y']?.sample).toBeNull();
    rpc.mockReturnValue(new Promise(() => {}));
    await show(<MarketLine brand="B" familyKey={null} scopeLabel="B" range="1y" onRange={() => {}} />);
    expect(container.textContent).not.toContain('3,696');
    expect(container.textContent).not.toContain('123 sales/day');
  });

  it('renders nothing when the reader fails', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'x' } });
    await show(<MarketLine brand="Nobody" familyKey={null} scopeLabel="Nobody" range="1y" onRange={() => {}} />);
    expect(container.querySelector('.market-line')).toBeNull();
  });
});
