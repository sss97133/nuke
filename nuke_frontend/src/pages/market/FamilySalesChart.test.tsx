// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
import FamilySalesChart, {
  batMove,
  clearFamilySalesReads,
  computeFacetDistributionSummary,
  deriveSaleSubModel,
  deriveSaleTooltipFacets,
  eraMoves,
  eraOf,
  filterSalesBySubModel,
  inferActiveFacetAxis,
  logTicks,
  mixFixed,
  parseFamilySales,
  quantile,
  resolveSaleIdentityMark,
  rollingBand,
  rollingMedian,
  venueOf,
  type Sale,
} from './FamilySalesChart';

const DAY = 86_400_000;
const now = Date.now();
const day = (n: number) => new Date(now - n * DAY).toISOString().slice(0, 10);
const sale = (i: number, ago: number, usd: number, source: string | null): Sale =>
  ({ vehicle_id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, sale_date: day(ago), usd, source, year: 1990, model: '911 Carrera' });
// The reader's one value (20261015234500): n in the window and the newest rows as arrays.
const value = (sales: Sale[], n = sales.length) => ({ n, returned: sales.length, truncated: n > sales.length, window_from: day(1825),
  rows: sales.map((s) => [s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model]) });

describe('the chart\'s arithmetic', () => {
  it('ticks a log price axis on the 1-2.5-5 ladder', () => {
    expect(logTicks(8000, 120000)).toEqual([10000, 25000, 50000, 100000]);
  });
  it('draws a rolling median only where five sales stand inside the window', () => {
    const pts = [0, 1, 2, 3, 4, 200].map((d, i) => ({ t: d * DAY, usd: [10, 20, 30, 40, 50, 99][i] }));
    const line = rollingMedian(pts);
    expect(line[0]).toEqual({ t: 0, usd: 30 });
    expect(line.every((p) => p.usd !== 99)).toBe(true);
  });
  it('reads BaT\'s median last 12 months against the 12 before, and nothing under 5 a year', () => {
    const sales = [
      ...[1, 2, 3, 4, 5].map((i) => sale(i, 30 * i, 100000 + i * 1000, 'Bring a Trailer')),
      ...[6, 7, 8, 9, 10].map((i) => sale(i, 400 + i, 80000 + i * 1000, 'Bring a Trailer')),
      sale(11, 20, 900000, 'Gooding & Co'),
    ];
    expect(batMove(sales, now)).toEqual({ last: 103000, prior: 88000, nLast: 5, nPrior: 5 });
    expect(batMove(sales.slice(0, 9), now)).toBeNull();
  });
  it('groups venues, with an unknown or missing venue as other', () => {
    expect(venueOf('Bring a Trailer').key).toBe('bat');
    expect(venueOf("RM Sotheby's").key).toBe('house');
    expect(venueOf('Somewhere').key).toBe('other');
    expect(venueOf(null).key).toBe('other');
  });
});

let root: Root, container: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); fixture.rpc.mockReset(); clearFamilySalesReads(); });

it('draws one dot per sale, the venues with their counts, and BaT\'s 12-month median', async () => {
  const sales = [
    ...[1, 2, 3, 4, 5, 6].map((i) => sale(i, 20 * i, 100000 + i * 1000, 'Bring a Trailer')),
    ...[7, 8, 9, 10, 11].map((i) => sale(i, 380 + i * 5, 90000, 'Bring a Trailer')),
    sale(12, 50, 250000, 'Mecum'),
  ];
  fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f911" family="911" width={900} height={500} onOpen={() => {}} />));
  expect(fixture.rpc).toHaveBeenCalledWith('treemap_family_sales', { p_brand: 'Porsche', p_family_key: 'f911', p_limit: 15000 });
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(12);
  expect([...container.querySelectorAll('.family-sales__venue')].map((n) => n.textContent)).toEqual(['BaT 11', 'Mecum 1']);
  expect(container.querySelector('.family-sales__move')?.textContent).toContain('BaT median, last 12 mo (6)');
  expect(container.querySelector('.family-sales__plot')?.getAttribute('aria-label')).toBe('911 1990s: 12 sales over five years, price against date');
});

it('says so when the family has no dated sales, or the read fails', async () => {
  fixture.rpc.mockResolvedValue({ data: value([]), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f" family="959" width={900} height={500} onOpen={() => {}} />));
  expect(container.textContent).toContain('No dated sales of this family in the last five years.');
  fixture.rpc.mockResolvedValue({ data: null, error: { message: 'boom' } });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="g" family="917" width={900} height={500} onOpen={() => {}} />));
  expect(container.textContent).toContain('The sales of this family could not be read.');
});

it('reads the one value, says when it holds back older sales, and refuses any other shape', async () => {
  const sales = [1, 2, 3, 4, 5, 6].map((i) => sale(i, 20 * i, 100000 + i * 1000, 'Bring a Trailer'));
  expect(parseFamilySales(value(sales))?.sales).toEqual(sales);
  expect(parseFamilySales(sales)).toBeNull(); // the old set of objects
  const bare = value(sales).rows;
  expect(parseFamilySales(bare)).toEqual({ sales, n: sales.length, truncated: false });
  expect(parseFamilySales([...bare, ['x', '2026-01-01']])).toBeNull();
  // 20261210093300: rows may carry the keyed trim badge [6] and sub-model [7]
  const keyed = parseFamilySales([['k1', '2026-01-02', 50000, 'Bring a Trailer', 1968, 'Shelby GT500', 'Shelby GT500', 'Mustang Shelby GT500'],
                                  ['k2', '2026-01-03', 40000, 'Mecum', 1967, 'Mustang Coupe', null]]);
  expect(keyed?.sales[0]).toMatchObject({ trim: 'Shelby GT500', subModel: 'Mustang Shelby GT500' });
  expect(keyed?.sales[1]).toMatchObject({ trim: null });
  expect(keyed?.sales[1].subModel).toBeUndefined();
  expect(parseFamilySales([['k3', '2026-01-02', 1, null, null, null, null, null, 'extra']])).toBeNull();
  expect(parseFamilySales({ n: 1, rows: [{ vehicle_id: 'x' }] })).toBeNull();
  expect(parseFamilySales(null)).toBeNull();
  fixture.rpc.mockResolvedValue({ data: value(sales, 15000), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f911" family="911" width={900} height={500} onOpen={() => {}} />));
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('newest 6 of 15,000 sales with a date since');
  fixture.rpc.mockResolvedValue({ data: sales, error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="g911" family="911" width={900} height={500} onOpen={() => {}} />));
  expect(container.textContent).toContain('The sales of this family could not be read.');
});

it('counts a sale under the $500 floor in the caption and does not draw it below the axis', async () => {
  const sales = [...[1, 2, 3, 4, 5, 6].map((i) => sale(i, 20 * i, 100000 + i * 1000, 'Bring a Trailer')), sale(7, 30, 320, 'Bring a Trailer')];
  fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f911" family="911" width={900} height={500} onOpen={() => {}} />));
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(6);
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('7 sales with a date since');
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('1 under $500 not drawn');
});

it('hides a venue from the legend: its dots go, the median follows the rest, the axis stays', async () => {
  const sales = [...[1, 2, 3, 4, 5, 6].map((i) => sale(i, 20 * i, 100000 + i * 1000, 'Bring a Trailer')),
    sale(7, 40, 250000, 'Mecum'), sale(8, 60, 240000, 'Mecum')];
  fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="fvenue" family="911" width={900} height={500} onOpen={() => {}} />));
  const dots = () => container.querySelectorAll('svg.family-sales__plot circle').length;
  const ticks = () => [...container.querySelectorAll('.family-sales__axis')].map((n) => n.textContent).join(',');
  expect(dots()).toBe(8);
  const before = ticks();
  const mecum = [...container.querySelectorAll('button.family-sales__venue')].find((b) => b.textContent?.startsWith('Mecum'))!;
  expect(mecum.getAttribute('aria-pressed')).toBe('true');
  await act(async () => (mecum as HTMLButtonElement).click());
  expect(dots()).toBe(6);
  expect(mecum.getAttribute('aria-pressed')).toBe('false');
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('· 6 shown');
  expect(ticks()).toBe(before);
  await act(async () => (mecum as HTMLButtonElement).click());
  expect(dots()).toBe(8);
});

describe('the chart by model-year decade', () => {
  it('bands a sale by its model year\'s decade, and an unknown year as such', () => {
    expect(eraOf(1995)).toBe('1990s');
    expect(eraOf(2004)).toBe('2000s');
    expect(eraOf(null)).toBe('year unknown');
    expect(eraOf(0)).toBe('year unknown');
  });
  it('interpolates quantiles and draws the middle half only where enough sales stand', () => {
    expect(quantile([1, 2, 3, 4], 0.5)).toBe(2.5);
    expect(quantile([10, 20, 30, 40, 50], 0.25)).toBe(20);
    const pts = Array.from({ length: 10 }, (_, i) => ({ t: i * DAY, usd: 100 + i }));
    const band = rollingBand(pts, 14, 60, 8);
    expect(band[0]).toEqual({ t: 0, p25: quantile(pts.map((p) => p.usd), 0.25), p50: quantile(pts.map((p) => p.usd), 0.5), p75: quantile(pts.map((p) => p.usd), 0.75) });
    expect(rollingBand(pts.slice(0, 5), 14, 60, 8)).toEqual([]);
  });
  it('holds last year\'s mix of decades: a shift toward dear decades does not read as a price rise', () => {
    // 1990s cheap, 2020s dear; both flat in price; the last year sold more of the dear ones.
    const mk = (i: number, ago: number, usd: number, year: number): Sale =>
      ({ vehicle_id: `v${i}`, sale_date: day(ago), usd, source: 'Bring a Trailer', year, model: '911' });
    const sales: Sale[] = [];
    let i = 0;
    for (let k = 0; k < 20; k++) sales.push(mk(i++, 400, 50_000, 1995));
    for (let k = 0; k < 20; k++) sales.push(mk(i++, 400, 200_000, 2021));
    for (let k = 0; k < 20; k++) sales.push(mk(i++, 30, 50_000, 1996));
    for (let k = 0; k < 60; k++) sales.push(mk(i++, 30, 200_000, 2022));
    const moves = eraMoves(sales, now);
    expect(moves.map((m) => m.era)).toEqual(['1990s', '2020s']);
    expect(moves.every((m) => m.last === m.prior)).toBe(true);
    expect(mixFixed(moves)).toEqual({ change: 0, nLast: 80, nPrior: 40, eras: 2 });
    expect(batMove(sales, now)!.last).toBeGreaterThan(batMove(sales, now)!.prior);
  });
  it('says nothing for one decade, or under 15 BaT sales a year in a decade', () => {
    expect(mixFixed([{ era: '1990s', last: 2, prior: 1, nLast: 20, nPrior: 20 }])).toBeNull();
    const few: Sale[] = Array.from({ length: 10 }, (_, k) => ({ vehicle_id: `f${k}`, sale_date: day(30 + 400 * (k % 2)), usd: 9000, source: 'Bring a Trailer', year: 1970, model: '911' }));
    expect(eraMoves(few, now)).toEqual([]);
  });
});

it('draws a panel per decade with eight or more sales, counts the rest, and counts sales past the price axis', async () => {
  const mk = (i: number, ago: number, usd: number, year: number | null): Sale =>
    ({ vehicle_id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, sale_date: day(ago), usd, source: 'Bring a Trailer', year, model: '911' });
  const sales: Sale[] = [];
  let i = 1;
  for (let k = 0; k < 40; k++) sales.push(mk(i++, 10 + k * 20, 60_000 + k * 1000, 1995));
  for (let k = 0; k < 40; k++) sales.push(mk(i++, 15 + k * 20, 150_000 + k * 1000, 2016));
  for (let k = 0; k < 3; k++) sales.push(mk(i++, 30 + k, 900_000, 1973));
  sales.push(mk(i++, 40, 3_400_000, 2019));
  fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f911" family="911" width={1200} height={600} onOpen={() => {}} />));
  const labels = [...container.querySelectorAll('svg.family-sales__plot')].map((p) => p.getAttribute('aria-label'));
  expect(labels).toEqual(['911 1990s: 40 sales over five years, price against date', '911 2010s: 41 sales over five years, price against date']);
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('3 with a rare or unknown model year not drawn');
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('81 shown');
  expect(container.querySelectorAll('svg.family-sales__plot path.family-sales__edge').length).toBeGreaterThan(0);
  expect(container.querySelector('.family-sales__title')?.textContent).toMatch(/· \d+ outside \$[\d.]+K–\$[\d.]+[KM] on the edge/);
});

const floor = { sales_each_year: 30, sales_total: 150, flat_within: 0.05, chip_sales_each_year: 15 };

it('separates dated dots and adjusted samples, keeping the historical index and its band', async () => {
  const sales = [
    ...Array.from({ length: 12 }, (_, k) => sale(k + 1, 10 + 8 * k, 100000 + k * 1000, 'Bring a Trailer')),
    ...[13, 14, 15, 16, 17].map((i) => sale(i, 380 + i * 5, 90000, 'Bring a Trailer')),
  ];
  const q = (daysAgo: number) => new Date(Date.now() - daysAgo * 86_400_000).toISOString().slice(0, 10);
  const index = {
    brand: 'Ferrari', family_key: 'f430', floor, period_kind: 'quarter', fitted_at: '2026-10-16T11:20:00Z', stale: false, counts: { n_last12: 79, n_prior12: 43, n_total: 334 },
    change: { verdict: 'up', change_12m: 0.388, lo: 0.295, hi: 0.488, n_prior12: 43, n_last12: 79, raw_change: 0.375, pairs: 23, rs_change: 0.52,
      chips: [
        { key: 'coupe-f1', label: 'Coupe F1', change_12m: 0.41, lo: 0.3, hi: 0.52, n_prior12: 20, n_last12: 31, verdict: 'up' },
        { key: '16m', label: 'Scuderia / 16M', change_12m: null, lo: null, hi: null, n_prior12: 2, n_last12: 4, verdict: 'too few to tell' }] },
    series: [400, 300, 200, 100, 10].map((d, i) => ({ period_start: q(d), index_usd: 100000 + i * 10000, lo_usd: 90000 + i * 10000,
      hi_usd: 110000 + i * 10000, n: 20, raw_median_usd: 95000 + i * 12000 })),
  };
  fixture.rpc.mockImplementation((fn: string) => Promise.resolve(fn === 'treemap_family_sales' ? { data: value(sales), error: null }
    : fn === 'family_price_index_read' ? { data: index, error: null } : { data: null, error: { message: 'none' } }));
  await act(async () => root.render(<FamilySalesChart brand="Ferrari" familyKey="f430" family="F430" width={900} height={500} onOpen={() => {}} />));
  expect(fixture.rpc).toHaveBeenCalledWith('family_price_index_read', { p_brand: 'Ferrari', p_family_key: 'f430' });
  expect(container.querySelector('.family-sales')?.classList.contains('family-sales--indexed')).toBe(true);
  expect(container.querySelector('.family-index__answer')?.textContent).toBe('+38.8%');
  expect(container.querySelector('.family-index')?.textContent).toContain('95% interval +29.5% to +48.8%');
  // one readable segment is not a row worth drawing
  expect(container.querySelectorAll('.family-index__chip')).toHaveLength(0);
  const fit = container.querySelector('.family-index')!.textContent!;
  expect(fit).toContain('43 sales in the prior 365 days → 79 in the latest 365');
  expect(fit).toContain('Fitted Oct 16, 2026 UTC');
  expect(fit).not.toMatch(/plain median|122 sales|±/);
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('17 shown');
  expect(container.querySelectorAll('svg.family-sales__plot')).toHaveLength(1);
  expect(container.querySelector('path.family-sales__ref')?.getAttribute('d')).toMatch(/^M/);
  expect(container.querySelector('path.family-sales__ref-band')).not.toBeNull();
  expect(container.querySelector('path.family-sales__median--plain')).not.toBeNull();
  expect(container.querySelector('.family-sales__move')).toBeNull();
});

it('keeps supported segments separate and never splices a median from plotted rows into the fit', async () => {
  // 12 sales in the last year at about $100k, 12 the year before at about $150k: a plain median that fell by a third
  const sales = Array.from({ length: 24 }, (_, k) => sale(k + 1, 10 + 30 * k, (k < 12 ? 100000 : 150000) + k * 100, 'Bring a Trailer'));
  const index = { brand: 'Chevrolet', family_key: 'vette', floor, period_kind: 'quarter', fitted_at: '2026-10-16T11:20:00Z', stale: false, counts: { n_last12: 12, n_prior12: 12, n_total: 200 },
    change: { verdict: 'flat', change_12m: 0.01, lo: -0.02, hi: 0.04, n_last12: 40, n_prior12: 35, chips: [
      { key: 'a', label: 'C2 1963–67', change_12m: 0.05, lo: 0.01, hi: 0.09, n_last12: 20, n_prior12: 18, verdict: 'up' },
      { key: 'b', label: 'C8 2020+', change_12m: -0.11, lo: -0.18, hi: -0.04, n_last12: 30, n_prior12: 22, verdict: 'down' },
      { key: 'c', label: 'C5 1997–2004', change_12m: null, lo: null, hi: null, n_last12: 3, n_prior12: 2, verdict: 'too few to tell' }] },
    series: [400, 300, 200, 100, 10].map((d, i) => ({ period_start: new Date(Date.now() - d * 86_400_000).toISOString().slice(0, 10),
      index_usd: 100000 + i, lo_usd: 95000, hi_usd: 105000, n: 20, raw_median_usd: 120000 })) };
  fixture.rpc.mockImplementation((fn: string) => Promise.resolve(fn === 'treemap_family_sales' ? { data: value(sales), error: null }
    : fn === 'family_price_index_read' ? { data: index, error: null } : { data: null, error: { message: 'none' } }));
  await act(async () => root.render(<FamilySalesChart brand="Chevrolet" familyKey="vette" family="Corvette" width={900} height={500} onOpen={() => {}} />));
  expect([...container.querySelectorAll('.family-index__chip')].map((c) => c.textContent)).toEqual(['C2 1963–67 +5.0%', 'C8 2020+ -11.0%', 'C5 1997–2004 unclear']);
  const fit = container.querySelector('.family-index')!.textContent!;
  expect(fit).toContain('Roughly flat');
  expect(fit).toContain('35 sales in the prior 365 days → 40 in the latest 365');
  expect(fit).not.toContain('plain median');
  expect(container.querySelector('.family-index__chip')?.getAttribute('title')).toContain('prior 18 → latest 20 sales');
});

it('renders automotive generation cohort pills and scopes plotted sales when an era is selected', async () => {
  const mk = (i: number, ago: number, usd: number, year: number): Sale =>
    ({ vehicle_id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, sale_date: day(ago), usd, source: 'Bring a Trailer', year, model: 'Mustang' });
  const sales: Sale[] = [
    ...Array.from({ length: 10 }, (_, k) => mk(k + 1, 15 + k * 10, 45_000 + k * 500, 1967)),
    ...Array.from({ length: 8 }, (_, k) => mk(k + 20, 20 + k * 10, 22_000 + k * 500, 1989)),
  ];
  const onSelectEra = vi.fn();
  fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
  await act(async () => root.render(
    <FamilySalesChart brand="Ford" familyKey="mustang" family="Mustang" width={900} height={500} onOpen={() => {}} selectedEra={null} onSelectEra={onSelectEra} />,
  ));
  const eraBtns = [...container.querySelectorAll('button.family-sales__era')];
  expect(eraBtns.map((b) => b.textContent)).toEqual([
    'All eras',
    "1st Gen '64–'73 (10)",
    "Fox Body '79–'93 (8)",
  ]);
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(18);
  await act(async () => (eraBtns[2] as HTMLButtonElement).click());
  expect(onSelectEra).toHaveBeenCalledWith('1979-1993');

  await act(async () => root.render(
    <FamilySalesChart brand="Ford" familyKey="mustang" family="Mustang" width={900} height={500} onOpen={() => {}} selectedEra="1979-1993" onSelectEra={onSelectEra} />,
  ));
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(8);
});

it('reserves vertical headroom for multi-row index chips and generation pills so panels never overlap the header or legend', async () => {
  const mk = (i: number, ago: number, usd: number, year: number): Sale =>
    ({ vehicle_id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, sale_date: day(ago), usd, source: 'Bring a Trailer', year, model: 'Mustang' });
  const sales: Sale[] = [
    ...Array.from({ length: 10 }, (_, k) => mk(k + 1, 15 + k * 10, 45_000 + k * 500, 1967)),
    ...Array.from({ length: 10 }, (_, k) => mk(k + 20, 20 + k * 10, 32_000 + k * 500, 1972)),
    ...Array.from({ length: 10 }, (_, k) => mk(k + 40, 25 + k * 10, 22_000 + k * 500, 1989)),
    ...Array.from({ length: 10 }, (_, k) => mk(k + 60, 30 + k * 10, 25_000 + k * 500, 1998)),
    ...Array.from({ length: 10 }, (_, k) => mk(k + 80, 35 + k * 10, 30_000 + k * 500, 2008)),
  ];
  const index = {
    brand: 'Ford', family_key: 'mustang', floor, period_kind: 'month',
    fitted_at: '2026-10-16T11:20:00Z',
    stale: false,
    counts: { n_last12: 1820, n_prior12: 1626, n_total: 7157 },
    change: {
      verdict: 'up',
      change_12m: 0.0388,
      lo: 0.0129,
      hi: 0.0654,
      n_last12: 1820,
      n_prior12: 1626,
      chips: [
        { key: 's197', label: 'S197 2005–14', change: 0.0257, lo: -0.0212, hi: 0.0747, n_last12: 362, n_prior12: 337, verdict: 'flat' },
        { key: 'g1-64-66', label: '1964½–66', change: 0.0139, lo: -0.0333, hi: 0.0635, n_last12: 329, n_prior12: 299, verdict: 'flat' },
        { key: 'sn95', label: 'SN95 1994–2004', change: 0.087, lo: 0.0177, hi: 0.161, n_last12: 171, n_prior12: 172, verdict: 'up' },
        { key: 's550', label: 'S550 2015–23', change: null, lo: null, hi: null, n_last12: 255, n_prior12: 212, verdict: 'too few to tell' },
        { key: 'fox', label: 'Fox 1979–93', change: null, lo: null, hi: null, n_last12: 239, n_prior12: 202, verdict: 'too few to tell' },
        { key: 's650', label: 'S650 2024+', change: null, lo: null, hi: null, n_last12: 19, n_prior12: 12, verdict: 'too few to tell' },
      ],
    },
    series: [],
  };
  fixture.rpc.mockImplementation((fn: string) =>
    Promise.resolve(fn === 'treemap_family_sales' ? { data: value(sales), error: null }
      : fn === 'family_price_index_read' ? { data: index, error: null }
      : { data: null, error: { message: 'none' } }),
  );
  await act(async () => root.render(
    <FamilySalesChart brand="Ford" familyKey="mustang" family="Mustang" width={1000} height={420} onOpen={() => {}} selectedEra={null} onSelectEra={() => {}} />,
  ));
  const rootEl = container.querySelector('.family-sales')!;
  expect([...rootEl.children].map((el) => el.className)).toEqual([
    'family-sales__head',
    'family-sales__legend',
    'family-sales__panels',
  ]);
  const plotEl = container.querySelector('svg.family-sales__plot')!;
  // With 2 rows of panels in a 420px container and extra headroom for chips + eras (92 + 44 + 28 = 164),
  // each panel height is floor((420 - 164 - 6) / 2) = 125 (< 161 without headroom).
  expect(Number(plotEl.getAttribute('height'))).toBe(125);
});

it('renders upcoming supply strip and right-edge Model 33 finish-estimate bands when treemap_family_upcoming_supply returns live lots', async () => {
  const sales = [1, 2, 3, 4, 5, 6].map((i) => sale(i, 20 * i, 100000 + i * 1000, 'Bring a Trailer'));
  const supply = {
    as_of: '2026-10-17T18:00:00Z',
    brand: 'Porsche',
    family_key: 'f911',
    finish_model: 33,
    finish_fresh: true,
    counts: { bat_live: 2, auction_calendar: 3, facebook_marketplace: 1, total: 6 },
    live_lots: [
      {
        vehicle_id: 'live-911-1',
        year: 1995,
        make: 'Porsche',
        model: '911 Carrera',
        title: '1995 Porsche 911 Carrera',
        current_bid: 82000,
        ends_at: '2026-10-19T20:00:00Z',
        source_url: 'https://bringatrailer.com/listing/1995-porsche-911-carrera/',
        no_reserve: true,
        band_p10: 90000,
        band_p50: 112000,
        band_p90: 138000,
        finish_estimate: 118000,
        finish_low: 96000,
        finish_high: 142000,
        finish_grade: 'A',
        finish_model: 33,
      },
    ],
    calendar_lots: [],
    classified_lots: [],
  };
  const onOpen = vi.fn();
  fixture.rpc.mockImplementation((fn: string) => {
    if (fn === 'treemap_family_sales') return Promise.resolve({ data: value(sales), error: null });
    if (fn === 'treemap_family_upcoming_supply') return Promise.resolve({ data: supply, error: null });
    return Promise.resolve({ data: null, error: { message: 'none' } });
  });
  await act(async () => root.render(<FamilySalesChart brand="Porsche" familyKey="f911" family="911" width={900} height={500} onOpen={onOpen} />));
  const supplyStrip = container.querySelector('.family-sales__supply');
  expect(supplyStrip).not.toBeNull();
  expect(supplyStrip?.textContent).toContain('UPCOMING 1');
  expect(supplyStrip?.textContent).toContain('1 BaT live · M33');
  expect(supplyStrip?.textContent).toContain('→ est $118K ($96K–$142K)');
  expect(container.querySelectorAll('g.family-sales__live-whisker')).toHaveLength(1);
  expect(container.querySelector('line.family-sales__live-band')).not.toBeNull();
  expect(container.querySelector('path.family-sales__live-diamond')).not.toBeNull();
  const chip = container.querySelector('button.family-sales__supply-chip') as HTMLButtonElement;
  await act(async () => chip.click());
  expect(onOpen).toHaveBeenCalledWith('live-911-1');
});

it('filters to exact sub-model sales when selecting the base sub-model ("Mustang") rather than matching every "Mustang *" variant', () => {
  const rows = [
    { model: 'Mustang', id: 1 },
    { model: 'Mustang', id: 2 },
    { model: 'Mustang Mach 1', id: 3 },
    { model: 'Mustang Boss 429', id: 4 },
    { model: 'Shelby GT500', id: 5 },
  ];
  expect(filterSalesBySubModel(rows, 'Mustang').map((r) => r.id)).toEqual([1, 2]);
  // Prefix fallback still works when a query string has no exact sub-model match
  expect(filterSalesBySubModel(rows, 'Mustang Boss').map((r) => r.id)).toEqual([4]);
});

describe('sale dot tooltip facets and period SVG identity marks', () => {
  it('derives raw, series, trim, and body sub-models via deriveSaleSubModel and keeps only facets distinct from raw', () => {
    const c10Sale: Sale = {
      vehicle_id: 'veh-c10-cheyenne-76',
      sale_date: day(15),
      usd: 46500,
      source: 'Bring a Trailer',
      year: 1976,
      model: 'C10 · 1976 Chevrolet C10 Cheyenne Fleetside Short Bed',
    };
    const ctx = { brand: 'Chevrolet', family: 'Pickup' };

    expect(deriveSaleSubModel(c10Sale, 'raw', ctx)).toBe('C10');
    expect(deriveSaleSubModel(c10Sale, 'series', ctx)).toBe('C10 (1/2-Ton 2WD)');
    expect(deriveSaleSubModel(c10Sale, 'trim', ctx)).toBe('Cheyenne');
    expect(deriveSaleSubModel(c10Sale, 'body', ctx)).toBe('Fleetside / Styleside');

    const tipFacets = deriveSaleTooltipFacets(c10Sale, ctx);
    expect(tipFacets.rawSubModel).toBe('C10');
    expect(tipFacets.pills).toEqual([
      { axis: 'series', axisLabel: 'SERIES', value: 'C10 (1/2-Ton 2WD)' },
      { axis: 'trim', axisLabel: 'TRIM', value: 'Cheyenne' },
      { axis: 'body', axisLabel: 'BODY', value: 'Fleetside / Styleside' },
    ]);
    expect(tipFacets.identityMark?.id).toBe('chevy-cheyenne-10-73-81');
    expect(tipFacets.badgeSvg).toContain('CHEYENNE');

    // When a sale's derived facet on an axis equals raw (e.g. "911 Carrera"), it is omitted from pills
    const carreraSale: Sale = {
      vehicle_id: 'veh-911-carrera-90',
      sale_date: day(20),
      usd: 98000,
      source: 'Bring a Trailer',
      year: 1990,
      model: '911 Carrera',
    };
    const carreraFacets = deriveSaleTooltipFacets(carreraSale, { brand: 'Porsche', family: '911' });
    expect(carreraFacets.rawSubModel).toBe('911 Carrera');
    expect(carreraFacets.pills).toEqual([]);
    expect(resolveSaleIdentityMark(carreraSale, { brand: 'Porsche', family: '911' })?.id).toBe(
      'porsche-stuttgart-crest',
    );
  });

  it('enriches the hovered sale dot tooltip card with SERIES, TRIM, and BODY facet pills and period SVG identity mark', async () => {
    const sales: Sale[] = [
      {
        vehicle_id: 'veh-k10-cheyenne-super-74',
        sale_date: '2022-01-01',
        usd: 68500,
        source: 'Bring a Trailer',
        year: 1974,
        model: 'K10 · 1974 Chevrolet K10 Cheyenne Super Stepside',
      },
      ...[1, 2, 3, 4, 5, 6, 7].map((i) => ({
        vehicle_id: `veh-c10-${i}`,
        sale_date: day(30 * i),
        usd: 32000 + i * 1500,
        source: 'Bring a Trailer',
        year: 1976,
        model: 'C10 Silverado Fleetside',
      })),
    ];

    fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
    await act(async () =>
      root.render(
        <FamilySalesChart
          brand="Chevrolet"
          familyKey="Pickup"
          family="Pickup"
          width={900}
          height={500}
          onOpen={() => {}}
        />,
      ),
    );

    const targetCircle = container.querySelector<SVGCircleElement>(
      'circle[data-vehicle-id="veh-k10-cheyenne-super-74"]',
    );
    expect(targetCircle).not.toBeNull();

    const cx = Number(targetCircle!.getAttribute('cx'));
    const cy = Number(targetCircle!.getAttribute('cy'));
    const plotSvg = container.querySelector<SVGSVGElement>('svg.family-sales__plot')!;

    await act(async () => {
      plotSvg.dispatchEvent(
        new MouseEvent('mousemove', { bubbles: true, clientX: cx, clientY: cy }),
      );
    });

    const tooltip = container.querySelector('[data-testid="family-sales-tooltip"]');
    expect(tooltip).not.toBeNull();
    expect(tooltip?.textContent).toContain('1974 K10');
    expect(tooltip?.textContent).toContain('$68,500');
    expect(tooltip?.textContent).toContain('Jan 1, 2022');
    expect(container.querySelector('.family-sales__title')?.textContent).toContain('since Jan 2022');

    const markEl = container.querySelector('[data-testid="family-sales-tip-mark"]');
    expect(markEl).not.toBeNull();
    expect(markEl?.getAttribute('data-mark-id')).toBe('chevy-cheyenne-super-10-73-74');
    expect(markEl?.innerHTML).toContain('CHEYENNE');
    expect(markEl?.innerHTML).toContain('SUPER');

    const seriesPill = container.querySelector('[data-testid="family-sales-tip-facet-series"]');
    const trimPill = container.querySelector('[data-testid="family-sales-tip-facet-trim"]');
    const bodyPill = container.querySelector('[data-testid="family-sales-tip-facet-body"]');

    expect(seriesPill?.textContent).toBe('SERIES · K10 (1/2-Ton 4x4)');
    expect(trimPill?.textContent).toBe('TRIM · Cheyenne Super');
    expect(bodyPill?.textContent).toBe('BODY · Stepside / Flareside');
  });
});

describe('facet distribution summary strip in FamilySalesChart header bar', () => {
  it('computes matched dot count, median sold price, and sold-through rate for the active facet cohort vs. the overall family cohort', () => {
    const sales: Sale[] = [
      { vehicle_id: 's1', sale_date: day(10), usd: 58000, source: 'Bring a Trailer', year: 1977, model: 'C10 Silverado Fleetside' },
      { vehicle_id: 's2', sale_date: day(20), usd: 62000, source: 'Bring a Trailer', year: 1978, model: 'C10 Silverado Stepside' },
      { vehicle_id: 's3', sale_date: day(30), usd: 66000, source: 'Mecum', year: 1979, model: 'K10 Silverado Short Bed' },
      { vehicle_id: 'c1', sale_date: day(40), usd: 42000, source: 'Bring a Trailer', year: 1975, model: 'C10 Cheyenne Fleetside' },
      { vehicle_id: 'c2', sale_date: day(50), usd: 44000, source: 'Bring a Trailer', year: 1976, model: 'C10 Cheyenne Stepside' },
      { vehicle_id: 'd1', sale_date: day(60), usd: 28000, source: 'Mecum', year: 1974, model: 'C10 Custom Deluxe Long Bed' },
      { vehicle_id: 'd2', sale_date: day(70), usd: 30000, source: 'Mecum', year: 1978, model: 'C20 Custom Deluxe Fleetside' },
      { vehicle_id: 'd3', sale_date: day(80), usd: 32000, source: 'Bring a Trailer', year: 1980, model: 'C10 Scottsdale Fleetside' },
    ];
    const familyModels = [
      { name: 'C10 Silverado', count: 30, sold_any: 27, offered: 30 }, // 90% sold-through
      { name: 'C10 Cheyenne', count: 20, sold_any: 16, offered: 20 },  // 80% sold-through
      { name: 'C10 Custom Deluxe', count: 30, sold_any: 21, offered: 30 }, // 70% sold-through
      { name: 'C10 Scottsdale', count: 20, sold_any: 16, offered: 20 }, // 80% sold-through
    ];

    expect(inferActiveFacetAxis('Silverado', null, { brand: 'Chevrolet', family: 'Pickup' })).toBe('trim');
    expect(inferActiveFacetAxis('C10 (1/2-Ton 2WD)', null, { brand: 'Chevrolet', family: 'Pickup' })).toBe('series');
    expect(inferActiveFacetAxis('Stepside / Flareside', null, { brand: 'Chevrolet', family: 'Pickup' })).toBe('body');

    const summary = computeFacetDistributionSummary({
      allSales: sales,
      brand: 'Chevrolet',
      family: 'Pickup',
      facetAxis: 'trim',
      selectedFacet: 'Silverado',
      familyModels,
    });

    expect(summary).not.toBeNull();
    expect(summary?.axis).toBe('trim');
    expect(summary?.axisLabel).toBe('TRIM');
    expect(summary?.activeFacet).toBe('Silverado');
    expect(summary?.matchedCount).toBe(3);
    expect(summary?.familyCount).toBe(8);
    expect(summary?.matchedMedianUsd).toBe(62000);
    // Overall family sorted: [28k, 30k, 32k, 42k, 44k, 58k, 62k, 66k] -> p50 = 43000
    expect(summary?.familyMedianUsd).toBe(43000);
    expect(summary?.matchedSellThroughRate).toBeCloseTo(0.9, 5);
    // Overall family outcomes: (27+16+21+16) / (30+20+30+20) = 80 / 100 = 0.80
    expect(summary?.familySellThroughRate).toBeCloseTo(0.8, 5);
  });

  it('renders interactive facet cohort pills and compares active facet vs. family metrics in FamilySalesChart', async () => {
    const sales: Sale[] = [
      { vehicle_id: 's1', sale_date: day(10), usd: 58000, source: 'Bring a Trailer', year: 1977, model: 'C10 Silverado Fleetside' },
      { vehicle_id: 's2', sale_date: day(20), usd: 62000, source: 'Bring a Trailer', year: 1978, model: 'C10 Silverado Stepside' },
      { vehicle_id: 's3', sale_date: day(30), usd: 66000, source: 'Mecum', year: 1979, model: 'K10 Silverado Short Bed' },
      { vehicle_id: 'c1', sale_date: day(40), usd: 42000, source: 'Bring a Trailer', year: 1975, model: 'C10 Cheyenne Fleetside' },
      { vehicle_id: 'c2', sale_date: day(50), usd: 44000, source: 'Bring a Trailer', year: 1976, model: 'C10 Cheyenne Stepside' },
      { vehicle_id: 'd1', sale_date: day(60), usd: 28000, source: 'Mecum', year: 1974, model: 'C10 Custom Deluxe Long Bed' },
      { vehicle_id: 'd2', sale_date: day(70), usd: 30000, source: 'Mecum', year: 1978, model: 'C20 Custom Deluxe Fleetside' },
      { vehicle_id: 'd3', sale_date: day(80), usd: 32000, source: 'Bring a Trailer', year: 1980, model: 'C10 Scottsdale Fleetside' },
    ];
    const familyModels = [
      { name: 'C10 Silverado', count: 30, sold_any: 27, offered: 30 },
      { name: 'C10 Cheyenne', count: 20, sold_any: 16, offered: 20 },
      { name: 'C10 Custom Deluxe', count: 30, sold_any: 21, offered: 30 },
      { name: 'C10 Scottsdale', count: 20, sold_any: 16, offered: 20 },
    ];
    const onSelectFacet = vi.fn();

    fixture.rpc.mockResolvedValue({ data: value(sales), error: null });
    await act(async () =>
      root.render(
        <FamilySalesChart
          brand="Chevrolet"
          familyKey="Pickup"
          family="Pickup"
          width={960}
          height={520}
          onOpen={() => {}}
          facetAxis="trim"
          selectedModel="Silverado"
          familyModels={familyModels}
          onSelectFacet={onSelectFacet}
        />,
      ),
    );

    const summaryEl = container.querySelector('[data-testid="family-sales-facet-summary"]');
    expect(summaryEl).not.toBeNull();
    expect(summaryEl?.getAttribute('data-facet-axis')).toBe('trim');

    const badgeEl = container.querySelector('[data-testid="family-sales-facet-badge"]');
    expect(badgeEl?.textContent).toBe('TRIM');

    const activeEl = container.querySelector('[data-testid="family-sales-facet-active"]');
    expect(activeEl?.textContent).toBe('Silverado');

    const countsEl = container.querySelector('[data-testid="family-sales-facet-counts"]');
    expect(countsEl?.textContent).toBe('3 of 8 dots (38%)');

    const mediansEl = container.querySelector('[data-testid="family-sales-facet-medians"]');
    expect(mediansEl?.textContent).toContain('median $62K vs $43K Pickup (▲44%)');

    const sellThroughEl = container.querySelector('[data-testid="family-sales-facet-sellthrough"]');
    expect(sellThroughEl?.textContent).toBe('90% vs 80% sold');

    // Plotted dots are scoped to the 3 Silverado sales
    expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(3);

    const silveradoPill = container.querySelector<HTMLButtonElement>(
      '[data-testid="family-sales-facet-pill-Silverado"]',
    );
    const cheyennePill = container.querySelector<HTMLButtonElement>(
      '[data-testid="family-sales-facet-pill-Cheyenne"]',
    );
    expect(silveradoPill?.getAttribute('aria-pressed')).toBe('true');
    expect(cheyennePill?.getAttribute('aria-pressed')).toBe('false');

    // Clicking another facet pill invokes onSelectFacet with that cohort
    await act(async () => {
      cheyennePill!.click();
    });
    expect(onSelectFacet).toHaveBeenLastCalledWith('Cheyenne');

    // Clicking the active facet pill toggles back to null (all cohorts)
    await act(async () => {
      silveradoPill!.click();
    });
    expect(onSelectFacet).toHaveBeenLastCalledWith(null);
  });
});


it('keeps single-family forecasts and indices out of the GM Truck umbrella', async () => {
  fixture.rpc.mockResolvedValue({ data: value([]), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Chevrolet" familyKey="pickup" family="Truck" width={900} height={500} onOpen={() => {}} />));
  expect(fixture.rpc).toHaveBeenCalledWith('treemap_family_sales', { p_brand: 'Chevrolet', p_family_key: 'pickup', p_limit: 15000 });
  expect(fixture.rpc.mock.calls.some(([name]) => name === 'treemap_family_upcoming_supply' || name === 'family_price_index_read')).toBe(false);
});

it('intersects selected IDs with accepted sale rows and never invents points for other member records', async () => {
  const accepted = [sale(1, 20, 30000, 'Mecum'), sale(2, 30, 40000, 'Mecum')];
  fixture.rpc.mockResolvedValue({ data: value(accepted), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Chevrolet" familyKey="pickup" family="Truck" width={900} height={500} memberIds={new Set([accepted[0].vehicle_id, 'member-without-accepted-sale'])} onOpen={() => {}} />));
  expect(fixture.rpc).toHaveBeenCalledWith('treemap_family_sales', { p_brand: 'Chevrolet', p_family_key: 'pickup', p_limit: 15000 });
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(1);
  await act(async () => root.render(<FamilySalesChart brand="Chevrolet" familyKey="pickup" family="Truck" width={900} height={500} memberIds={new Set()} onOpen={() => {}} />));
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(0);
});

it('withholds a selected chart when its source sale window is incomplete', async () => {
  const accepted = [sale(1, 20, 30000, 'Mecum')];
  fixture.rpc.mockResolvedValue({ data: value(accepted, 10), error: null });
  await act(async () => root.render(<FamilySalesChart brand="Chevrolet" familyKey="pickup" family="Truck" width={900} height={500} memberIds={new Set([accepted[0].vehicle_id])} onOpen={() => {}} />));
  expect(container.textContent).toContain('Complete sales for this selection are unavailable');
  expect(container.querySelectorAll('svg.family-sales__plot circle')).toHaveLength(0);
});

describe('the recorded family estimate', () => {
  const change = { verdict: 'too few to tell', change_12m: 0.104, lo: -0.012, hi: 0.2336, n_prior12: 136, n_last12: 183 };
  const index = {
    brand: 'Chevrolet', family_key: 'blazer', floor, as_of: '2026-12-13T00:01:00Z',
    fitted_at: '2026-12-12T00:01:00Z', stale: false, change,
    counts: { n_prior12: 138, n_last12: 184, n_total: 803 },
  };
  const sales = Array.from({ length: 10 }, (_, n) => sale(n, n * 35, 35000 + n, 'Mecum'));
  const render = async (delta: Record<string, unknown> = {}, selectedYear?: number) => {
    fixture.rpc.mockImplementation(async (name: string) => ({
      data: name === 'treemap_family_sales' ? value(sales) : name === 'family_price_index_read' ? { ...index, ...delta } : null,
      error: null,
    }));
    await act(async () => root.render(
      <FamilySalesChart brand="Chevrolet" familyKey="blazer" family="K5 Blazer"
        width={390} height={460} onOpen={() => {}} selectedYear={selectedYear} />,
    ));
    return container.querySelector('.family-index')?.textContent;
  };

  it('distinguishes an interval crossing zero from a sparse sample, even without a series', async () => {
    const fit = await render();
    expect(fit).toContain('Direction unclear');
    expect(fit).toContain('95% interval -1.2% to +23.4%');
    expect(fit).toContain('136 sales in the prior 365 days → 183 in the latest 365');
    expect(fit).toContain('Fitted Dec 12, 2026 UTC');
    expect(fit).not.toMatch(/Too few|10.4%|138|184|319/);
    const venue = container.querySelector<HTMLButtonElement>('.family-sales__venue')!;
    await act(async () => venue.click());
    expect(container.querySelector('.family-index')).toBeNull();
    await act(async () => venue.click());
    expect(container.querySelector('.family-index')?.textContent).toBe(fit);
    expect(await render({}, 1990)).toBeUndefined();
  });

  it('uses the read clock and rolling counts only for a family without a fit', async () => {
    const fit = await render({ change: null, fitted_at: null, counts: { n_prior12: 6, n_last12: 11, n_total: 52 } });
    expect(fit).toContain('Too few sales');
    expect(fit).toContain('6 sales in the prior 365 days → 11 in the latest 365');
    expect(fit).toContain('Checked Dec 13, 2026 UTC');
    expect(fit).not.toMatch(/Model sample|Fitted|%/);
  });

  it('does not call an eligible family waiting for a fit thin', async () => {
    expect(await render({ change: null, fitted_at: null })).toContain('No fitted estimate yet');
  });

  it('keeps stale fits dated and withholds movement, series and chips', async () => {
    const fit = await render({ stale: true, change: { ...change, verdict: 'up', lo: 0.01 },
      series: [42, 84].map(n => ({ period_start: day(n), index_usd: 25000, lo_usd: 20000, hi_usd: 30000, n })) });
    expect(fit).toContain('Update overdue');
    expect(fit).toContain('Fitted Dec 12, 2026 UTC');
    expect(fit).not.toContain('%');
    expect(container.querySelector('.family-sales__ref')).toBeNull();
  });

  it('does not replace a missing fitted count with a rolling count', async () => {
    expect(await render({ change: { ...change, n_prior12: null } })).toBeUndefined();
  });

  it('rejects a response for a different family', async () => {
    expect(await render({ family_key: 'other' })).toBeUndefined();
  });
});

it('does not request a single-family estimate for an aggregated Pickup chart', async () => {
  fixture.rpc.mockResolvedValue({ data: value([sale(1, 30, 23000, 'Mecum')]), error: null });
  await act(async () => root.render(
    <FamilySalesChart brand="Ford" familyKey="pickup" family="Pickup" width={720} height={420} onOpen={() => {}} />,
  ));
  expect(container.querySelector('.family-sales__title')?.textContent).toContain('1 shown');
  expect(fixture.rpc.mock.calls.some(([name]) => name === 'family_price_index_read')).toBe(false);
});
