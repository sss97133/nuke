// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { BrowserRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
const fixture = vi.hoisted(() => ({ query: {} as any, source: vi.fn(), more: vi.fn(), board: vi.fn(), poll: vi.fn(), refresh: vi.fn(), boardQuery: {} as any, photos: vi.fn(), retryPhotos: null as (() => void) | null, photoMap: new Map() as Map<string, any[]>, admin: false, analyze: vi.fn() }));
vi.mock('./useCapturedListings', async original => ({ ...await original<typeof import('./useCapturedListings')>(), useCapturedListings: (source: string, enabled = true) => { if (enabled) fixture.source(source); return fixture.query; } }));
vi.mock('./useAskBoard', async original => ({ ...await original<typeof import('./useAskBoard')>(), readAskBoard: fixture.poll, useAskBoard: (q: any, enabled = true) => { fixture.board(q, enabled); return fixture.boardQuery; } }));
vi.mock('./useListingPhotos', async original => ({ ...await original<typeof import('./useListingPhotos')>(), useListingPhotos: (pages: string[][]) => { fixture.photos(pages); return { photos: fixture.photoMap, retry: fixture.retryPhotos }; } }));
vi.mock('../../hooks/useAdminAccess', () => ({ useAdminAccess: () => ({ isAdmin: fixture.admin, loading: false, refresh: () => {} }) }));
vi.mock('./analyzeListing', async original => ({ ...await original<typeof import('./analyzeListing')>(), requestListingRead: fixture.analyze }));
vi.mock('./MarketPulse', () => ({ default: ({ collection }: any) => <section>Existing BaT bid board{collection}</section> }));
vi.mock('./AuctionCalendar', () => ({ default: ({ collection }: any) => <section>Calendar fixture{collection}</section> }));
vi.mock('./PrivateCaptureHistory', () => ({ default: () => null }));
vi.mock('../../components/PrefetchLink', () => ({ PrefetchLink: ({ to, children, ...props }: any) => <a href={to} {...props}>{children}</a> }));
import MarketInventory from './MarketInventory';
let container: HTMLDivElement, root: ReturnType<typeof createRoot>;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container);
  fixture.source.mockClear(); fixture.more.mockClear(); fixture.board.mockClear(); fixture.photos.mockClear(); fixture.analyze.mockReset(); fixture.admin = false;
  fixture.retryPhotos = null;
  fixture.poll.mockReset(); fixture.refresh.mockReset();
  fixture.photoMap = new Map([['v1', [
    { vehicle_id: 'v1', image_url: 'https://images.craigslist.org/00b_fixtureB_600x450.jpg' },
    { vehicle_id: 'v1', image_url: 'https://images.craigslist.org/00a_fixtureA_600x450.jpg' },
    { vehicle_id: 'v1', image_url: 'https://images.craigslist.org/00b_fixtureB_600x450.jpg' },
  ]]]);
  fixture.boardQuery = { data: { pages: [{ as_of: '2026-10-13T23:30:00Z', since: '2026-10-12T23:30:00Z', window_hours: 24, band_min_taste: 60, matching: 3,
    population: { asks: 374, priced: 368, with_point: 3, in_band: 67, by_source: { craigslist: 374 }, by_tier: { under_5k: 120, '5k_15k': 140, '15k_40k': 80, '40k_100k': 25, '100k_plus': 3, unpriced: 6 } },
    rows: [
      { event_id: 'e1', vehicle_id: 'v1', source: 'craigslist', url: 'https://www.craigslist.org/view/d/fixture-blazer/SyntheticShareToken0001', asking_price: 18800, tier: '15k_40k',
        first_seen_at: '2026-10-13T22:00:00Z', posted_at: '2026-10-13T16:03:45Z', year: 1984, make: 'Chevrolet', model: 'Blazer', drivetrain: '4WD', body_style: 'SUV', mileage: 88000,
        image: null, city: 'Phoenix', region: 'AZ', lat: 33.45, lng: -112.07, distance_mi: 256, taste: 96, in_band: true },
      { event_id: 'e2', vehicle_id: 'v2', source: 'craigslist', url: null, asking_price: null, tier: null, first_seen_at: '2026-10-13T21:00:00Z', posted_at: null,
        year: 1979, make: 'Ford', model: 'F-250', drivetrain: null, body_style: null, mileage: null, image: null, city: null, region: null, lat: null, lng: null, distance_mi: null, taste: 20, in_band: false },
    ] }] }, hasNextPage: true, fetchNextPage: fixture.more, refetch: fixture.refresh, isPending: false, isError: false };
  fixture.query = { data: { pages: [{ items: [{ id: 'listing', vehicle_id: null, vehicle: null, source_platform: 'craigslist', source_listing_id: '7000000000', source_url: 'https://www.craigslist.org/view/d/fixture-listing/SyntheticShareToken0000', current_price: 0, event_status: 'active', created_at: '2026-10-13T02:31:04Z', updated_at: '2026-10-13T02:32:00Z' }] }] }, hasNextPage: true, fetchNextPage: fixture.more };
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); vi.useRealTimers(); vi.restoreAllMocks(); });
async function render(query = 'collection=listings&source=craigslist') { window.history.replaceState({}, '', '/?' + query); await act(async () => root.render(<BrowserRouter><MarketInventory /></BrowserRouter>)); }
it('opens the existing explorer at Market and keeps unresolved source presentations one explicit collection away', async () => {
  await render('tab=market');
  expect(container.textContent).toContain('Existing BaT bid board');
  expect(fixture.source).not.toHaveBeenCalled();
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Classifieds')!.click());
  expect(new URLSearchParams(window.location.search).get('tab')).toBe('market');
  expect(new URLSearchParams(window.location.search).get('collection')).toBe('listings');
  expect(container.querySelector('h1')?.textContent).toBe('Classifieds');
  expect(fixture.source).not.toHaveBeenCalled();
  await act(async () => root.unmount()); root = createRoot(container);
  await render('tab=market&collection=listings&source=craigslist');
  expect(container.textContent).toContain('Vehicle unresolved'); expect(container.textContent).toContain('7000000000');
  expect(container.querySelector('tbody tr td:nth-child(2)')?.textContent).toBe('0');
  expect(container.textContent).toContain('Availability and source-wide coverage are unverified');
  expect(container.textContent).toContain('Source observation time unrecorded');
  expect(container.querySelector('a')?.getAttribute('href')).toContain('craigslist.org/view/d/');
  expect(container.querySelector('a[href^="/vehicle/"]')).toBeNull();
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Load more listings')!.click());
  expect(fixture.more).toHaveBeenCalledOnce();
});
it('keeps retained auction and classified amounts neutral when their reader supplies no currency or price basis', async () => {
  const original = fixture.query.data.pages[0].items[0];
  fixture.query.data.pages[0].items = [
    { ...original, id: 'auction', source_platform: 'bat', source_url: 'https://bringatrailer.com/listing/1963-chevrolet-corvette/', current_price: 125000, event_status: 'sold' },
    { ...original, id: 'classified', current_price: 18800 },
    { ...original, id: 'unknown', source_platform: 'mecum', current_price: null, event_status: 'unknown' },
  ];
  await render('collection=listings&source=');
  const amounts = [...container.querySelectorAll('tbody tr td:nth-child(2)')].map(cell => cell.textContent);
  expect(amounts).toEqual(['125,000', '18,800', 'Unrecorded']);
  expect(container.textContent).toContain('Recorded amount');
  expect(container.textContent).toContain('amount type and currency are unrecorded here');
  expect(container.textContent).toContain('Recorded sold');
  expect(container.querySelector('table')?.textContent).not.toMatch(/\$|asking|sale price|high bid/);
  expect(container.textContent).not.toContain('US classifieds, in dollars');
});
it('keeps source filtering and Market navigation in the URL and retains existing auction deep links', async () => {
  await render('tab=market&source=craigslist'); expect(fixture.source).toHaveBeenLastCalledWith('craigslist');
  await act(async () => { const select = container.querySelector('select')!; select.value = 'ksl'; select.dispatchEvent(new Event('change', { bubbles: true })); });
  expect(new URLSearchParams(window.location.search).get('source')).toBe('ksl');
  expect(new URLSearchParams(window.location.search).get('tab')).toBe('market');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'BaT live auctions')!.click());
  expect(container.textContent).toContain('Existing BaT bid board');
});
it('opens the auction calendar as a third collection and clears a chosen sale when leaving it', async () => {
  await render('tab=market');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Calendar')!.click());
  expect(new URLSearchParams(window.location.search).get('collection')).toBe('calendar');
  expect(container.textContent).toContain('Calendar fixture');
  expect([...container.querySelectorAll('button')].map(b => b.textContent)).toEqual(expect.arrayContaining(['BaT live auctions', 'Classifieds']));
  await act(async () => root.unmount()); root = createRoot(container);
  await render('tab=market&collection=calendar&sale=mecum:fixture-2027');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'BaT live auctions')!.click());
  expect(new URLSearchParams(window.location.search).get('sale')).toBeNull();
  expect(container.textContent).toContain('Existing BaT bid board');
});
it('carries no lens from one collection into another: only the page params, vehicle scope, and the new collection survive a switch', async () => {
  const kept = () => [...new URLSearchParams(window.location.search).keys()].sort();
  await render('tab=market&force_treemap=1&collection=listings&source=ksl&near=1&sort=newest&radius=250');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'BaT live auctions')!.click());
  expect(kept()).toEqual(['collection', 'force_treemap', 'tab']);
  expect(new URLSearchParams(window.location.search).get('collection')).toBe('auctions');
  expect(container.textContent).toContain('Existing BaT bid board');
  await act(async () => root.unmount()); root = createRoot(container);
  await render('tab=market&collection=auctions&make=Ford&family=8a8271f8-d299-4b55-837a-35ca919f8937&family_name=Mustang&era=1964-1973&live=1&bidRange=under10k&lot=retained-lot&sort=ending');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Calendar')!.click());
  expect(kept()).toEqual(['collection', 'era', 'family', 'family_name', 'make', 'tab']);
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Classifieds')!.click());
  expect(kept()).toEqual(['collection', 'era', 'family', 'family_name', 'make', 'tab']);
  expect(new URLSearchParams(window.location.search).get('collection')).toBe('listings');
  expect(container.textContent).toContain('Ford · Mustang · 1964–1973');
});
it('shows the retained source observation separately from admission and update clocks', async () => {
  const row = fixture.query.data.pages[0].items[0];
  row.source_observed_at = '2026-10-12T01:02:03Z';
  await render();
  expect(container.textContent).toContain(`Source observation time ${new Date(row.source_observed_at).toLocaleString()}`);
  expect(container.textContent).toContain(`Retained ${new Date(row.created_at).toLocaleString()}`);
  expect(container.textContent).toContain(`Record updated ${new Date(row.updated_at).toLocaleString()}`);
  expect(container.textContent).not.toContain('Source observation time unrecorded');
});
it('opens the unchanged auction board for a legacy lot deep link', async () => {
  await render('tab=market&lot=retained-lot'); expect(container.textContent).toContain('Existing BaT bid board');
  expect(container.querySelector('section[aria-label="Captured listings"]')).toBeNull();
});
it.each(['make=FORD&board=1', 'live=1&sort=ending&bidRange=under10k', 'day=2026-10-01&salesScope=all&days=7&benchmark=all', 'inspect=sources&series=fixture'])('preserves existing auction lens links: %s', async query => {
  await render(query); expect(container.textContent).toContain('Existing BaT bid board');
});
it('honors an explicit listings selection while retaining the old auction lens context', async () => {
  await render('collection=listings&make=FORD&board=1');
  expect(container.querySelector('section[aria-label="Classified arrivals"]')).not.toBeNull();
  expect(new URLSearchParams(window.location.search).get('make')).toBe('FORD');
});
it('links eligible vehicles with their exact recorded identity and shared nameplate', async () => {
  const row = fixture.query.data.pages[0].items[0]; row.vehicle_id = 'eligible';
  row.vehicle = { id: 'eligible', year: 1963, make: 'Chevrolet', model: 'Corvette', primary_image_url: 'https://example.com/vehicle.jpg' };
  await render();
  const link = container.querySelector('a[href="/vehicle/eligible"]');
  expect(link?.getAttribute('aria-label')).toBe('1963 Chevrolet Corvette');
  expect(link?.querySelector('.sr-only')?.textContent).toBe('1963 Chevrolet Corvette');
  const visibleIdentity = link!.cloneNode(true) as HTMLElement;
  visibleIdentity.querySelectorAll('.sr-only').forEach(node => node.remove());
  expect(visibleIdentity.textContent?.match(/1963/g)).toHaveLength(1);
  const image = container.querySelector('img'); expect(image?.getAttribute('alt')).toBe('Vehicle record image');
  expect(image?.getAttribute('width')).toBe('80'); expect(image?.getAttribute('height')).toBe('60');
});

// ---- the arrivals board ---------------------------------------------------------------------------------------------

const button = (text: string) => [...container.querySelectorAll('button')].find(b => b.textContent?.startsWith(text))!;
const lastQuery = () => fixture.board.mock.calls.at(-1)![0];

it('opens classifieds: a refresh control instead of a clock, filters folded away, rows with source and age', async () => {
  await render('collection=listings');
  expect(container.querySelector('h1')?.textContent).toBe('Classifieds');
  expect(container.textContent).not.toContain('asks first seen');
  expect(button('↻')).toBeTruthy();
  expect(container.querySelector('details.market-filters')?.hasAttribute('open')).toBe(false);
  expect(button('$5K–15K').textContent).toBe('$5K–15K · 140');
  expect(container.textContent).toContain('368 of 374 priced (6 without a price) · 3 with a recorded place · 67 in the band (taste 60+) · Craigslist 374');
  expect(container.textContent).toContain('Phoenix, AZ'); expect(container.textContent).toContain('256 mi away');
  expect(container.textContent).toContain('88,000 mi'); expect(container.textContent).not.toContain('4WD · SUV');
  expect(container.textContent).not.toContain('original listing'); expect(container.textContent).not.toMatch(/taste 96/);
  // The visible name identifies the source, so its adjacent icon is decorative.
  expect(container.querySelector('.market-ask__mark')?.getAttribute('alt')).toBe('');
  expect(container.querySelector('.market-ask__seen')?.textContent).toMatch(/^Craigslist · Posted (just now|\d+ (min|h|d)( \d+ min)? ago)( · first seen .+)?$/);
  expect(container.querySelectorAll('.market-ask__seen')[1]?.textContent).toContain('First seen');
  expect(container.querySelector('.market-ask__summary')?.textContent).toContain('$18,800');
  expect(container.querySelector('.market-asks')?.textContent).not.toContain('asking');
  expect(container.textContent).toContain('Unpriced'); expect(container.textContent).not.toContain('Place unrecorded');
  expect(container.querySelector('a[href="/vehicle/v1"]')).not.toBeNull();
  expect(lastQuery()).toEqual({ privateEbay: false, hours: 24, tier: null, band: false, sort: 'newest', point: null, radius: null });
  await act(async () => button('Load more').click());
  expect(fixture.more).toHaveBeenCalledOnce();
});

it('a card carries every photo the capture landed: the board image first, one read per page, the count in the corner', async () => {
  fixture.boardQuery.data.pages[0].rows[0].image = 'https://images.craigslist.org/00a_fixtureA_600x450.jpg';
  await render('collection=listings');
  expect(fixture.photos).toHaveBeenLastCalledWith([['v1', 'v2']]);
  const [first, second] = [...container.querySelectorAll('.market-ask')];
  expect([...first.querySelectorAll('.market-ask__strip img')].map(img => img.getAttribute('src')))
    .toEqual(['https://images.craigslist.org/00a_fixtureA_600x450.jpg', 'https://images.craigslist.org/00b_fixtureB_600x450.jpg']);
  expect(first.querySelector('.market-ask__count')?.textContent).toBe('1 / 2');
  expect(first.querySelector<HTMLButtonElement>('button[aria-label="Previous photo"]')?.disabled).toBe(true);
  expect(first.querySelector<HTMLButtonElement>('button[aria-label="Next photo"]')?.disabled).toBe(false);
  expect(first.querySelector('a[href="/vehicle/v1"] .market-ask__strip')).not.toBeNull();
  // No photo at all: the blank frame, no count, no arrows.
  expect(second.querySelector('.market-ask__blank')).not.toBeNull();
  expect(second.querySelector('.market-ask__count')).toBeNull();
  expect(second.querySelector('button[aria-label="Next photo"]')).toBeNull();
});

it('a photo list keeps web addresses only, once each, the lead first', async () => {
  const { photoList } = await import('./useListingPhotos');
  const rows = ['https://a.example/2.jpg', 'https://a.example/1.jpg', 'javascript:alert(1)',
    'https://user:pw@a.example/3.jpg', null, 'storage/relative.jpg']
    .map(image_url => ({ vehicle_id: 'v', image_url, source_url: null }));
  expect(photoList('https://a.example/1.jpg', rows, null).map(frame => frame.src))
    .toEqual(['https://a.example/1.jpg', 'https://a.example/2.jpg']);
  expect(photoList(null, undefined, null)).toEqual([]);
});

it('labels a previous ad even when the current photo fails, including a lone gallery image', async () => {
  const item = fixture.boardQuery.data.pages[0].rows[0];
  const old = 'https://images.craigslist.org/old.jpg';
  const current = 'https://images.craigslist.org/current.jpg';
  fixture.photoMap.set('v1', [
    { vehicle_id: 'v1', image_url: old, source_url: item.url + '-old' },
    { vehicle_id: 'v1', image_url: current, source_url: item.url + '/' },
  ]);
  await render('collection=listings');
  const first = container.querySelector('.market-ask')!;
  const strip = first.querySelector<HTMLDivElement>('.market-ask__strip')!;
  const caption = () => first.querySelector('.market-ask__count')?.textContent;
  expect([...strip.querySelectorAll('img')].map(img => img.src)).toEqual([current, old]);
  expect(caption()).toBe('1 / 2');
  Object.defineProperty(strip, 'clientWidth', { value: 240 });
  await act(async () => { strip.scrollLeft = 240; strip.dispatchEvent(new Event('scroll')); });
  expect(caption()).toBe('Vehicle gallery · 2 / 2');
  await act(async () => { strip.querySelector('img')!.dispatchEvent(new Event('error')); });
  expect(caption()).toBe('Vehicle gallery');
  expect(first.querySelector('button[aria-label="Next photo"]')).toBeNull();
  await act(async () => { strip.querySelector('img')!.dispatchEvent(new Event('error')); });
  expect(caption()).toBeUndefined();
  expect(first.querySelector('.market-ask__blank')).not.toBeNull();
});

it('keeps an unadmitted Marketplace photo blank and the ad available', async () => {
  const [covered, held] = fixture.boardQuery.data.pages[0].rows;
  covered.source = held.source = 'facebook_marketplace';
  covered.image = 'https://img.example/published.jpg';
  held.url = 'https://www.facebook.com/marketplace/item/987654321';
  fixture.photoMap.clear();
  await render('collection=listings');
  const [first, second] = [...container.querySelectorAll('.market-ask')];
  expect(first.querySelector('.market-ask__image img')?.getAttribute('src')).toBe(covered.image);
  expect(second.querySelector('.market-ask__image img')).toBeNull();
  expect(second.querySelector('.market-ask__blank')).not.toBeNull();
  expect(second.querySelector('.market-ask__seen a')?.getAttribute('href')).toBe(held.url);
});

it.each([
  ['classiccars', 'https://classiccars.com/listings/view/2147946/1965-ford-mustang-for-sale'],
  ['GR Auto Gallery', 'https://www.grautogallery.com/vehicles/bw4538/1969-pontiac-gto'],
  ['GR Auto Gallery', 'https://www.grautogallery.com/vehicles/bin1317-s/1973-volkswagen'],
  ['www.gatewayclassiccars.com', 'https://www.gatewayclassiccars.com/vehicles/chi/2589/1989-chrysler-new-yorker'],
  ['gatewayclassiccars', 'https://www.gatewayclassiccars.com/vehicles/tul/974/1965-chevrolet-impala'],
])('keeps the %s source on the exact ad, even when unpriced', async (source, url) => {
  const [, row] = fixture.boardQuery.data.pages[0].rows;
  Object.assign(row, { source, url });
  await render('collection=listings');
  const card = container.querySelectorAll('.market-ask')[1];
  const link = card.querySelector('.market-ask__seen a');
  expect(link?.getAttribute('href')).toBe(url);
  expect(link?.getAttribute('rel')).toBe('noopener noreferrer');
  const name = link?.querySelector('span')?.textContent;
  expect(name).toBeTruthy();
  expect(link?.textContent).toBe(name + ' · ' + link?.getAttribute('aria-label')?.split(' listing, ')[1]);
  expect(card.querySelector('.market-ask__summary')?.getAttribute('href')).toBe('/vehicle/v2');
  expect(card.textContent).toContain('Unpriced');
});

it.each([
  ['classiccars', 'https://classiccars.com/listings/view/2147946/1965-ford?next=1'],
  ['classiccars', 'https://classiccars.com/listings/view/2147946/../login'],
  ['GR Auto Gallery', 'https://www.grautogallery.com/vehicles/help/contact'],
  ['GR Auto Gallery', 'https://classiccars.com/listings/view/2147946/1965-ford'],
  ['www.gatewayclassiccars.com', 'https://www.gatewayclassiccars.com/account/chi/2589/1989-chrysler'],
])('keeps non-listing and conflicting %s destinations as plain text', async (source, url) => {
  Object.assign(fixture.boardQuery.data.pages[0].rows[0], { source, url });
  await render('collection=listings');
  const card = container.querySelector('.market-ask')!;
  expect(card.querySelector('.market-ask__seen a')).toBeNull();
  expect(card.querySelector('.market-ask__summary')?.getAttribute('href')).toBe('/vehicle/v1');
});

it('identifies the board vehicle photo and keeps its listing and record links', async () => {
  const row = fixture.boardQuery.data.pages[0].rows[0];
  row.source = 'facebook_marketplace';
  row.url = 'https://www.facebook.com/marketplace/item/987654321';
  row.vehicle_photo = 'https://img.example/vehicle.jpg';
  fixture.photoMap.clear();
  await render('collection=listings');
  const first = container.querySelector('.market-ask')!;
  const image = first.querySelector('.market-ask__image img')!;
  expect(image.getAttribute('src')).toBe(row.vehicle_photo);
  expect(first.querySelector('.market-ask__count')?.textContent).toBe('Vehicle photo');
  expect(first.querySelector('.market-ask__image')?.getAttribute('href')).toContain(row.vehicle_id);
  expect(first.querySelector('.market-ask__seen a')?.getAttribute('href')).toBe(row.url);
  await act(async () => { image.dispatchEvent(new Event('error')); });
  expect(first.querySelector('.market-ask__blank')).not.toBeNull();
  expect(first.querySelector('.market-ask__count')).toBeNull();
});

it('keeps the board cover and offers a photo retry independent of the listing query', async () => {
  const retry = vi.fn();
  fixture.retryPhotos = retry;
  fixture.photoMap.clear();
  fixture.boardQuery.data.pages[0].rows[0].image = 'https://images.craigslist.org/cover.jpg';
  await render('collection=listings');
  expect(container.querySelector('.market-ask__strip img')?.getAttribute('src')).toBe('https://images.craigslist.org/cover.jpg');
  await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'Retry photos')!.click());
  expect(retry).toHaveBeenCalledOnce();
  expect(fixture.refresh).not.toHaveBeenCalled();
});

it('says where an ask lands: the word, the price line, then the counts it rests on; nothing without a position', async () => {
  fixture.boardQuery.data.pages[0].rows[0].position = {
    family: 'Blazer', family_id: 'f-blazer', share: 40 / 43, basis: 'asked',
    sold: { n: 16, year_from: 1983, year_to: 1985, thin: false, p25: 9000, p50: 12500, p75: 16000, at_or_below: 15, by_source: { bat: 12, mecum: 4 },
      miles: { n: 12, p50: 96000, at_or_below: 4 }, venues: { bat: { n: 12, p50: 13000 }, mecum: { n: 4, p50: null } } },
    asked: { n: 43, year_from: 1983, year_to: 1985, thin: false, p25: 8000, p50: 11000, p75: 15000, at_or_below: 40 },
  };
  await render('collection=listings');
  const [first, second] = [...container.querySelectorAll('.market-ask')];
  const placed = first.querySelector('.market-ask__position')!;
  expect(placed.hasAttribute('open')).toBe(false);
  expect(placed.querySelector('summary')?.textContent).toBe('Compare prices');
  await act(async () => placed.querySelector('summary')!.click());
  expect(placed.hasAttribute('open')).toBe(true);
  expect([...placed.querySelectorAll('.market-ask__comparison-title')].map(n =>
    [...n.children].map(c => c.textContent))).toEqual([
    ['Asking prices · 1983–85 Blazer', 'Top'], ['Recorded sales · 1983–85 Blazer', 'Top']]);
  // Placed by the other asks (ten or more exist), so they come first; the sales follow.
  expect([...placed.querySelectorAll('.k-caption')].map(n => n.textContent)).toEqual([
    'at or above 40 of 43 asks, median $11K', 'at or above 15 of 16 sales, median $12.5K', 'BaT $13K (12) · Mecum (4)',
    'fewer miles than 8 of 12 recorded sales, median 96,000 mi']);
  expect(placed.querySelector('svg[role="img"]')?.getAttribute('aria-label'))
    .toBe('Asking prices · 1983–85 Blazer, ask $18,800, middle half $8,000 to $15,000, median $11,000');
  expect(second.querySelector('.market-ask__position')).toBeNull();
});

it('only an admin sees Analyze; a read lands on the card and says what the photos showed', async () => {
  await render('collection=listings');
  expect(container.querySelector('.market-ask__read')).toBeNull();
  await act(async () => root.unmount()); root = createRoot(container);
  fixture.admin = true;
  fixture.analyze.mockResolvedValue({ observation_id: 'o1', photos_requested: 12, photos_analyzed: 12, analyzer: 'anthropic/claude-sonnet-4-6',
    cost_bearer: 'user', cost_usd: null, condition_score: 4, condition_scores_counted: 12, zones_seen: ['exterior', 'interior'],
    damage_flags: [{ flag: 'paint_fade', photos: 2 }], modification_flags: [{ flag: 'aftermarket_wheels', photos: 3 }], interior_quality: 4 });
  await render('collection=listings');
  const first = container.querySelector('.market-ask')!;
  const analyze = [...first.querySelectorAll('button')].find(b => b.textContent === 'Analyze photos')!;
  await act(async () => analyze.click());
  expect(fixture.analyze).toHaveBeenCalledWith('v1');
  expect([...first.querySelectorAll('.market-ask__read .k-caption')].map(n => n.textContent)).toEqual([
    'photos: condition 4 of 5, 12 of 12 read by anthropic/claude-sonnet-4-6', 'damage seen: paint fade (2)', 'changes seen: aftermarket wheels (3)']);
});

it('a refused read says why and keeps the control', async () => {
  fixture.admin = true;
  fixture.analyze.mockRejectedValue(new Error('no analyzer available: connect your AI subscription'));
  await render('collection=listings');
  const first = container.querySelector('.market-ask')!;
  await act(async () => [...first.querySelectorAll('button')].find(b => b.textContent === 'Analyze photos')!.click());
  expect(first.querySelector('.market-ask__read')?.textContent).toContain('no analyzer available: connect your AI subscription');
  expect([...first.querySelectorAll('button')].some(b => b.textContent === 'Analyze photos')).toBe(true);
});

it('offers the order lowest for its family', async () => {
  await render('collection=listings');
  const order = [...container.querySelectorAll('select')].find(s => s.querySelector('option[value="position"]'))!;
  expect(order.querySelector('option[value="position"]')?.textContent).toBe('Lowest for its family');
  await act(async () => { order.value = 'position'; order.dispatchEvent(new Event('change', { bubbles: true })); });
  expect(lastQuery().sort).toBe('position');
});

it('tier, band and window are lenses in the URL', async () => {
  await render('collection=listings');
  await act(async () => button('$5K–15K').click());
  expect(new URLSearchParams(window.location.search).get('tier')).toBe('5k_15k');
  expect(lastQuery().tier).toBe('5k_15k');
  await act(async () => button('My band').click());
  expect(new URLSearchParams(window.location.search).get('band')).toBe('1');
  expect(lastQuery().band).toBe(true);
  await act(async () => { const select = [...container.querySelectorAll('select')].find(s => s.querySelector('option[value="168"]'))!;
    select.value = '168'; select.dispatchEvent(new Event('change', { bubbles: true })); });
  expect(lastQuery().hours).toBe(168);
  await act(async () => button('$5K–15K').click());
  expect(new URLSearchParams(window.location.search).get('tier')).toBeNull();
});

it('near me asks the browser, keeps the point out of the URL, and sorts nearest first', async () => {
  const getCurrentPosition = vi.fn((ok: PositionCallback) => ok({ coords: { latitude: 36.16987, longitude: -115.13981 } } as GeolocationPosition));
  Object.defineProperty(navigator, 'geolocation', { value: { getCurrentPosition }, configurable: true });
  await render('collection=listings');
  await act(async () => button('Near me').click());
  expect(getCurrentPosition).toHaveBeenCalledOnce();
  expect(lastQuery()).toMatchObject({ point: { lat: 36.17, lng: -115.14 }, sort: 'nearest' });
  expect(window.location.search).not.toContain('36.1');
});

it('near me refused: the whole country, said so', async () => {
  Object.defineProperty(navigator, 'geolocation', { value: { getCurrentPosition: (_ok: PositionCallback, fail: PositionErrorCallback) => fail({ code: 1 } as GeolocationPositionError) }, configurable: true });
  await render('collection=listings&near=1');
  expect(container.textContent).toContain('Location not shared; showing the whole country.');
  expect(lastQuery().point).toBeNull();
});

describe('what a listing says about its miles and title', () => {
  it('never shows a disclosed broken odometer as a mileage, says rolled over and an unclean title, and leaves clean unsaid', async () => {
    const { listingFacts } = await import('./ClassifiedArrivals');
    expect(listingFacts({ mileage: 10, listing_mileage: 10, odometer: 'broken', title_status: null })).toEqual({ miles: 'odometer broken', title: null });
    expect(listingFacts({ mileage: 5, listing_mileage: 62000, odometer: 'rolled_over', title_status: 'salvage' })).toEqual({ miles: '62,000 mi, rolled over', title: 'salvage title' });
    expect(listingFacts({ mileage: 88000, listing_mileage: null, odometer: null, title_status: 'clean' })).toEqual({ miles: '88,000 mi', title: null });
    expect(listingFacts({ mileage: null, odometer: null, title_status: undefined } as never)).toEqual({ miles: null, title: null });
  });
});

describe('how a listing is named', () => {
  it('capitalises words typed in lower case, writes codes in capitals, and keeps what the seller capitalised', async () => {
    const { tidyName } = await import('./ClassifiedArrivals');
    expect(tidyName('wrangler')).toBe('Wrangler');
    expect(tidyName('tacoma sr5')).toBe('Tacoma SR5');
    expect(tidyName('f-150 xlt')).toBe('F-150 XLT');
    expect(tidyName('camaro ss')).toBe('Camaro SS');
    expect(tidyName('ranger xlt 4x4')).toBe('Ranger XLT 4X4');
    expect(tidyName('sky')).toBe('Sky');
    expect(tidyName('k1500')).toBe('K1500');
    expect(tidyName('Sonoma')).toBe('Sonoma');
    expect(tidyName('DeVille')).toBe('DeVille');
    expect(tidyName(null)).toBe('');
  });
});

describe('how a feed says time', () => {
  it('says how old a listing is in feed terms, and unknown as unknown', async () => {
    const { ageOf, freshness } = await import('./ClassifiedArrivals');
    const now = Date.parse('2026-10-15T02:00:00Z');
    expect(ageOf('2026-10-15T01:59:30Z', now)).toBe('now');
    expect(ageOf('2026-10-15T01:48:00Z', now)).toBe('12 min');
    expect(ageOf('2026-10-15T00:48:00Z', now)).toBe('1 h 12 min');
    expect(ageOf('2026-10-15T01:00:00Z', now)).toBe('1 h');
    expect(ageOf('2026-10-14T23:00:00Z', now)).toBe('3 h');
    expect(ageOf('2026-10-13T01:00:00Z', now)).toBe('2 d');
    expect(ageOf(null, now)).toBeNull();
    expect(freshness(null, now)).toBe('refresh');
  });

  it('says live when the intake captured a listing within a cycle, else how far behind, from capture time', async () => {
    const { captureFreshness } = await import('./ClassifiedArrivals');
    const now = Date.parse('2026-10-15T02:00:00Z');
    expect(captureFreshness('2026-10-15T01:50:00Z', now)).toBe('live');
    expect(captureFreshness('2026-10-15T01:35:00Z', now)).toBe('25 min behind');
    expect(captureFreshness('2026-10-14T23:00:00Z', now)).toBe('3 h behind');
    expect(captureFreshness(null, now)).toBeNull();
    expect(captureFreshness('2026-10-15T03:00:00Z', now)).toBeNull();
  });
  it('states the read age without treating it as proof of source freshness', async () => {
    const { freshness } = await import('./ClassifiedArrivals');
    const now = Date.parse('2026-10-15T02:00:00Z');
    expect(freshness('2026-10-15T01:59:45Z', now)).toBe('read just now');
    expect(freshness('2026-10-15T01:45:00Z', now)).toBe('read 15 min ago');
    expect(freshness('2026-10-15T01:35:00Z', now)).toBe('read 25 min ago');
    expect(freshness('2026-10-14T23:00:00Z', now)).toBe('read 3 h ago');
    expect(freshness('2099-01-01T00:00:00Z', now)).toBe('refresh');
  });

  it('keeps the snapshot clock independent of posting age and surfaces a failed background check', async () => {
    vi.useFakeTimers(); vi.setSystemTime(new Date('2026-10-15T02:00:00Z'));
    vi.spyOn(document, 'hidden', 'get').mockReturnValue(false);
    fixture.boardQuery.data.pages[0].as_of = '2026-10-15T01:30:00Z';
    fixture.boardQuery.data.pages[0].newest_at = '2026-10-15T01:59:59Z';
    fixture.poll.mockRejectedValue(new Error('read unavailable'));
    await render('collection=listings');
    expect(container.querySelector('.k-masthead__result button')?.textContent).toBe('↻ read 30 min ago');
    await act(async () => { await vi.advanceTimersByTimeAsync(120_000); });
    expect(container.querySelector('.k-masthead__result button')?.textContent).toBe('↻ retry');
    expect(container.querySelector('.k-masthead__result button')?.getAttribute('title')).toContain('Latest check failed');
    expect(container.querySelectorAll('.market-ask')).toHaveLength(2);
  });

  it('does not report nothing new after a failed refresh or keep reading on initial failure', async () => {
    fixture.refresh.mockResolvedValue({ isError: true, data: fixture.boardQuery.data });
    await render('collection=listings');
    await act(async () => (container.querySelector('.k-masthead__result button') as HTMLButtonElement).click());
    expect(container.textContent).not.toContain('nothing new yet');
    fixture.boardQuery.data = undefined; fixture.boardQuery.isError = true;
    await render('collection=listings');
    expect(container.querySelector('.k-masthead__result button')?.textContent).toBe('↻ retry');
  });

  it('distinguishes an older post, a new capture, conflicting clocks and an unknown posting date', async () => {
    const { listingAgeLabel } = await import('./ClassifiedArrivals');
    const now = Date.parse('2026-12-13T11:30:00Z');
    const row = { first_seen_at: '2026-12-13T09:59:00Z', posted_at: '2026-12-01T01:48:00Z' };
    expect(listingAgeLabel(row, now)).toBe('Posted 12 d ago · first seen 1 h 31 min ago');
    expect(listingAgeLabel({ ...row, posted_at: row.first_seen_at }, now)).toBe('Posted 1 h 31 min ago');
    for (const posted_at of [undefined, 'bad', '2026-12-13T10:00:00Z', '2030-01-01T01:00:00Z']) {
      expect(listingAgeLabel({ ...row, listed_at: row.posted_at, posted_at }, now)).toBe('First seen 1 h 31 min ago');
    }
    expect(listingAgeLabel({ first_seen_at: '2026-12-13T11:29:55Z' }, now)).toBe('First seen just now');
    expect(listingAgeLabel({ first_seen_at: '2026-12-15T00:00:00Z' }, now)).toBe('Age unknown');
    expect(listingAgeLabel({ first_seen_at: '', posted_at: row.posted_at }, now)).toBe('Posted 12 d ago');
  });

  it('knows its newest arrival from the reader, else from its rows, and counts what came after it', async () => {
    const { newestOf, arrivalsAfter } = await import('./ClassifiedArrivals');
    const rows = [{ first_seen_at: '2026-10-15T01:30:00+00:00' }, { first_seen_at: '2026-10-15T01:45:00+00:00' }];
    expect(newestOf({ newest_at: '2026-10-15T01:46:00+00:00', rows: rows as never })).toBe('2026-10-15T01:46:00+00:00');
    expect(newestOf({ newest_at: undefined, rows: rows as never })).toBe('2026-10-15T01:45:00.000Z');
    // Before the reader carries listed_at: a post time before the first sighting is the listing's age; a later one is not.
    const { listedAt } = await import('./ClassifiedArrivals');
    expect(listedAt({ first_seen_at: '2026-10-15T01:45:00Z', posted_at: '2026-10-14T19:00:00Z' })).toBe('2026-10-14T19:00:00Z');
    expect(listedAt({ first_seen_at: '2026-10-15T01:45:00Z', posted_at: '2099-01-01T00:00:00Z' })).toBe('2026-10-15T01:45:00Z');
    expect(listedAt({ first_seen_at: '2026-10-15T01:45:00Z', posted_at: null, listed_at: '2026-10-15T01:00:00Z' })).toBe('2026-10-15T01:00:00Z');
    expect(newestOf({ newest_at: null, rows: [] })).toBeNull();
    expect(newestOf(undefined)).toBeNull();
    expect(arrivalsAfter(rows, '2026-10-15T01:40:00Z')).toBe(1);
    expect(arrivalsAfter(rows, '2026-10-15T01:45:00Z')).toBe(0);
    expect(arrivalsAfter(rows, null)).toBe(0);
  });
});

describe('where an ask lands', () => {
  it('keeps mileage readings together across daily price calculations and counts ties inclusively', async () => {
    const { mileageComparison } = await import('./askPosition');
    const sale = { n: 9, year_from: 1971, year_to: 1981, thin: true, p25: null, p50: null, p75: null,
      at_or_below: null, as_of: '2026-12-28T08:00:00.123456+00:00' };
    const prior = { n: 9, p50: null, at_or_below: null };
    const updated = { n: 10, p50: 60000, at_or_below: 10, as_of: '2026-12-30T08:00:00.123456+00:00' };
    expect(mileageComparison({ ...sale, miles: { ...prior, updated } }, 'sales', 'Polara')).toEqual({
      group: 'Mileage · 1971–81 Polara',
      reading: '10 of 10 recorded sales had this mileage or less, median 60,000 mi',
      dates: { mileage: '2026-12-30', prices: '2026-12-28', priceLabel: 'Sale' },
    });
    for (const [n, k] of [[9, 10], [4, 3], [10, -1], [10, 11], [10.5, 5], [12, 4.1], [12, NaN]]) {
      expect(mileageComparison({ ...sale, miles: { n, p50: 60000, at_or_below: k } }, 'sales')).toBeNull();
    }
    for (const change of [{ n: 9 }, { at_or_below: 11 }, { p50: null }, { as_of: 'unknown' },
      { as_of: '2026-12-27T23:59:59Z' }, { as_of: sale.as_of }]) {
      expect(mileageComparison({ ...sale, miles: { ...prior, updated: { ...updated, ...change } } }, 'asks')).toBeNull();
    }
    expect(mileageComparison({ ...sale, miles: { ...prior, updated: { ...updated, at_or_below: 0 } } }, 'asks')?.reading).toContain(
      'fewer miles than 10 of 10 recorded asks');
  });

  it('says how the miles sit and which venues the prices come from', async () => {
    const { mileageComparison, venuePrices } = await import('./askPosition');
    const pop = { n: 62, year_from: 1995, year_to: 1997, thin: false, p25: 6000, p50: 8900, p75: 12500, at_or_below: 4 };
    expect(mileageComparison({ ...pop, miles: { n: 40, p50: 168000, at_or_below: 39 } }, 'sales')?.reading).toBe('39 of 40 recorded sales had this mileage or less, median 168,000 mi');
    expect(mileageComparison({ ...pop, miles: { n: 8, p50: null, at_or_below: null } }, 'sales')).toBeNull();
    expect(mileageComparison(pop, 'sales')).toBeNull();
    expect(venuePrices({ ...pop, venues: { facebook_marketplace: { n: 30, p50: 5500 }, bat: { n: 34, p50: 14500 }, ksl: { n: 2, p50: null }, mecum: { n: 1, p50: null } } }))
      .toEqual(['BaT $14.5K (34)', 'Facebook $5.5K (30)', 'KSL (2)', 'Mecum (1)']);
    expect(venuePrices(pop)).toEqual([]);
  });

  it('places by the reader\'s share, else by asks when they are enough, else by sales, and counts a thin population without placing it', async () => {
    const { headline, placement, spreadLine } = await import('./askPosition');
    expect(placement(0.95)).toBe('Top');
    expect(placement(0.75)).toBe('Upper end');
    expect(placement(0.5)).toBe('Middle');
    expect(placement(0.2)).toBe('Lower end');
    expect(placement(0.05)).toBe('Bottom');
    // The reader's share and basis lead when present.
    expect(headline({ family: 'Wrangler', share: 0.52, basis: 'sold',
      sold: { n: 214, year_from: 1997, year_to: 2001, thin: false, p25: 9000, p50: 13500, p75: 19000, at_or_below: 111 } }))
      .toEqual({ word: 'Middle', basis: 'sales', span: '1997–01 Wrangler' });
    const thinSold = { n: 6, year_from: 1965, year_to: 1965, thin: true, p25: null, p50: null, p75: null, at_or_below: null };
    const asked = { n: 40, year_from: 1964, year_to: 1966, thin: false, p25: 12000, p50: 18000, p75: 24000, at_or_below: 3 };
    expect(headline({ family: 'Barracuda', sold: thinSold, asked })).toEqual({ word: 'Bottom', basis: 'asks', span: '1964–66 Barracuda' });
    expect(spreadLine(thinSold, 'sales')).toBe('only 6 recorded sales');
    expect(spreadLine({ ...thinSold, n: 1 }, 'sales')).toBe('only 1 recorded sale');
    expect(spreadLine(asked, 'asks')).toBe('under 37 of 40 asks, median $18K');
    expect(spreadLine(null, 'asks')).toBeNull();
    expect(headline({ family: 'Barracuda', sold: thinSold, asked: null })).toBeNull();
    expect(headline(null)).toBeNull();
  });

  it('uses the published primary share at a rounding boundary and validates the counts behind each rank', async () => {
    const { headline, priceShare, spreadLine } = await import('./askPosition');
    const asked = { n: 503, year_from: 1974, year_to: 1974, thin: false, p25: 1500, p50: 2300, p75: 3200, at_or_below: 377 };
    expect(priceShare(asked)).toBe(377 / 503);
    expect(headline({ family: 'Beetle', asked })?.word).toBe('Middle');
    expect(headline({ family: 'Beetle', share: 0.75, basis: 'asked', asked })?.word).toBe('Upper end');
    for (const invalid of [{ ...asked, n: 9, at_or_below: 8 }, { ...asked, thin: true },
      { ...asked, at_or_below: 504 }, { ...asked, at_or_below: -1 }, { ...asked, at_or_below: 1.5 }]) {
      expect(priceShare(invalid)).toBeNull();
      expect(headline({ family: 'Beetle', share: 1, basis: 'asked', asked: invalid })).toBeNull();
      expect(spreadLine(invalid, 'asks')).not.toMatch(/under|above|median/);
    }
    expect(spreadLine({ ...asked, at_or_below: null }, 'asks')).toBe('503 recorded asks');
  });
});

it('keeps keyed classifieds and year constraints on the board when the result is empty', async () => {
  const page = fixture.boardQuery.data.pages[0];
  page.rows = []; page.matching = 0; fixture.boardQuery.hasNextPage = false;
  await render('tab=market&collection=listings&make=Ford&family=8a8271f8-d299-4b55-837a-35ca919f8937&family_name=Mustang&window=72&era=1964-1973&year=1967');
  expect(lastQuery()).toMatchObject({ hours: 72, scope: {
    p_make: 'Ford', p_family_id: '8a8271f8-d299-4b55-837a-35ca919f8937', p_family_name: null,
    p_model: null, p_year_min: 1967, p_year_max: 1967,
  } });
  expect(container.textContent).toContain('0 matching · 374 total arrivals in the last 3 days');
  expect(container.querySelector('.market-asks')).toBeNull();
  const clear = container.querySelector<HTMLButtonElement>('[aria-label="Active vehicle scope"] button')!;
  await act(async () => clear.click());
  expect(lastQuery()).not.toHaveProperty('scope');
  expect(lastQuery().hours).toBe(72);
});
it('shows all matching arrivals against the full window, separately from the page length', async () => {
  const page = fixture.boardQuery.data.pages[0]; page.rows.pop(); page.matching = 81;
  await render('tab=market&collection=listings&make=Chevrolet&family_name=Blazer&model=Blazer&era=1973-1991');
  expect(lastQuery().scope).toEqual({ p_make: 'Chevrolet', p_family_id: null, p_family_name: 'Blazer',
    p_model: 'Blazer', p_year_min: 1973, p_year_max: 1991 });
  expect(container.textContent).toContain('81 matching · 374 total arrivals');
  expect(container.textContent).toContain('Load more (1 of 81)');
  expect(container.textContent).toContain('Across all arrivals');
});

it('names both price groups when the same ask ranks at opposite ends in different years', async () => {
  const row = fixture.boardQuery.data.pages[0].rows[0];
  row.asking_price = 26000;
  row.position = {
    family: 'Trans Am', share: 1, basis: 'asked',
    asked: { n: 14, year_from: 1988, year_to: 1990, thin: false, p25: 4200, p50: 5300, p75: 11500, at_or_below: 14 },
    sold: { n: 59, offered: 99, year_from: 1989, year_to: 1989, thin: false, p25: 34227, p50: 43500, p75: 59750,
      at_or_below: 4, as_of: '2026-12-27T08:00:00Z', recency: { dated: 59, days_730: 24 },
      venues: { bat: { n: 34, p50: 45150 }, mecum: { n: 23, p50: 38500 },
        'Broad Arrow': { n: 1, p50: null }, barrett_jackson: { n: 1, p50: null } } },
  };
  await render('collection=listings');
  const compare = container.querySelector<HTMLDetailsElement>('.market-ask__position')!;
  await act(async () => compare.querySelector('summary')!.click());
  const groups = compare.querySelectorAll('.market-ask__comparison');
  expect(groups).toHaveLength(2);
  expect(groups[0].textContent).toContain('Asking prices · 1988–90 Trans Am');
  expect(groups[0].textContent).toContain('Top');
  expect(groups[0].textContent).toContain('at or above 14 of 14 asks');
  expect(groups[0].querySelector('svg')?.getAttribute('aria-label')).toContain('Asking prices');
  expect(groups[1].textContent).toContain('Recorded sales · 1989 Trans Am');
  expect(groups[1].textContent).toContain('Bottom');
  expect(groups[1].textContent).toContain('under 55 of 59 sales');
  expect(groups[1].textContent).toContain('1 more venue');
  const extra = groups[1].querySelector<HTMLDetailsElement>('.market-ask__venues')!;
  expect(extra.open).toBe(false);
  await act(async () => extra.querySelector('summary')!.click());
  expect(extra.open).toBe(true);
  expect(extra.textContent).toContain('Barrett-Jackson (1)');
  expect(compare.querySelectorAll('svg')).toHaveLength(1);
  expect(compare.textContent).not.toContain('of the market');
  expect(compare.textContent).toContain('24 of 59 priced in the 730 days through 2026-12-27');
});

it('keeps the selected sales comparison first and withholds a band from a thin asking group', async () => {
  fixture.boardQuery.data.pages[0].rows[0].position = {
    family: 'Blazer', share: 0.6, basis: 'sold',
    sold: { n: 10, year_from: 1984, year_to: 1984, thin: false, p50: 15000, at_or_below: 6 },
    asked: { n: 4, year_from: 1979, year_to: 1989, thin: true, at_or_below: null },
  };
  await render('collection=listings');
  const groups = container.querySelectorAll('.market-ask__comparison');
  expect(groups[0].textContent).toContain('Recorded sales · 1984 Blazer');
  expect(groups[0].textContent).toContain('Middle');
  expect(groups[1].textContent).toContain('Asking prices · 1979–89 Blazer');
  expect(groups[1].textContent).toContain('only 4 recorded asks');
  expect(groups[1].textContent).not.toMatch(/Top|Upper|Middle|Lower|Bottom|median/);
});

it('names the mileage group separately and keeps each calculation date with its label', async () => {
  fixture.boardQuery.data.pages[0].rows[0].position = {
    family: 'Polara', share: 0.1, basis: 'asked',
    asked: { n: 12, year_from: 1973, year_to: 1979, thin: false, p50: 6800, at_or_below: 1 },
    sold: { n: 9, year_from: 1971, year_to: 1981, thin: true, as_of: '2026-12-27T08:00:00Z',
      miles: { n: 9, p50: null, at_or_below: null,
        updated: { n: 10, p50: 39711, at_or_below: 10, as_of: '2026-12-30T08:00:00Z' } } },
  };
  await render('collection=listings');
  const box = container.querySelector('.market-ask__position')!;
  expect(box.querySelectorAll('.market-ask__comparison')).toHaveLength(2);
  const reading = box.querySelector('[role="group"][aria-label="Mileage · 1971–81 Polara"]')!;
  expect(reading?.textContent).toContain('10 of 10 recorded sales had this mileage or less, median 39,711 mi');
  expect(Array.from(reading.querySelectorAll('time'), t => [t.dateTime, t.parentElement?.textContent])).toEqual([
    ['2026-12-30', 'Mileage calculated 2026-12-30'],
    ['2026-12-27', 'Sale prices calculated 2026-12-27'],
  ]);
  expect(box.querySelectorAll('.market-ask__comparison')[1].textContent).toContain('only 9 recorded sales');
});

it('separates priced sales, other outcomes and conflicts, using the sale years even when asks lead', async () => {
  fixture.boardQuery.data.pages[0].rows[0].position = {
    family: 'K10', share: 0.2, basis: 'asked',
    asked: { n: 15, year_from: 1975, year_to: 1977, thin: false, p50: 5500, at_or_below: 3 },
    sold: { n: 17, offered: 28, conflicts: 2, year_from: 1976, year_to: 1976, thin: false, p50: 33000,
      at_or_below: 0, as_of: '2026-12-13T08:00:01Z', recency: { dated: 16, days_730: 7 },
      first_on: '2023-01-12', last_on: '2026-10-21' },
  };
  await render('collection=listings');
  const box = container.querySelector<HTMLDetailsElement>('.market-ask__sample')!;
  expect(box.open).toBe(false);
  expect(box.querySelector('summary')?.textContent).toBe('17 of 28 outcomes priced');
  await act(async () => box.querySelector('summary')!.click());
  expect(box.open).toBe(true);
  expect(box.textContent).toContain('1976 K10');
  expect(box.textContent).toContain('2023-01-12 – 2026-10-21');
  expect(box.textContent).toContain('7 of 17 priced in the 730 days through 2026-12-13. 1 undated.');
  expect(box.textContent).toContain('11 without a usable sale price');
  expect(box.textContent).toContain('2 more excluded');
  expect(box.textContent).toContain('Condition, trim and mileage can differ');
});

it('keeps thin undated sales visible without inventing a range or a missing denominator', async () => {
  const sold = { n: 1, offered: 1, conflicts: 0, year_from: 1976, year_to: 1976, thin: true, first_on: null, last_on: null };
  const rows = fixture.boardQuery.data.pages[0].rows;
  rows[0].position = { family: 'K10', sold };
  rows[1].position = { family: 'C10', sold: { ...sold, offered: null } };
  await render('collection=listings');
  const boxes = container.querySelectorAll('.market-ask__sample');
  expect(boxes).toHaveLength(1);
  expect(boxes[0].textContent).toContain('1 of 1 outcome priced');
  expect(boxes[0].textContent).not.toMatch(/Known sale dates|excluded|other|730 days/);
});

it('keeps an eBay seller selection with the entire market scope and lets a visitor turn it off', async () => {
  await render('tab=market&collection=listings&make=Ford&window=72');
  const control = () => container.querySelector<HTMLButtonElement>('[aria-label="Listing seller"] button')!;
  expect(control().getAttribute('aria-pressed')).toBe('false');
  await act(async () => control().click());
  expect(lastQuery()).toMatchObject({ privateEbay:true, hours:72, scope:{ p_make:'Ford' } });
  expect(new URLSearchParams(location.search).get('seller')).toBe('ebay-private');
  await act(async () => control().click());
  expect(lastQuery()).toMatchObject({ privateEbay:false, hours:72, scope:{ p_make:'Ford' } });
  expect(new URLSearchParams(location.search).has('seller')).toBe(false);
});

it('keeps the original parts-only ask in inventory without a whole-car comparison', async () => {
  const ad = fixture.boardQuery.data.pages[0].rows[0];
  Object.assign(ad, { condition: 'for parts only', asking_price: 1000, position: null, low_ask_until: null });
  await render('collection=listings');
  const first = container.querySelector('.market-ask')!;
  expect(first.textContent).toContain('$1,000');
  expect(first.textContent).toContain('Listed for parts only');
  expect(first.textContent).not.toMatch(/median|below/);
  expect(first.querySelector('.market-ask__position')).toBeNull();
  expect(first.querySelector('.market-ask__seen a')?.getAttribute('href')).toBe(ad.url);
});

it('uses one same-year asking comparison and never substitutes auction sales', async () => {
  const { askComparison } = await import('./ListingSummary');
  const now = Date.now();
  const asked = { as_of: new Date(now).toISOString(), year_from: 2011, year_to: 2011, n: 52, p50: 8300, thin: false };
  const row = { year: 2011, asking_price: 9850, position: { family: 'F-150', asked, sold: { ...asked, n: 24, p50: 32100 } } };
  expect(askComparison(row as any, now)).toBe('$8,300 median · 52 asks');
  expect(askComparison(row as any, now + 49 * 3600000)).toBeNull();
  for (const other of [null, { ...asked, thin: true }, { ...asked, year_from: 2010 }, { ...asked, n: 9 }]) {
    expect(askComparison({ ...row, position: { ...row.position, asked: other } } as any, now)).toBeNull();
  }
});
