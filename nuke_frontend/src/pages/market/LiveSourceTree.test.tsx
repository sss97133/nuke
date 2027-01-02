// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
vi.mock('./SourcesBoard', () => ({ default: (p: { liveBySource?: Record<string, number> | null }) => <div data-testid="table">{JSON.stringify(p.liveBySource ?? null)}</div> }));

import SourcesSection from './SourcesSection';
import SourcesLine from './SourcesLine';
import { clearLiveTree, liveCounts, parseLiveListings, parseLiveTree, priceWords, whenWords } from './liveSourceTree';

const SOURCE = { logo_url: null, business_type: null, bidding: 0, upcoming: 0, undated: 0, preferred: 0, new_24h: 0, last_landed: '2027-01-01T20:00:00Z', late: false };
const TREE = {
  as_of: '2027-01-01T22:00:00Z', folded_at: '2027-01-01T21:57:00Z', live: 130, preferred: 12, sources: 3, quiet: 1,
  groups: [
    { species: 'classifieds', label: 'Classifieds', live: 100, preferred: 10, quiet: [], elsewhere: [],
      sources: [{ ...SOURCE, slug: 'example-ads', name: 'Example Ads', live: 100, preferred: 10, new_24h: 7 }] },
    { species: 'block_house', label: 'Block houses', live: 30, preferred: 2, quiet: [], elsewhere: [],
      sources: [{ ...SOURCE, slug: 'example-block', name: 'Example Block', live: 30, upcoming: 30, undated: 30, preferred: 2, late: true }] },
    { species: 'dealer', label: 'Dealers', live: 0, preferred: 0, sources: [], elsewhere: [{ slug: 'dealer-two', name: 'Dealer Two', lots: 4 }],
      quiet: [{ slug: 'dealer-one', name: 'Dealer One', last_landed: '2026-10-17T00:00:00Z' }] },
    { species: 'a_new_kind', label: 'A new kind', live: 0, preferred: 0, sources: [], quiet: [], elsewhere: [] },
  ],
};
const row = (id: string, more = {}) => ({ event_id: id, vehicle_id: `v-${id}`, year: 1972, make: 'Chevrolet', model: 'K10', kind: 'ask', price: 21500, currency: 'USD',
  preferred: true, listed_at: null, ends_at: null, seen_at: '2027-01-01T12:00:00Z', place: 'Boise, ID', image_url: 'https://img.test/a.jpg', listing_url: 'https://ads.test/1', ...more });
const LISTINGS = { as_of: TREE.as_of, page: 1, page_size: 12, total: 13, makes: [{ make: 'Chevrolet', n: 9, preferred: 8 }, { make: 'Ford', n: 4, preferred: 2 }], rows: [row('1')] };

let root: Root, container: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  clearLiveTree();
  fixture.rpc.mockReset();
  fixture.rpc.mockImplementation(async (name: string, args?: { p_page?: number }) => (name === 'live_source_tree' ? { data: TREE, error: null }
    : { data: args?.p_page === 2 ? { ...LISTINGS, page: 2, rows: [row('1'), row('2', { model: 'C10' })] } : LISTINGS, error: null }));
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

const render = (at = '/') => act(async () => root.render(<MemoryRouter initialEntries={[at]}><Routes>
  <Route path="/" element={<SourcesSection />} /><Route path="/sources/:source" element={<SourcesSection />} /></Routes></MemoryRouter>));
const button = (text: string) => [...container.querySelectorAll('button')].find((b) => b.textContent?.includes(text))!;
const press = (text: string) => act(async () => button(text).click());

it('shows every live source under its kind, and a kind added later by the registry label', async () => {
  await render();
  const text = container.textContent!;
  expect(text).toContain('130 listings open at 3 sources');
  for (const s of ['Classifieds', 'Example Ads', '100 for sale', '7 new in 24 h', 'Auction houses', 'Example Block', '30 coming up', 'sale day not recorded',
    'nothing new since Jan 1', 'Dealers', 'A new kind']) expect(text).toContain(s);
});

it('opens a source into its makes and its listings, and reads on without repeating a car', async () => {
  await render();
  await press('Example Ads');
  expect(fixture.rpc).toHaveBeenLastCalledWith('live_source_listings_read', { p_source: 'example-ads', p_make: null, p_sort: 'preferred', p_page: 1 });
  expect(container.querySelector('.live-tree__car')?.getAttribute('href')).toBe('/vehicle/v-1');
  expect(container.querySelector('.live-tree__out')?.getAttribute('href')).toBe('https://ads.test/1');
  await press('More listings');
  expect(container.querySelectorAll('.live-tree__listing')).toHaveLength(2);
  await press('Ford 4');
  expect(fixture.rpc).toHaveBeenLastCalledWith('live_source_listings_read', { p_source: 'example-ads', p_make: 'Ford', p_sort: 'preferred', p_page: 1 });
});

it('keeps a quiet source findable with the day it last listed', async () => {
  await render();
  await press('Dealers');
  expect(container.textContent).toContain('Dealer Two');
  expect(container.textContent).not.toContain('Dealer One');
  await press('quiet source');
  expect(container.textContent).toMatch(/Dealer One.*last listing Oct 1[67], 2026/);
});

it('keeps the table one press away with the tree’s own counts, and for a link to one source', async () => {
  await render();
  await press('Everything held');
  expect(JSON.parse(container.querySelector('[data-testid="table"]')!.textContent!)).toEqual({ exampleads: 100, exampleblock: 30, dealerone: 0, dealertwo: 4 });
  await act(async () => root.unmount()); root = createRoot(container);
  await render('/sources/example-ads');
  expect(container.querySelector('[data-testid="table"]')).not.toBeNull();
});

it('falls back to the table when the tree cannot be read, and the top line stays off', async () => {
  fixture.rpc.mockResolvedValue({ data: null, error: { message: 'no such function' } });
  await render();
  expect(container.querySelector('[data-testid="table"]')?.textContent).toBe('null');
  await act(async () => root.render(<SourcesLine />));
  expect(container.textContent).toBe('');
});

it('says what it does not know', () => {
  expect(parseLiveTree({})).toBeNull();
  expect(parseLiveTree({ as_of: 'x', groups: [{ species: 'dealer' }] })?.groups[0].sources).toEqual([]);
  expect(liveCounts(parseLiveTree(TREE)!)['dealerone']).toBe(0);
  const [lot, ad] = parseLiveListings({ rows: [row('1', { kind: 'upcoming', price: null, seen_at: null }), row('2', { image_url: 'javascript:x' })] })!.rows;
  expect([priceWords(lot), whenWords(lot)]).toEqual(['No price yet', 'Sale day not recorded']);
  expect(ad.imageUrl).toBeNull();
  expect(priceWords(ad)).toBe('Asking $21,500');
});
