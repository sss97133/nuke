// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { AuthContext } from '../../contexts/AuthContext';
import { ProtectedRoute } from '../auth/ProtectedRoute';
import { readSavedPage } from '../../services/vehicleFavorites';
import { comparisonFor, groupFamilies, readComparisons, readMembers } from './favoriteMarketData';
import MapFavorites from './MapFavorites';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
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

it('waits for a tap, groups two saves once, discloses missing matches and links only the public sales scope', async () => {
  await render();
  expect(readSavedPage).toHaveBeenCalledWith('A', 'favorites', null, expect.any(AbortSignal));
  expect(readMembers).not.toHaveBeenCalled();
  await click();
  await until(() => !!panel()?.querySelector('time'));
  expect(readMembers).toHaveBeenCalledWith([id(1), id(2), id(3)], expect.any(AbortSignal));
  expect(readComparisons).toHaveBeenCalledExactlyOnceWith('Ford', [id(1)], expect.any(AbortSignal));
  const row = panel()!.querySelector('a')!;
  expect(row.getAttribute('href')).toBe('/?tab=market&make=Ford&family=' + id(1) + '&family_name=Series+1&family_view=sales');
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
