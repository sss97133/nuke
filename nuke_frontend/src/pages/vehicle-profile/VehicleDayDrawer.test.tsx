// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { createClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import type { AuctionSequence } from './auctionSequence';

const fixture = vi.hoisted(() => ({ client: null as any, vehicleId: '', timeline: [] as any[], auctions: [] as any[] }));
vi.mock('../../lib/supabase', () => ({ get supabase() { return fixture.client; } }));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({ vehicleId: fixture.vehicleId, vehicle: { id: fixture.vehicleId },
  timelineEvents: fixture.timeline, setGalleryFilter: () => {} }) }));
vi.mock('./useAuctionSequence', () => ({ useAuctionSequence: () => ({ auctions: fixture.auctions, importStamps: [],
  activityUnavailable: false, hasUnpositionedActivity: false }) }));
vi.mock('./AuctionSequenceBand', () => ({ default: () => null }));
vi.mock('./VehicleDayDrawer', async original => {
  const real = await original<typeof import('./VehicleDayDrawer')>();
  return { ...real, default: (props: React.ComponentProps<typeof real.default>) => {
    React.useLayoutEffect(() => { photoFrames.push({ date: props.date, photos: visible() }); });
    return <real.default {...props} />;
  } };
});
import VehicleDayDrawer from './VehicleDayDrawer';
import BarcodeTimeline from './BarcodeTimeline';
import { listingForPhoto } from './auctionSequence';

const day = '2026-09-02', nextDay = '2026-09-03';
const image = (id: string, extra: Record<string, unknown> = {}) => ({ id, image_url: `https://photos.test/${id}.jpg`,
  taken_at: null, source: 'bat_import', source_url: null, is_duplicate: false, ...extra });
const captured = image('captured', { source: 'owner_upload', taken_at: `${day}T12:30:00Z` });
const addressed = image('addressed', { source_url: 'https://bringatrailer.com/wp-content/uploads/2026/09/synthetic.jpg' });
const unaddressed = image('unaddressed');
function listing(key: string, at: string, ordinal = 1, listingCount = 1): AuctionSequence {
  return { key, lotUrl: `https://bringatrailer.com/listing/${key}/`, lotNumber: key.toUpperCase(), ordinal, listingCount,
    open: { at, basis: 'synthetic recorded opening', exact: true, role: 'listing_start', grain: 'instant' }, close: null,
    lastObservedBid: null, outcome: 'unknown', outcomeConflict: false, price: null, buyer: null, seller: null,
    bidCount: null, commentCount: null, watchers: null, views: null, items: [], days: [], activityExtracted: false,
    photos: { publishedWithListing: 2, attributionUncertain: false } };
}
const onlyA = () => [listing('episode-a', `${day}T12:00:00Z`)];
const withNewer = () => [listing('episode-b', '2026-12-02T12:00:00Z', 2, 2), listing('episode-a', `${day}T12:00:00Z`, 1, 2)];
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
let root: Root, host: HTMLDivElement, serial = 0, rows: any[], vehicleDays: any[], requests: { url: URL; body: any }[];
let photoFrames: { date: string; photos: ReturnType<typeof visible> }[];
let reply: ((request: { url: URL; body: any }) => Response | Promise<Response> | undefined) | null;
/** The day a photo was taken where the car was, as the reader decides it; in these rows the UTC day unless a case says so. */
let dayOf: (row: any) => string | undefined;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.vehicleId = `00000000-0000-0000-0000-${String(++serial).padStart(12, '0')}`;
  rows = [captured, addressed, unaddressed]; vehicleDays = []; requests = []; reply = null; dayOf = row => row.taken_at?.slice(0, 10); photoFrames = []; fixture.timeline = []; fixture.auctions = [];
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Real network forbidden'); }));
  fixture.client = createClient('https://day-photos.test', 'synthetic-anon', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: `synthetic-photos-${serial}` },
    global: { fetch: async (input, init) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      if ((init?.method ?? 'GET') === 'POST' && url.pathname === '/rest/v1/rpc/get_vehicle_day_depth') return json([]);
      if ((init?.method ?? 'GET') === 'POST' && url.pathname === '/rest/v1/rpc/get_vehicle_days') return json(vehicleDays);
      const request = { url, body: typeof init?.body === 'string' ? JSON.parse(init.body) : null };
      const ofDay = init?.method === 'POST' && url.pathname === '/rest/v1/rpc/get_daily_work_receipt';
      if (!ofDay && ((init?.method ?? 'GET') !== 'GET' || url.pathname !== '/rest/v1/vehicle_images_public')) throw new Error('Only local photo read allowed');
      requests.push(request);
      const special = reply?.(request); if (special) return (await special).clone();
      if (ofDay) {
        expect(request.body).toEqual({ p_vehicle_id: fixture.vehicleId, p_date: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) });
        return json({ photos: rows.filter(row => dayOf(row) === request.body.p_date).sort((a, b) => a.taken_at < b.taken_at ? -1 : 1) });
      }
      expect(url.searchParams.get('vehicle_id')).toBe(`eq.${fixture.vehicleId}`);
      expect(url.searchParams.get('is_duplicate')).toBe('not.is.true');
      expect(url.searchParams.get('or')).toBe('(source.ilike.%bat%,source_url.ilike.%bringatrailer.com%,taken_at.is.null)');
      expect(url.searchParams.get('limit')).toBe('600'); expect(url.searchParams.has('taken_at')).toBe(false);
      const selected = rows.filter(row => !row.is_duplicate && (/bat/i.test(row.source ?? '') || /bringatrailer.com/i.test(row.source_url ?? '') || row.taken_at == null));
      const fields = url.searchParams.get('select')!.split(',');
      return json(selected.map(row => Object.fromEntries(fields.map(field => [field, row[field]]))));
    } },
  });
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount()); host.remove(); expect(globalThis.fetch).not.toHaveBeenCalled(); vi.unstubAllGlobals(); vi.unstubAllEnvs();
});
type PhotoDay = React.ComponentProps<typeof VehicleDayDrawer>['photoDay'];
/** The day's first and last photo, as get_vehicle_days gives them for these rows on a car whose day is the UTC day. */
function photoDayOf(date: string): PhotoDay {
  const times = rows.filter(row => !row.is_duplicate && row.taken_at?.startsWith(date)).map(row => row.taken_at).sort();
  return times.length ? { first: times[0], last: times[times.length - 1] } : null;
}
async function draw(auctions: AuctionSequence[] = [], date = day, photoDay = photoDayOf(date)) {
  await act(async () => root.render(<MemoryRouter><VehicleDayDrawer date={date} photoDay={photoDay} auctions={auctions} onClose={() => {}} /></MemoryRouter>));
}
async function close() { await act(async () => root.render(null)); }
const visible = () => [...host.querySelectorAll('img')].map(img => ({ src: img.getAttribute('src'), title: img.closest('button')?.title }));
const listingPhoto = (id: string) => ({ src: `https://photos.test/${id}.jpg`, title: 'listing association inferred; capture and publication times unknown' });
function deferred() { let resolve!: (response: Response) => void; return { promise: new Promise<Response>(done => { resolve = done; }), resolve }; }

it('preserves a valid same-input capture cache and its recorded-time title', async () => {
  await draw(); const first = visible(); expect(first).toHaveLength(1); expect(first[0].src).toBe(captured.image_url);
  expect(first[0].title).not.toBe('listing association inferred; capture and publication times unknown');
  await close(); await draw(); expect(visible()).toEqual(first); expect(requests).toHaveLength(1);
});
it('lists every photo the day reader gives, asked by the name of the day, and asks the photo table nothing', async () => {
  rows = ['a', 'b', 'c'].map((id, i) => image(id, { source: 'owner_upload', taken_at: `${day}T12:1${i}:00Z` }));
  await draw(); expect(visible().map(p => p.src)).toEqual(rows.map(row => row.image_url));
  expect(requests.map(r => [r.url.pathname, r.body.p_date])).toEqual([['/rest/v1/rpc/get_daily_work_receipt', day]]);
});
it('asks for no photo on a day that has none', async () => {
  rows = []; await draw(); expect(host.textContent).toContain('NO ACTIVITY'); expect(requests).toHaveLength(0);
});
it('preserves a successful known-empty cache without repeated reads', async () => {
  const photoDay = photoDayOf(day); rows = []; // counted for the day, and not shown to this viewer
  await draw([], day, photoDay); expect(host.textContent).toContain('NO ACTIVITY');
  await close(); await draw([], day, photoDay); expect(host.textContent).toContain('NO ACTIVITY'); expect(requests).toHaveLength(1);
});
it('waits for the days of the car, and never calls a day empty that it could not read', async () => {
  await draw([], day, 'reading'); expect(host.textContent).toContain('LOADING'); expect(host.textContent).not.toContain('NO ACTIVITY');
  await draw([], day, 'unavailable'); expect(host.textContent).toContain('Photos unavailable'); expect(host.textContent).not.toContain('NO ACTIVITY');
  expect(requests).toHaveLength(0);
  await draw(); expect(visible().map(p => p.src)).toEqual([captured.image_url]); expect(requests).toHaveLength(1);
});
it('does not let a failed photo read permanently hide useful photos on reopen', async () => {
  reply = () => json({ code: '57014', message: 'Synthetic failed read' }, 500);
  await draw(); await close(); reply = null; await draw();
  expect({ photos: visible().map(p => p.src), reads: requests.length }).toEqual({ photos: [captured.image_url], reads: 2 });
});
it('does not relabel a captured-photo cache as an inferred listing group when listing context arrives', async () => {
  await draw(); expect(visible()[0].src).toBe(captured.image_url);
  await draw(onlyA());
  expect(visible()).toEqual([listingPhoto('addressed'), listingPhoto('unaddressed')]);
});
it('does not relabel a listing-photo cache as a captured-day photo when listing context is removed', async () => {
  await draw(onlyA()); expect(visible()).toHaveLength(2); await draw();
  expect(visible().map(p => p.src)).toEqual([captured.image_url]);
  expect(visible()[0].title).not.toBe('listing association inferred; capture and publication times unknown');
});
it('rechecks same-mode attribution when a newly known listing changes the existing owner result', async () => {
  await draw(onlyA()); expect(visible()).toHaveLength(2);
  expect(listingForPhoto(unaddressed, onlyA())?.key).toBe('episode-a');
  expect(listingForPhoto(unaddressed, withNewer())?.key).toBe('episode-b');
  await draw(withNewer()); expect(visible()).toEqual([listingPhoto('addressed')]);
});
it('does not publish a pending photo result using obsolete listing attribution context', async () => {
  const pending = deferred(); reply = () => pending.promise;
  await draw(onlyA()); await draw(withNewer());
  reply = null; await act(async () => pending.resolve(json([addressed, unaddressed])));
  expect(visible()).toEqual([listingPhoto('addressed')]);
});
it('keeps a useful unchanged-context pending result without an extra query', async () => {
  const pending = deferred(); reply = () => pending.promise; await draw(onlyA()); await draw(onlyA());
  await act(async () => pending.resolve(json([addressed, unaddressed])));
  expect(visible()).toEqual([listingPhoto('addressed'), listingPhoto('unaddressed')]); expect(requests).toHaveLength(1);
});
it('ignores an old capture read after a new listing read has already supplied useful photos', async () => {
  const pending = deferred(); reply = request => request.body ? pending.promise : undefined;
  await draw(); await draw(onlyA()); expect(visible()).toHaveLength(2);
  await act(async () => pending.resolve(json({ photos: [captured] })));
  expect(visible()).toEqual([listingPhoto('addressed'), listingPhoto('unaddressed')]);
});

it.each(['http', 'network', 'malformed'])('states Photos unavailable for %s instead of claiming a successful empty read', async failure => {
  reply = () => failure === 'http' ? json({ code: '42501', message: 'Private synthetic detail' }, 403)
    : failure === 'network' ? Promise.reject(new Error('Private synthetic network detail')) : json({ unexpected: true });
  await draw(); expect(host.textContent).toContain('Photos unavailable');
  expect(host.textContent).not.toContain('NO ACTIVITY'); expect(host.textContent).not.toContain('Private synthetic');
});
it('retains known work and auction content when photos are unavailable', async () => {
  fixture.timeline = [{ id: 'known-work', event_date: day, event_type: 'work_session', title: 'Known synthetic work', cost_amount: 125,
    metadata: { duration_minutes: 60, work_description: 'Known synthetic story' } }];
  const auctions = onlyA();
  auctions[0].items = [{ id: 'known-comment', kind: 'comment', at: `${day}T12:00:00Z`, amount: null, author: 'Synthetic reader',
    text: 'Known synthetic comment', url: 'https://bringatrailer.com/listing/episode-a/#comment-1', likes: 0, seq: null, postClose: null, listingKey: 'episode-a' }];
  reply = () => json({ code: '42501' }, 403); await draw(auctions);
  expect(host.textContent).toContain('Photos unavailable'); expect(host.textContent).toContain('Known synthetic work');
  expect(host.textContent).toContain('Known synthetic story'); expect(host.textContent).toContain('125 (currency unknown)');
  expect(host.textContent).toContain('Known synthetic comment'); expect(host.textContent).not.toContain('NO ACTIVITY');
});
it('masks the previous photo in the first committed frame of a direct date change', async () => {
  await draw(); const pending = deferred(); reply = () => pending.promise;
  await draw([], nextDay, { first: `${nextDay}T12:00:00Z`, last: `${nextDay}T12:00:00Z` });
  expect(photoFrames.find(frame => frame.date === nextDay)?.photos).toEqual([]);
  expect(visible()).toEqual([]);
  await act(async () => pending.resolve(json({ photos: [image('next-capture', { source: 'owner_upload', taken_at: `${nextDay}T12:00:00Z` })] })));
  expect(visible().map(p => p.src)).toEqual(['https://photos.test/next-capture.jpg']);
});
it('preserves listing truncation, storage thumbnails and the real photo-open identity', async () => {
  rows = Array.from({ length: 125 }, (_, i) => image(`synthetic-${i}`, {
    image_url: `https://day-photos.test/storage/v1/object/public/vehicle-images/${i}.jpg`, source_url: addressed.source_url }));
  await draw(onlyA()); expect(visible()).toHaveLength(120);
  expect(visible()[0].src).toBe('https://day-photos.test/storage/v1/render/image/public/vehicle-images/0.jpg?width=200&quality=70&resize=contain');
  const onOpen = vi.fn(); window.addEventListener('nuke:vehicle-photo-open', onOpen);
  try {
    await act(async () => host.querySelector('img')!.closest('button')!.click());
    expect((onOpen.mock.calls[0][0] as CustomEvent).detail).toEqual({ imageId: 'synthetic-0' });
  } finally { window.removeEventListener('nuke:vehicle-photo-open', onOpen); }
});
it('does not cache a departed pending response over explicit reopen demand', async () => {
  const pending = deferred(); reply = () => pending.promise; await draw(); await close();
  await act(async () => pending.resolve(json({ photos: [captured] }))); reply = null; await draw();
  expect(visible().map(p => p.src)).toEqual([captured.image_url]); expect(requests).toHaveLength(2);
});
it('uses the actual Barcode NEXT caller without committing the previous day photo under the next day', async () => {
  fixture.timeline = [{ id: 'day-a', event_date: day, event_type: 'photo_session' }, { id: 'day-b', event_date: nextDay, event_type: 'photo_session' }];
  vehicleDays = [day, nextDay].map(date => ({ day: date, kind: 'photo', n: 1, first_at: `${date}T12:00:00Z`, last_at: `${date}T13:00:00Z` }));
  const pending = deferred(); reply = request => request.body?.p_date === nextDay ? pending.promise : undefined;
  await act(async () => root.render(<MemoryRouter><BarcodeTimeline /></MemoryRouter>));
  await act(async () => host.querySelector<HTMLButtonElement>('[aria-label="Vehicle timeline"]')!.click());
  await act(async () => host.querySelector<HTMLElement>(`[data-date="${day}"]`)!.click());
  expect(visible().map(p => p.src)).toEqual([captured.image_url]);
  await act(async () => host.querySelector<HTMLButtonElement>('[aria-label="Next day"]')!.click());
  expect(photoFrames.find(frame => frame.date === nextDay)?.photos).toEqual([]);
  await act(async () => pending.resolve(json({ photos: [image('next-capture', { source: 'owner_upload', taken_at: `${nextDay}T12:00:00Z` })] })));
  expect(visible().map(p => p.src)).toEqual(['https://photos.test/next-capture.jpg']);
});

it('shows a Las Vegas day whole: the evening it reaches into the next UTC day, and none of the day after', async () => {
  rows = [captured, image('evening', { source: 'owner_upload', taken_at: `${nextDay}T02:15:00Z` }), image('day-after', { source: 'owner_upload', taken_at: `${nextDay}T19:00:00Z` })];
  dayOf = row => row.id === 'day-after' ? nextDay : day;
  const photoDay = { first: `${day}T12:30:00Z`, last: `${nextDay}T02:15:00Z` };
  await draw([], day, photoDay);
  expect(visible().map(p => p.src)).toEqual(['captured', 'evening'].map(id => `https://photos.test/${id}.jpg`));
  await close(); await draw([], day, photoDay); expect(visible()).toHaveLength(2); expect(requests).toHaveLength(1);
});
it('reads the day again when its last photo has moved', async () => {
  await draw(); expect(visible()).toHaveLength(1);
  rows = [...rows, image('later', { source: 'owner_upload', taken_at: `${day}T18:00:00Z` })];
  await draw(); expect(visible()).toHaveLength(2); expect(requests).toHaveLength(2);
});
it('links to the journal of the UTC day its photos begin on, and to its own date without photos', async () => {
  const links = () => [...host.querySelectorAll('a')].map(a => a.getAttribute('href')).filter(href => href?.startsWith('/journal/'));
  await draw([], day, { first: `${nextDay}T02:15:00.5+00:00`, last: `${nextDay}T03:00:00+00:00` }); expect(links()).toEqual([`/journal/${nextDay}`]);
  await draw([], day, null); expect(links()).toEqual([`/journal/${day}`]);
});

it('retains unavailable-photo handling for an invalid date instead of introducing a render exception', async () => {
  reply = () => json({ code: '22007', message: 'Synthetic invalid date' }, 400);
  await draw([], 'invalid-date', { first: 'not a time', last: 'not a time' }); expect(host.textContent).toContain('Photos unavailable');
  expect(host.textContent).not.toContain('NO ACTIVITY');
});


it.each([
  { name: 'recorded day in UTC', tz: 'UTC', grain: 'day', date: day, at: `${day}T00:00:00Z`, mode: 'listing', count: 2 },
  { name: 'recorded day in Pacific', tz: 'America/Los_Angeles', grain: 'day', date: day, at: `${day}T00:00:00Z`, mode: 'listing', count: 2 },
  { name: 'previous day in Pacific', tz: 'America/Los_Angeles', grain: 'day', date: '2026-09-01', at: `${day}T00:00:00Z`, mode: 'capture', count: 0 },
  { name: 'instant local day in Pacific', tz: 'America/Los_Angeles', grain: 'instant', date: '2026-09-01', at: `${day}T01:00:00Z`, mode: 'listing', count: 2 },
])('selects the existing photo branch for $name and keeps its same-input cache', async control => {
  vi.stubEnv('TZ', control.tz); expect(new Date(`${day}T00:00:00Z`).getDate()).toBe(control.tz === 'UTC' ? 2 : 1);
  const auction = listing('synthetic-recorded-day', control.at);
  if (control.grain === 'day') auction.open = { ...auction.open!, grain: 'day', day, exact: false };
  const photoDay = { first: '2026-09-01T10:00:00Z', last: '2026-09-01T11:00:00Z' };
  await draw([auction], control.date, photoDay); expect(visible()).toHaveLength(control.count); expect(requests).toHaveLength(1);
  expect(requests[0].body?.p_date).toBe(control.mode === 'capture' ? control.date : undefined);
  if (control.mode === 'listing') { expect(visible().every(p => p.title === 'listing association inferred; capture and publication times unknown')).toBe(true); }
  const first = visible(); await close(); await draw([auction], control.date, photoDay); expect(visible()).toEqual(first); expect(requests).toHaveLength(1);
});


it.each([
  { kind: 'known source', source: 'bat_import', url: null },
  { kind: 'native URL', source: 'owner_upload', url: 'https://bringatrailer.com/wp-content/uploads/2026/09/synthetic-clock.jpg' },
  { kind: 'existing source vocabulary', source: 'combat_archive', url: null },
])('qualifies the $kind import clock without dropping its photo or useful cache', async ({ source, url }) => {
  vi.stubEnv('TZ', 'UTC'); expect(new Date(`${day}T00:00:00Z`).getHours()).toBe(0);
  rows = [image('native-clock', { source, source_url: url, taken_at: `${day}T12:10:00Z` })];
  const before = structuredClone(rows);
  await draw();
  expect(visible()).toEqual([{ src: 'https://photos.test/native-clock.jpg', title: 'import clock 12:10 PM; capture time unknown' }]);
  expect(host.querySelector('[data-day-drawer] > div')!.textContent).toContain('IMPORTED PHOTO CAPTURE TIMES UNKNOWN');
  expect(host.querySelector('[data-day-drawer] > div')!.textContent).not.toContain('12:10');
  expect(host.textContent).toContain('PHOTOS 1'); expect(rows).toEqual(before);
  await close(); await draw(); expect(visible()[0].title).toBe('import clock 12:10 PM; capture time unknown'); expect(requests).toHaveLength(1);
});
it('does not combine an import clock and camera clock into a capture span', async () => {
  vi.stubEnv('TZ', 'UTC'); expect(new Date(`${day}T00:00:00Z`).getHours()).toBe(0);
  rows = [image('native-clock', { taken_at: `${day}T12:10:00Z` }), image('camera-clock', { source: 'owner_upload', taken_at: `${day}T12:40:00Z` })];
  await draw();
  expect(visible()).toEqual([{ src: 'https://photos.test/native-clock.jpg', title: 'import clock 12:10 PM; capture time unknown' },
    { src: 'https://photos.test/camera-clock.jpg', title: '12:40 PM' }]);
  const header = host.querySelector('[data-day-drawer] > div')!.textContent;
  expect(header).toContain('IMPORTED PHOTO CAPTURE TIMES UNKNOWN'); expect(header).not.toContain('SPAN');
  expect(header).not.toMatch(/12:10|12:40/); expect(host.textContent).toContain('PHOTOS 2'); expect(requests).toHaveLength(1);
});
it('keeps ordinary and explicitly foreign camera clocks and their capture span', async () => {
  vi.stubEnv('TZ', 'UTC'); expect(new Date(`${day}T00:00:00Z`).getHours()).toBe(0);
  rows = [image('foreign-camera', { source: 'owner_upload', source_url: 'https://notbringatrailer.com/wp-content/uploads/2026/09/synthetic.jpg', taken_at: `${day}T12:10:00Z` }),
    image('camera-clock', { source: 'owner_upload', taken_at: `${day}T12:40:00Z` })];
  await draw(); expect(visible().map(p => p.title)).toEqual(['12:10 PM', '12:40 PM']);
  expect(host.querySelector('[data-day-drawer] > div')!.textContent).toContain('12:10 PM–12:40 PM · 30M SPAN');
  expect(host.textContent).not.toContain('IMPORTED PHOTO CAPTURE TIMES UNKNOWN'); expect(requests).toHaveLength(1);
});
