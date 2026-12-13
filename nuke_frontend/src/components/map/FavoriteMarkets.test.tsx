// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { AuthContext } from '../../contexts/AuthContext';
import { ProtectedRoute } from '../auth/ProtectedRoute';
import { readSavedPage } from '../../services/vehicleFavorites';
import { comparisonFor, groupFamilies, priceEvidence, readComparisons, readMembers } from './favoriteMarketData';
import MapFavorites from './MapFavorites';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
vi.mock('../../services/vehicleFavorites', async importOriginal => ({
  ...await importOriginal<typeof import('../../services/vehicleFavorites')>(), readSavedPage: vi.fn(), readFavoriteIds: vi.fn(async () => []),
}));
vi.mock('./favoriteMarketData', async importOriginal => ({
  ...await importOriginal<typeof import('./favoriteMarketData')>(), readMembers: vi.fn(), readComparisons: vi.fn(),
}));

const id = (i: number) => '00000000-0000-4000-8000-' + String(i).padStart(12, '0');
const member = (i: number, family = i, brand = 'Ford') => ({
  vehicle_id: id(i), brand, family_id: id(family), family: 'Series ' + family,
});
const quote = (key: string) => ({
  family_key: key, family: 'Series ' + Number(key.slice(-4)),
  sold_12m: 40, raw_sold_12m: 45, sold_prior_12m: 32, raw_sold_prior_12m: 35,
  coverage_changed: false, not_settled: false, as_of: '2026-12-11T00:01:00Z',
});
const page = (ids: number[], next = false) => ({
  rows: ids.map(n => ({
    id: 'save-' + n, vehicle_id: id(n), notes: 'private note',
    vehicles: { id: id(n), make: 'Ford', year: null, model: 'Same title', primary_image_url: null, city: null, state: null },
  })),
  count: ids.length + (next ? 1 : 0), next: next ? { id: id(25), clock: null } : null,
});

it('counts distinct visible vehicles by exact make and UUID and excludes duplicate, unkeyed and outside rows', () => {
  const result = groupFamilies([1, 1, 2, 3, 4, 5, 6].map(id), [
    member(1), member(2, 1), member(3, 1, 'Mercury'), member(4), member(4, 1),
    { ...member(5), family_id: 'other' }, member(7),
  ]);
  expect(result.matched).toBe(3);
  expect(result.batches.flat().map(f => [f.brand, f.saved])).toEqual([['Ford', 2], ['Mercury', 1]]);
});

it('retains the qualified sample, clock and web market gates, rejecting incomplete or ambiguous quotes', () => {
  const q = quote(id(1));
  const read = (delta: Partial<typeof q>) => comparisonFor([{ ...q, ...delta }], q.family_key);
  expect(read({})).toMatchObject({ ...q, label: '▲25%' });
  expect(read({ sold_12m: 19 })?.label).toBe('too few sales');
  expect(read({ coverage_changed: true })?.label).toBe('coverage changed');
  expect(read({ not_settled: true })?.label).toBe('Results still arriving');
  expect(read({ sold_12m: 0, sold_prior_12m: 0 })?.label).toBe('No comparable sales');
  for (const bad of [{ sold_12m: 46 }, { sold_prior_12m: -1 }, { raw_sold_prior_12m: 31 },
    { as_of: '' }, { family_key: 'other' }, { coverage_changed: undefined }]) expect(read(bad)).toBeNull();
  expect(comparisonFor([q, q], q.family_key)).toBeNull();
});

Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
let root: ReturnType<typeof createRoot>;
let client: QueryClient;
beforeEach(() => {
  vi.resetAllMocks();
  root = createRoot(document.body.appendChild(document.createElement('div')));
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  vi.mocked(readSavedPage).mockResolvedValue(page([1, 2, 3]));
  vi.mocked(readMembers).mockResolvedValue([member(1), member(2, 1)]);
  vi.mocked(readComparisons).mockImplementation(async (_, keys) => keys.map(quote));
});
afterEach(async () => {
  await act(async () => root.unmount());
  client.clear();
  document.body.replaceChildren();
});

const button = (text: string) => Array.from(document.querySelectorAll('button')).find(b => b.textContent?.trim() === text);
const panel = () => document.querySelector('.fm-panel');
async function until(check: () => boolean) {
  await vi.waitFor(async () => {
    await act(async () => { await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(check()).toBe(true);
  }, { interval: 10 });
}
async function render(user = 'A', path = '/map?view=favorites') {
  await act(async () => root.render(
    <MemoryRouter initialEntries={[path]}>
      <QueryClientProvider client={client}>
        <AuthContext.Provider value={{ user: { id: user }, session: null, loading: false }}>
          <ProtectedRoute><MapFavorites /></ProtectedRoute>
        </AuthContext.Provider>
      </QueryClientProvider>
    </MemoryRouter>,
  ));
  await until(() => !document.body.textContent?.includes('Loading saved vehicles'));
}
async function click(label = 'Compare family markets') {
  await act(async () => button(label)!.click());
}

it('waits for a tap, groups two saves once, discloses missing matches and links only the public sales and listings scopes', async () => {
  await render();
  expect(readSavedPage).toHaveBeenCalledWith('A', 'favorites', null, expect.any(AbortSignal));
  expect(readMembers).not.toHaveBeenCalled();
  await click();
  await until(() => !!panel()?.querySelector('time'));
  expect(readMembers).toHaveBeenCalledWith([id(1), id(2), id(3)], expect.any(AbortSignal));
  expect(readComparisons).toHaveBeenCalledExactlyOnceWith('Ford', [id(1)], expect.any(AbortSignal));
  const row = panel()!.querySelector('a')!;
  expect(row.getAttribute('href')).toBe('/?tab=market&make=Ford&family=' + id(1) + '&family_name=Series+1&family_view=sales');
  const arrivals = panel()!.querySelector('a[aria-label="Classifieds for Ford Series 1"]')!;
  expect(arrivals.getAttribute('href')).toBe('/?tab=market&collection=listings&make=Ford&family=' + id(1) + '&family_name=Series+1&window=72');
  for (const label of ['2 saved', '32 of 35', '40 of 45', 'Dec 11, 2026', '1 without a confirmed family match']) {
    expect(panel()?.textContent).toContain(label);
  }
  expect(panel()?.textContent).not.toContain('private note');
});

it('never offers comparison for saved discoveries', async () => {
  await render('A', '/map?view=favorites&pool=discoveries');
  expect(readSavedPage).toHaveBeenCalledWith('A', 'discoveries', null, expect.any(AbortSignal));
  expect(button('Compare family markets')).toBeUndefined();
  expect(readMembers).not.toHaveBeenCalled();
});

it('keeps an empty favorites page free of any comparison reads', async () => {
  vi.mocked(readSavedPage).mockResolvedValue(page([]));
  await render();
  expect(button('Compare family markets')).toBeUndefined();
  expect(readMembers).not.toHaveBeenCalled();
});

it('shows lookup failure separately from an unmatched page and retries on request', async () => {
  vi.mocked(readMembers).mockRejectedValueOnce(new Error('offline')).mockResolvedValue([]);
  await render();
  await click();
  await until(() => !!button('Retry lookup'));
  expect(panel()?.textContent).not.toContain('without a confirmed');
  expect(panel()?.textContent).not.toContain('0 matched');
  await click('Retry lookup');
  await until(() => !!panel()?.textContent?.includes('3 without a confirmed'));
  expect(readComparisons).not.toHaveBeenCalled();
});

it('limits makes and pages, retains usable comparisons, and includes a later save in the same family', async () => {
  vi.mocked(readSavedPage).mockResolvedValueOnce(page(Array.from({ length: 24 }, (_, i) => i + 1), true))
    .mockResolvedValue(page([25]));
  vi.mocked(readMembers).mockResolvedValueOnce(['A', 'B', 'C', 'D'].map((m, i) => member(i + 1, i + 1, m)))
    .mockResolvedValue([member(25, 1, 'A')]);
  vi.mocked(readComparisons).mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce([]);
  await render();
  await click();
  await until(() => !!panel()?.querySelector('time'));
  expect(readComparisons).toHaveBeenCalledTimes(3);
  expect(panel()?.textContent).toContain('24 of 25 favorites checked · 4 matched');
  expect(vi.mocked(readMembers).mock.calls[0][0]).toHaveLength(24);
  expect(panel()?.textContent).toContain('Comparison unavailable');
  await click('Retry');
  await until(() => !button('Retry'));
  await click('Show more markets');
  await until(() => panel()?.querySelectorAll('time').length === 3);
  await click('Compare more favorites');
  await until(() => !!panel()?.textContent?.includes('2 saved'));
  expect(panel()?.textContent).toContain('5 matched · 4 families');
  expect(vi.mocked(readMembers).mock.calls.map(([ids]) => ids.length)).toEqual([24, 1]);
  expect(readComparisons).toHaveBeenCalledTimes(5);
});

it('aborts in-flight results on account change and requires a new tap for the next viewer', async () => {
  let complete!: (rows: ReturnType<typeof quote>[]) => void;
  vi.mocked(readComparisons).mockImplementationOnce(() => new Promise(resolve => { complete = resolve; }));
  await render();
  await click();
  await until(() => !!complete);
  const signal = vi.mocked(readComparisons).mock.calls[0][2];
  await render('B');
  expect(signal.aborted).toBe(true);
  await act(async () => complete([quote(id(1))]));
  expect(panel()).toBeNull();
  expect(readMembers).toHaveBeenCalledTimes(1);
  expect(document.body.textContent).not.toContain('Series 1');
});

const family = { brand: 'Ford', id: id(1) };
const fit = {
  brand: family.brand, family_key: family.id, fitted_at: '2026-12-11T00:01:00Z', stale: false,
  as_of: '2026-12-12T00:00:00Z', counts: { n_prior12: 56, n_last12: 78, n_total: 230 },
  floor: { sales_each_year: 30, sales_total: 150, flat_within: 0.05 },
  change: { n_prior12: 55, n_last12: 75, change_12m: 0.23, lo: 0.08, hi: 0.41, verdict: 'up' },
};

it('uses the exact fit sample and UTC fit date, withholding unsupported or stale directions', () => {
  const change = (delta: Partial<typeof fit.change>) =>
    priceEvidence({ ...fit, change: { ...fit.change, ...delta } }, family);
  expect(change({})).toMatchObject({ answer: '+23.0%', range: '95% interval +8.0% to +41.0%',
    date: 'Dec 11, 2026', prior: 55, latest: 75 });
  expect(change({ verdict: 'too few to tell', lo: -0.02 })).toMatchObject({
    answer: 'Direction unclear', range: '95% interval -2.0% to +41.0%',
  });
  expect(change({ verdict: 'flat', lo: -0.03, change_12m: 0, hi: 0.02 })?.answer).toBe('Roughly flat');
  expect(change({ verdict: 'down', lo: -0.4, change_12m: -0.2, hi: -0.02 })?.answer).toBe('-20.0%');
  expect(change({ n_prior12: 29 })?.answer).toContain('Too few sales');
  expect(change({ n_last12: undefined })).toBeNull();
  expect(change({ lo: -0.02 })).toBeNull();
  expect(change({ hi: 0.1 })?.range).toBeNull();
  expect(priceEvidence({ ...fit, stale: true }, family)).toMatchObject({ answer: expect.stringMatching(/overdue/), range: null });
  for (const delta of [{ fitted_at: 'bad' }, { stale: undefined }]) {
    expect(priceEvidence({ ...fit, ...delta }, family)?.answer).toContain('freshness unknown');
  }
  expect(priceEvidence(fit, { ...family, brand: 'Other' })).toBeNull();
  expect(priceEvidence(fit, { ...family, id: id(2) })).toBeNull();
});

it('distinguishes an unfitted family above the floor from too few recorded sales', () => {
  const raw = { ...fit, change: null, fitted_at: null };
  expect(priceEvidence(raw, family)).toMatchObject({
    fitted: false, date: 'Dec 12, 2026', answer: 'No fitted estimate yet', prior: 56, latest: 78,
  });
  expect(priceEvidence({ ...raw, counts: { ...fit.counts, n_total: 149 } }, family)?.answer).toContain('150 since 2016');
});

it('reads one selected fit only, preserves the sales link on failure and retries explicitly', async () => {
  rpc.mockReturnValueOnce({ abortSignal: async () => ({ error: {} }) })
    .mockReturnValueOnce({ abortSignal: async () => ({ data: fit }) });
  await render();
  await click();
  await until(() => !!button('Adjusted price'));
  expect(rpc).not.toHaveBeenCalled();
  await click('Adjusted price');
  await until(() => !!button('Retry estimate'));
  expect(rpc).toHaveBeenCalledExactlyOnceWith('family_price_index_read', { p_brand: 'Ford', p_family_key: id(1) });
  expect(panel()!.querySelector('a')!.href).toContain('family=' + id(1));
  await click('Retry estimate');
  await until(() => !!panel()?.textContent?.includes('+23.0%'));
  expect(panel()?.textContent).toContain('55 sales in the prior 365 days');
  expect(panel()?.textContent).toContain('32 of 35');
  await click('Adjusted price');
  expect(panel()?.querySelector('.fm-price')).toBeNull();
  expect(rpc).toHaveBeenCalledTimes(2);
});

it('cancels the previous family and discards late prices across accounts', async () => {
  const signals: AbortSignal[] = [];
  let finish!: (value: unknown) => void;
  const late = new Promise(resolve => { finish = resolve; });
  rpc.mockReturnValue({ abortSignal: (signal: AbortSignal) => { signals.push(signal); return late; } });
  vi.mocked(readMembers).mockResolvedValue([member(1), member(2)]);
  await render();
  await click();
  await until(() => panel()?.querySelectorAll('.fm-drill button').length === 2);
  await click('Adjusted price');
  await act(async () => panel()!.querySelectorAll<HTMLButtonElement>('.fm-drill button')[1].click());
  expect(signals[0].aborted).toBe(true);
  expect(panel()?.querySelectorAll('.fm-price')).toHaveLength(1);
  await render('B');
  expect(signals[1].aborted).toBe(true);
  await act(async () => finish({ data: fit }));
  expect(panel()).toBeNull();
  expect(rpc).toHaveBeenCalledTimes(2);
});
