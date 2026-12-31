// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { createClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ client: null as any, vehicleId: '' }));
const viewer = vi.hoisted(() => ({ loading: false, user: null as { id: string } | null }));
vi.mock('../../contexts/AuthContext', () => ({ useAuthContext: () => viewer }));
vi.mock('../../lib/supabase', () => ({ get supabase() { return fixture.client; } }));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({ vehicleId: fixture.vehicleId,
  vehicle: { id: fixture.vehicleId, year: 1972, make: 'Synthetic', model: 'Coupe' } }) }));
import VehiclePhotoLightbox, { openVehicleDay, openVehiclePhoto, openVehiclePhotoByUrl, VEHICLE_DAY_OPEN_EVENT } from './VehiclePhotoLightbox';

const at = '2026-09-12T10:25:00Z', date = '2026-09-12', clock = 'Sep 12, 2026, 10:25 AM';
type Photo = { id: string; image_url: string; taken_at: string | null; source: string | null; source_url?: string | null };
let root: Root, host: HTMLDivElement, serial = 0, rows: Photo[], calls: URL[];
const directFields = 'id,image_url,taken_at,source,is_duplicate,duplicate_of,is_external';
let fallbackRows: (Photo & { vehicle_id: string })[], deniedFallback: boolean, localDays: unknown[] | null;
let reply: ((url: URL) => Response | Promise<Response> | undefined) | null;
let frames: { text: string | null; photoParam: string | null }[];
const json = (body: unknown, total = Array.isArray(body) ? body.length : null) => new Response(JSON.stringify(body), {
  status: 200,
  headers: { 'Content-Type': 'application/json', ...(total == null ? {} : { 'Content-Range': `0-0/${total}` }) },
});
/** get_vehicle_days over this car's photos, on a car whose day is the UTC day. */
function photoDays() {
  const own = new Map([...rows, ...fallbackRows.filter(row => row.vehicle_id === fixture.vehicleId)].map(row => [row.id, row.taken_at]));
  const taken = [...own.values()].flatMap(time => time ? [time] : []).sort();
  return [...new Set(taken.map(time => time.slice(0, 10)))].map(day => {
    const times = taken.filter(time => time.startsWith(day));
    return { day, kind: 'photo', n: times.length, first_at: times[0], last_at: times[times.length - 1] };
  });
}
const photo = (name: string, source: string | null = 'bat_import', taken_at: string | null = at): Photo => ({
  id: `synthetic-${serial}-${name}`, image_url: `https://images.test/${serial}-${name}.jpg`, source, taken_at,
});
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.stubEnv('TZ', 'UTC'); expect(new Date('2026-09-12T00:00:00Z').getHours()).toBe(0);
  viewer.user = null; viewer.loading = false;
  fixture.vehicleId = `00000000-0000-4000-8000-${String(++serial).padStart(12, '0')}`;
  window.history.replaceState({}, '', `/vehicle/${fixture.vehicleId}`);
  rows = [photo('native')]; calls = []; fallbackRows = []; deniedFallback = false; localDays = null; reply = null; frames = [];
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Real network forbidden'); }));
  fixture.client = createClient('https://lightbox-clock.test', 'synthetic-anon', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: `synthetic-lightbox-${serial}` },
    global: { fetch: async (input, init) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      if (url.pathname === '/rest/v1/rpc/get_vehicle_days') return json(localDays ?? photoDays(), null);
      expect(init?.method ?? 'GET').toBe('GET'); calls.push(url);
      // A read that returns ai_scan_metadata goes through the view that strips withheld paths for untied viewers.
      expect(url.pathname).toBe(!url.searchParams.has('id') || (url.searchParams.get('select') ?? '').includes('ai_scan_metadata')
        ? '/rest/v1/vehicle_images_public' : '/rest/v1/vehicle_images');
      const special = reply?.(url); if (special) return (await special).clone();
      const fields = url.searchParams.get('select')!;
      if (fields === (url.searchParams.has('id') ? directFields : 'id,image_url,taken_at,source')) {
        if (url.searchParams.has('id')) {
          expect([...url.searchParams.keys()].sort()).toEqual(url.searchParams.has('vehicle_id') ? ['id', 'select', 'vehicle_id'] : ['id', 'select']);
          if (deniedFallback) return new Response(JSON.stringify({ code: '42501', message: 'Synthetic refused read' }), { status: 403, headers: { 'Content-Type': 'application/json' } });
          const selected = fallbackRows.filter(row => `eq.${row.id}` === url.searchParams.get('id') &&
            (!url.searchParams.has('vehicle_id') || `eq.${row.vehicle_id}` === url.searchParams.get('vehicle_id')));
          return json(selected.map(row => Object.fromEntries(fields.split(',').map(field => [field, row[field as keyof Photo]]))));
        }
        expect(Object.fromEntries(url.searchParams)).toEqual({ select: fields, vehicle_id: `eq.${fixture.vehicleId}`,
          is_duplicate: 'not.is.true', image_url: 'not.is.null', order: 'taken_at.asc.nullslast,created_at.asc.nullslast,position.asc.nullslast,id.asc',
          vehicle_image_gallery_eligible: 'eq.true', is_document: 'not.is.true', is_superseded: 'not.is.true',
          limit: '1000', offset: '0' });
        expect(new Headers(init?.headers).get('Prefer')).toContain('count=exact');
        // Return the existing projection only: source_url is intentionally unavailable to the viewer.
        return json(rows.map(row => Object.fromEntries(fields.split(',').map(field => [field, row[field as keyof Photo]]))));
      }
      expect(fields).toBe('ai_scan_metadata'); expect(url.searchParams.get('id')).toMatch(/^eq.synthetic-/);
      expect(Object.keys(Object.fromEntries(url.searchParams))).toEqual(['select', 'id']);
      return json([{ ai_scan_metadata: null }]);
    } },
  });
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount()); host.remove();
  expect(document.querySelector('[role="dialog"]')).toBeNull(); expect(globalThis.fetch).not.toHaveBeenCalled();
  vi.unstubAllGlobals(); vi.unstubAllEnvs();
});
const dialog = () => document.querySelector<HTMLElement>('[role="dialog"][aria-label="Photo viewer"]')!;
const view = () => ({ text: dialog().textContent,
  images: [...dialog().querySelectorAll('img')].map(img => img.getAttribute('src')),
  buttons: [...dialog().querySelectorAll('button')].map(button => ({ label: button.getAttribute('aria-label'), text: button.textContent })),
  original: dialog().querySelector('a')?.getAttribute('href'), photoParam: new URLSearchParams(window.location.search).get('photo') });
async function mount() { await act(async () => root.render(<React.Profiler id="lightbox" onRender={() => { frames.push({ text: document.querySelector('[role="dialog"]')?.textContent ?? null,
  photoParam: new URLSearchParams(window.location.search).get('photo') }); }}><VehiclePhotoLightbox /></React.Profiler>)); }
async function open(id = rows[0].id) { await mount(); await act(async () => openVehiclePhoto(id)); }
async function click(label: string) { await act(async () => dialog().querySelector<HTMLButtonElement>(`[aria-label="${label}"]`)!.click()); }
const expectedView = (row: Photo, clockText: string, sourceText: string, hasDay = true) => ({
  text: `1 / 1✕${clockText}SOURCE${sourceText}${hasDay ? `PART OF${date} — 1 PHOTO` : ''}VEHICLE1972 SYNTHETIC COUPEORIGINAL ↗`,
  images: [row.image_url, row.image_url], buttons: [{ label: 'Close photo viewer', text: '✕' }, ...(hasDay ? [{ label: null, text: `${date} — 1 PHOTO` }] : [])],
  original: row.image_url, photoParam: row.id,
});

it.each([
  { source: 'bat_import', label: 'BAT LISTING' },
  { source: 'BAT_IMPORT', label: 'BAT IMPORT' },
  { source: 'combat_archive', label: 'COMBAT ARCHIVE' }, // Preserve the existing canonical /bat/i vocabulary.
])('qualifies known native $source importer clock without changing the rest of the portal', async ({ source, label }) => {
  rows = [photo('native-vocabulary', source)]; const before = structuredClone(rows);
  await open(); expect(view()).toEqual(expectedView(rows[0], `IMPORT CLOCK${clock}Capture time unknown.`, label));
  expect(dialog().textContent).not.toContain('TAKEN'); expect(rows).toEqual(before); expect(calls).toHaveLength(2);
});
it('preserves the complete camera result and its existing two reads', async () => {
  rows = [photo('camera', 'user_upload')]; const before = structuredClone(rows);
  await open(); expect(view()).toEqual(expectedView(rows[0], `TAKEN${clock}`, 'OWNER UPLOAD'));
  expect(rows).toEqual(before); expect(calls).toHaveLength(2);
});
it('keeps native null-clock omission without fabricating an import or capture date', async () => {
  rows = [photo('native-null', 'bat_import', null)]; await open();
  expect(view()).toEqual(expectedView(rows[0], '', 'BAT LISTING', false)); expect(calls).toHaveLength(2);
});
it('does not expand URL-only-native attribution beyond the existing source-only index', async () => {
  rows = [{ ...photo('unavailable-native-url', 'external_import'), source_url: 'https://bringatrailer.com/wp-content/uploads/2026/09/synthetic.jpg' }];
  await open(); expect(view()).toEqual(expectedView(rows[0], `TAKEN${clock}`, 'IMPORT'));
  expect(calls).toHaveLength(2); expect(calls[0].searchParams.get('select')).not.toContain('source_url');
});
it('retains the existing unknown-source presentation without inferring a native clock', async () => {
  rows = [photo('unknown-source', null)]; await open();
  expect(dialog().textContent).toContain(`TAKEN${clock}`); expect(dialog().textContent).not.toMatch(/IMPORT CLOCK|Capture time unknown|SOURCE/);
  expect(calls).toHaveLength(2);
});
it('keeps id/URL opens, index and atoms caches useful across close and remount', async () => {
  rows = [photo('cached-camera', 'owner_upload')]; await open(); const first = view(); expect(calls).toHaveLength(2);
  await click('Close photo viewer'); expect(new URLSearchParams(window.location.search).has('photo')).toBe(false);
  await act(async () => root.render(null)); await mount(); await act(async () => openVehiclePhotoByUrl(rows[0].image_url));
  expect(view()).toEqual(first); expect(calls).toHaveLength(2);
});
it('preserves photo order/counter, arrows/keyboard, per-frame cache and native-null omission', async () => {
  rows = [photo('native'), photo('camera', 'owner_upload'), photo('no-clock', 'bat_import', null)];
  await open(); expect(dialog().textContent).toContain('1 / 3'); expect(calls).toHaveLength(2);
  await click('Next photo'); expect(dialog().textContent).toContain(`2 / 3✕TAKEN${clock}`); expect(calls).toHaveLength(3);
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true })));
  expect(dialog().textContent).toContain('3 / 3'); expect(dialog().textContent).not.toMatch(/TAKEN|IMPORT CLOCK|Capture time unknown/); expect(calls).toHaveLength(4);
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true })));
  expect(dialog().textContent).toContain(`TAKEN${clock}`); expect(calls).toHaveLength(4);
  await click('Previous photo'); expect(dialog().textContent).toContain(`IMPORT CLOCK${clock}Capture time unknown.`); expect(calls).toHaveLength(4);
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
  expect(dialog()).toBeNull(); expect(window.location.search).toBe('');
});
it('keeps the existing raw-day navigation and count for native and camera rows', async () => {
  rows = [photo('native'), photo('camera', 'owner_upload')]; const received: string[] = [];
  const listener = (event: Event) => received.push((event as CustomEvent).detail.date);
  window.addEventListener(VEHICLE_DAY_OPEN_EVENT, listener);
  try {
    await open(); const button = [...dialog().querySelectorAll('button')].find(b => b.textContent === `${date} — 2 PHOTOS`)!;
    await act(async () => button.click()); expect(received).toEqual([date]); expect(dialog()).toBeNull(); expect(calls).toHaveLength(2);
    await act(async () => openVehicleDay('2026-09-13')); expect(received).toEqual([date, '2026-09-13']);
  } finally { window.removeEventListener(VEHICLE_DAY_OPEN_EVENT, listener); }
});


const fallbackQuery = () => calls.find(url => url.searchParams.get('select') === directFields && url.searchParams.has('id'))!;
const atomsFor = (id: string) => calls.filter(url => url.searchParams.get('select') === 'ai_scan_metadata' && url.searchParams.get('id') === `eq.${id}`);
const foreignVehicle = '00000000-0000-4000-8000-999999999999';
it('subject-binding retains an own missing-index fallback with the same entire result and three requests', async () => {
  const own = { ...photo('own-fallback', 'user_upload'), vehicle_id: fixture.vehicleId }; rows = []; fallbackRows = [own];
  const before = structuredClone(fallbackRows); await open(own.id);
  expect(view()).toEqual(expectedView(own, `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(3);
  expect(fallbackQuery().searchParams.get('id')).toBe(`eq.${own.id}`); expect(atomsFor(own.id)).toHaveLength(1);
  expect(fallbackRows).toEqual(before);
});
it('names the day where the car was, not the UTC date of the photo', async () => {
  rows = [photo('evening', 'user_upload', '2026-09-13T02:15:00Z')];
  localDays = [{ day: date, kind: 'photo', n: 24, first_at: `${date}T17:00:00Z`, last_at: '2026-09-13T05:00:00Z' }];
  await open(); const button = [...dialog().querySelectorAll('button')].find(b => b.textContent === `${date} — 24 PHOTOS`)!;
  const opened = vi.fn(); window.addEventListener(VEHICLE_DAY_OPEN_EVENT, opened);
  try { await act(async () => button.click()); expect((opened.mock.calls[0][0] as CustomEvent).detail).toEqual({ date }); }
  finally { window.removeEventListener(VEHICLE_DAY_OPEN_EVENT, opened); }
});
it('subject-binding refuses an independently readable foreign fallback before portal, atoms or current index admission', async () => {
  const foreign = { ...photo('foreign-fallback', 'user_upload'), vehicle_id: foreignVehicle }; rows = []; fallbackRows = [foreign];
  await open(foreign.id);
  expectReadStatus('No photo available in this read.'); expect(atomsFor(foreign.id)).toHaveLength(0); expect(calls).toHaveLength(2);
  expect(fallbackQuery().searchParams.get('vehicle_id')).toBe(`eq.${fixture.vehicleId}`);
  expect(fallbackQuery().searchParams.get('id')).toBe(`eq.${foreign.id}`);
});
it('subject-binding keeps preexisting refused foreign fallback absent with two requests and no atoms', async () => {
  const foreign = { ...photo('refused-foreign', 'user_upload'), vehicle_id: foreignVehicle }; rows = []; fallbackRows = [foreign]; deniedFallback = true;
  await open(foreign.id); expectReadStatus('Photo could not be read.'); expect(calls).toHaveLength(2); expect(atomsFor(foreign.id)).toHaveLength(0);
});
it('subject-binding preserves a successful missing fallback without fabricating a viewer or atoms', async () => {
  rows = []; await open(`synthetic-${serial}-missing`); expectReadStatus('No photo available in this read.'); expect(calls).toHaveLength(2);
  expect(calls.some(url => url.searchParams.get('select') === 'ai_scan_metadata')).toBe(false);
});
it('subject-binding prevents foreign cache contamination from changing the later own-photo counter and day count', async () => {
  const own = photo('own-index', 'user_upload'), foreign = { ...photo('foreign-cache', 'user_upload'), vehicle_id: foreignVehicle };
  rows = [own]; fallbackRows = [foreign];
  await open(foreign.id); await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
  await open(own.id); expect(view()).toEqual(expectedView(own, `TAKEN${clock}`, 'OWNER UPLOAD'));
  expect(atomsFor(foreign.id)).toHaveLength(0); expect(calls).toHaveLength(3);
  await click('Close photo viewer'); await act(async () => root.render(null)); await mount();
  await act(async () => openVehiclePhotoByUrl(own.image_url)); expect(view()).toEqual(expectedView(own, `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(3);
});


const indexRead = (url: URL) => url.searchParams.get('select') === 'id,image_url,taken_at,source' && !url.searchParams.has('id');
const fallbackRead = (url: URL) => url.searchParams.get('select') === directFields && url.searchParams.has('id');
const privateMessage = 'synthetic-private-read-message';
const unavailable = () => new Response(JSON.stringify({ code: '42501', message: privateMessage }), { status: 403, headers: { 'Content-Type': 'application/json' } });
function deferred() { let resolve!: (value: Response) => void; return { promise: new Promise<Response>(done => { resolve = done; }), resolve }; }
function expectReadStatus(text: string) {
  expect(dialog()?.querySelector('[role="status"]')?.textContent).toBe(text);
  expect(dialog().querySelectorAll('img')).toHaveLength(0); expect(dialog().querySelector('a')).toBeNull();
  expect(dialog().textContent).not.toMatch(/TAKEN|IMPORT CLOCK|SOURCE|PART OF|VEHICLE|not found|does not exist|denied/i);
  expect(dialog().textContent).not.toContain(privateMessage); expect(dialog().querySelector('[aria-label="Close photo viewer"]')).not.toBeNull();
}
async function escape() { await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))); }
const oneDay = [{ day: date, kind: 'photo', n: 1, first_at: at, last_at: at }];
const pendingText = 'Reading photo…', errorText = 'Photo could not be read.', emptyText = 'No photo available in this read.';
it.each(['index', 'fallback', 'empty', 'malformed-index', 'malformed-fallback'])('read-status makes settled %s explicit without fabricating evidence and close clears the param', async kind => {
  const target = photo('read-status-target', 'user_upload'); rows = [];
  reply = url => kind === 'index' && indexRead(url) ? unavailable() : kind === 'fallback' && fallbackRead(url) ? unavailable()
    : kind === 'malformed-index' && indexRead(url) ? json(null) : kind === 'malformed-fallback' && fallbackRead(url) ? json({ unsupported: true }) : undefined;
  await open(target.id); expectReadStatus(kind === 'empty' ? emptyText : errorText);
  expect(calls).toHaveLength(kind.includes('index') ? 1 : 2); expect(atomsFor(target.id)).toHaveLength(0);
  expect(new URLSearchParams(window.location.search).get('photo')).toBe(target.id);
  await click('Close photo viewer'); expect(dialog()).toBeNull(); expect(window.location.search).toBe('');
});
it.each(['index', 'fallback'])('read-status keeps deferred %s pending until the existing read settles successfully', async phase => {
  const target = photo('deferred', 'user_upload'), pending = deferred(); rows = []; localDays = oneDay;
  reply = url => (phase === 'index' ? indexRead(url) : fallbackRead(url)) ? pending.promise : undefined;
  await open(target.id); expectReadStatus(pendingText); expect(calls).toHaveLength(phase === 'index' ? 1 : 2);
  await act(async () => pending.resolve(json([target])));
  expect(view()).toEqual(expectedView(target, `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(phase === 'index' ? 2 : 3);
});
it.each(['index', 'fallback'])('read-status ignores a late old-target %s refusal after a new known photo is selected', async phase => {
  const old = photo('old-target', 'user_upload'), next = photo('new-target', 'user_upload'), pending = deferred(); rows = [];
  fallbackRows = [{ ...next, vehicle_id: fixture.vehicleId }]; let indexAttempts = 0;
  reply = url => phase === 'index' && indexRead(url) ? (++indexAttempts === 1 ? pending.promise : json([next]))
    : phase === 'fallback' && fallbackRead(url) && url.searchParams.get('id') === `eq.${old.id}` ? pending.promise : undefined;
  await open(old.id); await open(next.id); const known = view(); expect(known).toEqual(expectedView(next, `TAKEN${clock}`, 'OWNER UPLOAD'));
  const count = calls.length; await act(async () => pending.resolve(unavailable())); expect(view()).toEqual(known); expect(calls).toHaveLength(count);
});
it.each(['index', 'fallback'])('read-status ignores late %s refusal after close', async phase => {
  const pending = deferred(); rows = []; reply = url => (phase === 'index' ? indexRead(url) : fallbackRead(url)) ? pending.promise : undefined;
  await open(`synthetic-${serial}-closed-pending`); await escape(); expect(window.location.search).toBe(''); const count = calls.length;
  await act(async () => pending.resolve(unavailable())); expect(dialog()).toBeNull(); expect(calls).toHaveLength(count);
});
it.each(['index-error', 'fallback-error', 'empty'])('read-status preserves existing explicit reopen recovery for %s without caching a failure or adding retry', async kind => {
  const target = photo('recovered', 'user_upload'); rows = kind === 'index-error' ? [target] : [];
  reply = url => kind === 'index-error' && indexRead(url) || kind === 'fallback-error' && fallbackRead(url) ? unavailable() : undefined;
  await open(target.id); expect(calls).toHaveLength(kind === 'index-error' ? 1 : 2); await escape();
  reply = null; fallbackRows = [{ ...target, vehicle_id: fixture.vehicleId }]; await open(target.id);
  expect(view()).toEqual(expectedView(target, `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(kind === 'index-error' ? 3 : 4);
});
it('read-status withholds old-target terminal error from the first committed new pending frame', async () => {
  rows = []; localDays = oneDay; reply = url => indexRead(url) ? unavailable() : undefined; await open(photo('old-error').id);
  const target = photo('new-pending', 'user_upload'), pending = deferred(); reply = url => indexRead(url) ? pending.promise : undefined;
  const start = frames.length; await open(target.id);
  expect(frames.slice(start).find(frame => frame.photoParam === target.id)?.text ?? '').toContain(pendingText); expectReadStatus(pendingText);
  await act(async () => pending.resolve(json([target]))); expect(view()).toEqual(expectedView(target, `TAKEN${clock}`, 'OWNER UPLOAD'));
});
it('read-status binds an explicit same-id reopen to its fresh pending request in the first commit', async () => {
  const target = photo('same-id', 'user_upload'), pending = deferred(); rows = [target]; reply = url => indexRead(url) ? unavailable() : undefined;
  await open(target.id); await escape(); reply = url => indexRead(url) ? pending.promise : undefined; const start = frames.length; await open(target.id);
  expect(frames.slice(start).find(frame => frame.photoParam === target.id)?.text ?? '').toContain(pendingText); expectReadStatus(pendingText);
  await act(async () => pending.resolve(json([target]))); expect(view()).toEqual(expectedView(target, `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(3);
});
it('read-status does not carry a former vehicle error into the current vehicle pending frame', async () => {
  rows = []; reply = url => indexRead(url) ? unavailable() : undefined; await open(photo('vehicle-switch').id);
  fixture.vehicleId = `00000000-0000-4000-8001-${String(serial).padStart(12, '0')}`;
  const pending = deferred(); reply = url => indexRead(url) ? pending.promise : undefined; const start = frames.length; await mount();
  expect(frames[start]?.text ?? '').toContain(pendingText); expectReadStatus(pendingText);
  await act(async () => pending.resolve(unavailable())); expectReadStatus(errorText); expect(calls).toHaveLength(2);
});
it.each(['pending', 'unavailable'])('read-status preserves the exact raw-URL minimal viewer while its index is %s', async phase => {
  const url = `https://images.test/${serial}-raw-url.jpg`, pending = deferred(); rows = [];
  reply = request => indexRead(request) ? phase === 'pending' ? pending.promise : unavailable() : undefined;
  await mount(); await act(async () => openVehiclePhotoByUrl(url));
  const expected = { text: '✕VEHICLE1972 SYNTHETIC COUPEORIGINAL ↗', images: [url, url], buttons: [{ label: 'Close photo viewer', text: '✕' }], original: url, photoParam: null };
  expect(view()).toEqual(expected); expect(calls).toHaveLength(1);
  if (phase === 'pending') { await act(async () => pending.resolve(json([]))); expect(view()).toEqual(expected); expect(calls).toHaveLength(1); }
});
it('read-status retains a fresh URL-open resolved to a known photo with exact two-request demand', async () => {
  rows = [photo('known-url', 'user_upload')]; await mount(); await act(async () => openVehiclePhotoByUrl(rows[0].image_url));
  expect(view()).toEqual(expectedView(rows[0], `TAKEN${clock}`, 'OWNER UPLOAD')); expect(calls).toHaveLength(2);
});

const offsetOf = (url: URL) => Number(url.searchParams.get('offset'));
const pageReply = (data: Photo[], cap: number) => (url: URL) => {
  if (!indexRead(url)) return;
  const offset = offsetOf(url);
  return json(data.slice(offset, offset + cap), data.length);
};

it('opens a later capture in its full gallery, moves across both REST boundaries and retains the day', async () => {
  rows = Array.from({ length: 2157 }, (_, i) => photo(String(i).padStart(4, '0'), 'library_recovery', i < 2000 ? at : null));
  reply = pageReply(rows, 1000);
  await open(rows[1000].id);
  expect(view().text).toContain('1001 / 2157');
  expect(view().text).toContain(date + ' — 2000 PHOTOS');
  expect(view().original).toBe(rows[1000].image_url);
  expect(calls.filter(indexRead).map(offsetOf).sort((a,b) => a-b)).toEqual([0, 1000, 2000]);
  expect(calls.some(fallbackRead)).toBe(false);
  await click('Previous photo');
  expect(view().photoParam).toBe(rows[999].id);
  await click('Next photo');
  expect(view().photoParam).toBe(rows[1000].id);
  await click('Next photo');
  expect(view().photoParam).toBe(rows[1001].id);
  await act(async () => openVehiclePhotoByUrl(rows[1999].image_url));
  expect(view().photoParam).toBe(rows[1999].id);
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true })));
  expect(view().original).toBe(rows[2000].image_url);
  expect(view().text).toContain('2001 / 2157');
  expect(view().text).not.toContain('PART OF');
  expect(calls.filter(indexRead)).toHaveLength(3);
  expect(atomsFor(rows[1000].id)).toHaveLength(1);
});

it('does not present a pending first page as the last capture or day total', async () => {
  const wait = deferred();
  rows = [photo('a'), photo('b'), photo('c')];
  reply = url => indexRead(url) ? offsetOf(url) ? wait.promise : json(rows.slice(0, 2), 3) : undefined;
  await open(rows[1].id);
  expect(view().original).toBe(rows[1].image_url);
  expect(view().text).toContain('Reading more photos');
  expect(view().text).not.toMatch(/2 \/ 2|PART OF/);
  expect(atomsFor(rows[1].id)).toHaveLength(1);
  await act(async () => wait.resolve(json([rows[2]])));
  expect(view().text).toContain('2 / 3');
  expect(view().text).toContain(date + ' — 3 PHOTOS');
  await click('Next photo');
  expect(view().original).toBe(rows[2].image_url);
});

it.each(['refused', 'overlap', 'short'])('keeps a cited photo but refuses to skip a %s page, then retries cleanly', async problem => {
  rows = [photo('a'), photo('b'), photo('c'), photo('d'), photo('e')];
  const target = rows[4];
  fallbackRows = [{ ...target, vehicle_id: fixture.vehicleId }];
  const page = pageReply(rows, 2);
  reply = url => indexRead(url) && offsetOf(url) === 2 ?
    problem === 'refused' ? unavailable() : problem === 'overlap' ? json([rows[1],rows[2]]) : json([]) : page(url);
  await open(target.id);
  expect(view().original).toBe(target.image_url);
  expect(view().text).toContain('Photo sequence incomplete');
  expect(view().text).not.toMatch(/\d+ \/ \d+|PART OF|synthetic-private/);
  expect(dialog().querySelector('[aria-label="Previous photo"]')).toBeNull();
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true })));
  expect(view().photoParam).toBe(target.id);
  reply = page;
  const retry = Array.from(dialog().querySelectorAll('button')).find(b => b.textContent === 'Retry');
  expect(retry).toBeTruthy();
  await act(async () => retry!.click());
  expect(view().text).toContain('5 / 5');
  await click('Previous photo');
  expect(view().photoParam).toBe(rows[3].id);
  expect(calls.filter(indexRead).filter(r => offsetOf(r) === 0)).toHaveLength(2);
});

it('does not insert an individually readable citation into the vehicle gallery or its cache', async () => {
  const separate = photo('cited');
  rows = [photo('a'), photo('b')];
  fallbackRows = [{ ...separate, vehicle_id: fixture.vehicleId }];
  await open(separate.id);
  expect(view().original).toBe(separate.image_url);
  expect(view().text).not.toMatch(/\d+ \/ \d+|PART OF/);
  expect(dialog().querySelector('[aria-label="Next photo"]')).toBeNull();
  await act(async () => openVehiclePhoto(rows[0].id));
  expect(view().text).toContain('1 / 2');
  await click('Next photo');
  expect(view().photoParam).toBe(rows[1].id);
  expect(calls.filter(indexRead)).toHaveLength(1);
});

it('swipes between adjacent captures without navigating on pinch, vertical motion or a cancelled drag', async () => {
  rows = [photo('a'), photo('b'), photo('c')];
  await open(rows[1].id);
  const surface = dialog().querySelector('.vp-photo-stage')!;
  const point = (clientX: number, clientY: number, identifier = 1) => ({ clientX, clientY, identifier });
  const drag = async (x: number, y: number, mode: 'single' | 'pinch' | 'cancel' = 'single') => {
    await act(async () => {
      const touch = (type: string, touches: object[], changedTouches: object[] = []) =>
        surface.dispatchEvent(Object.assign(new Event(type, { bubbles: true }), { touches, changedTouches }));
      touch('touchstart', [point(180, 90)]);
      if (mode === 'pinch') touch('touchstart', [point(180, 90), point(200, 125, 2)]);
      if (mode === 'cancel') touch('touchcancel', []);
      touch('touchend', [], [point(x, y)]);
    });
  };
  await drag(90, 90, 'pinch');
  await drag(90, 90, 'cancel');
  await drag(120, 185);
  await drag(146, 90);
  expect(view().photoParam).toBe(rows[1].id);
  await drag(98, 91);
  expect(view().photoParam).toBe(rows[2].id);
  await drag(98, 91);
  expect(view().photoParam).toBe(rows[2].id);
  await drag(257, 99);
  expect(view().photoParam).toBe(rows[1].id);
  expect(calls.filter(indexRead)).toHaveLength(1);
});

it('waits for the viewer and discards a pending page when the viewer changes', async () => {
  const wait = deferred();
  const old = photo('private-old', 'iphoto');
  const current = { ...old, image_url: photo('visible-now').image_url, source: 'bat_import' };
  let first = true;
  reply = url => {
    if (!indexRead(url)) return;
    if (offsetOf(url)) return wait.promise;
    if (first) { first = false; return json([old], 2); }
    return json([current]);
  };
  viewer.loading = true;
  await open(old.id);
  expectReadStatus(pendingText);
  expect(calls).toHaveLength(0);
  viewer.loading = false;
  viewer.user = { id: 'one-viewer' };
  await mount();
  expect(view().original).toBe(old.image_url);
  expect(view().text).toContain('Reading more photos');
  viewer.user = null;
  await mount();
  expect(view().original).toBe(current.image_url);
  await act(async () => wait.resolve(json([photo('late')])));
  expect(view().original).toBe(current.image_url);
  expect(view().text).toContain('1 / 1');
  expect(view().text).not.toContain('OWNER ARCHIVE');
  expect(atomsFor(old.id)).toHaveLength(2);
});

it('steps past repeats of one listing URL but returns to the exact citation across pages', async () => {
  const first = photo('one', 'bat_import', null);
  const a = photo('two', 'bat_import', null);
  const b = { ...a, id: photo('cited').id };
  const last = photo('third', 'bat_import', null);
  rows = [first, a, last, b];
  reply = pageReply(rows, 2);
  await open(b.id);
  expect(view().text).toContain('2 / 3');
  expect(view().text).toContain('2 records share this URL');
  expect(view().text).not.toMatch(/TAKEN|IMPORT CLOCK/);
  expect(view().photoParam).toBe(b.id);
  expect(atomsFor(b.id)).toHaveLength(1);
  expect(atomsFor(a.id)).toHaveLength(0);
  await click('Next photo');
  expect(view().photoParam).toBe(last.id);
  expect(view().text).not.toContain('records share');
  await click('Previous photo');
  expect(view().photoParam).toBe(b.id);
  await click('Previous photo');
  expect(view().photoParam).toBe(first.id);
  await click('Next photo');
  expect(view().photoParam).toBe(b.id);
  await open(a.id);
  expect(view().photoParam).toBe(a.id);
  expect(atomsFor(a.id)).toHaveLength(1);
  expect(calls.filter(indexRead)).toHaveLength(2);
});

it('preserves differing source, stamp and query strings and never groups personal captures', async () => {
  const a = photo('listing');
  rows = [
    a, { ...a, id: 'synthetic-query', image_url: a.image_url + '?crop=1' },
    { ...a, id: 'synthetic-other', source: 'external_import' },
    { ...a, id: 'synthetic-later', taken_at: '2026-09-12T10:26:00Z' },
    { ...a, id: 'synthetic-phone1', source: 'capture_relay_ios' },
    { ...a, id: 'synthetic-phone2', source: 'capture_relay_ios' },
  ];
  await open();
  expect(view().text).toContain('1 / 6');
  for (const row of rows.slice(1)) {
    await click('Next photo');
    expect(view().photoParam).toBe(row.id);
    expect(view().text).not.toContain('records share');
  }
});

it('lets a failed display image reload without a new index read or a change of citation', async () => {
  rows.push(photo('second'));
  await open();
  const fail = async () => {
    const full = dialog().querySelector<HTMLImageElement>('img:not([aria-hidden])')!;
    await act(async () => { full.dispatchEvent(new Event('error')); });
  };
  await fail();
  expect(dialog().querySelector('[role="status"]')?.textContent).toBe('Image didn’t load.');
  expect(view()).toMatchObject({ photoParam: rows[0].id, original: rows[0].image_url });
  const button = [...dialog().querySelectorAll('button')].find(b => b.textContent === 'Reload image')!;
  await act(async () => button.click());
  expect(dialog().querySelector('[role="status"]')).toBeNull();
  expect(view().images).toContain(rows[0].image_url);
  expect(calls).toHaveLength(2);
  await fail();
  await click('Next photo');
  expect(dialog().querySelector('[role="status"]')).toBeNull();
  expect(view()).toMatchObject({ photoParam: rows[1].id, original: rows[1].image_url });
  expect(calls).toHaveLength(3);
});

const retired = (kept: Photo) => ({
  ...kept, id: photo('retired').id, vehicle_id: fixture.vehicleId,
  is_duplicate: true, is_external: true, duplicate_of: kept.id,
});

it.each(['bat_import', 'external_import'])('restores a retired %s citation and its own readings between its neighbors', async source => {
  const kept = photo('kept', source, source === 'bat_import' ? null : at);
  const old = retired(kept);
  rows = [photo('a'), kept, photo('c')];
  fallbackRows = [old];
  await open(old.id);
  expect(view().text).toContain('2 / 3');
  expect(view().text).not.toContain('records share');
  expect(view().original).toBe(kept.image_url);
  expect(view().photoParam).toBe(old.id);
  await click('Next photo');
  expect(view().photoParam).toBe(rows[2].id);
  await click('Previous photo');
  expect(view().photoParam).toBe(old.id);
  await click('Previous photo');
  expect(view().photoParam).toBe(rows[0].id);
  await click('Next photo');
  expect(view().photoParam).toBe(old.id);
  expect(atomsFor(kept.id)).toHaveLength(0);
  expect(atomsFor(old.id)).toHaveLength(1);
  expect(calls.filter(fallbackRead)).toHaveLength(3);
  expect(calls.filter(indexRead)).toHaveLength(1);
  // A new visit through the gallery lands on its own row, without the older citation.
  await act(async () => openVehiclePhoto(rows[0].id));
  await click('Next photo');
  expect(view().photoParam).toBe(kept.id);
  expect(atomsFor(kept.id)).toHaveLength(1);
});

it.each([
  ['unmarked', { is_duplicate: false }],
  ['not external', { is_external: false }],
  ['absent target', { duplicate_of: 'missing' }],
  ['different source', { source: 'external_import' }],
  ['different clock', { taken_at: null }],
  ['different URL', { image_url: 'https://images.test/kept.jpg?q=1' }],
  ['personal capture', {}],
  ['storage path', {}],
] as const)('leaves a separate direct photo alone for %s', async (reason, change) => {
  const kept = { ...photo('kept', reason === 'personal capture' ? 'user_upload' : 'bat_import'),
    image_url: reason === 'storage path' ? '/kept.jpg' : 'https://images.test/kept.jpg' };
  const old = { ...retired(kept), ...change };
  rows = [photo('a'), kept, photo('c')];
  fallbackRows = [old];
  await open(old.id);
  expect(view().original).toBe(old.image_url);
  expect(view().text).not.toMatch(/\d+ \/ \d+|PART OF/);
  expect(dialog().querySelector('[aria-label="Next photo"]')).toBeNull();
  expect(dialog().querySelector('[aria-label="Previous photo"]')).toBeNull();
  expect(atomsFor(kept.id)).toHaveLength(0);
});

it('does not navigate on a retained match in an incomplete gallery', async () => {
  rows = [photo('a'), photo('kept'), photo('c')];
  const old = retired(rows[1]);
  fallbackRows = [old];
  const page = pageReply(rows, 2);
  reply = url => indexRead(url) && offsetOf(url) === 2 ? unavailable() : page(url);
  await open(old.id);
  expect(view().original).toBe(old.image_url);
  expect(view().text).toContain('Photo sequence incomplete');
  expect(dialog().querySelector('[aria-label="Previous photo"]')).toBeNull();
});

it('does not restore a link from another viewer even with the same gallery', async () => {
  rows = [photo('a'), photo('kept'), photo('c')];
  const old = retired(rows[1]);
  fallbackRows = [old];
  viewer.user = { id: 'one-viewer' };
  await open(old.id);
  expect(view().text).toContain('2 / 3');
  await click('Next photo');
  viewer.user = null;
  fallbackRows = [];
  await mount();
  await click('Previous photo');
  expect(view().photoParam).toBe(rows[1].id);
  expect(calls.filter(fallbackRead)).toHaveLength(1);
});
