// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { createClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ client: null as any, current: null as any }));
vi.mock('../../lib/supabase', () => ({ get supabase() { return fixture.client; } }));
vi.mock('../../pages/vehicle-profile/VehicleProfileContext', () => ({ useVehicleProfile: () => fixture.current }));
vi.mock('../../hooks/useIsMobile', () => ({ useIsMobile: () => true }));
vi.mock('../image/MobileImageGallery', () => ({ __esModule: true, default: () => null }));
vi.mock('../../pages/vehicle-profile/VehiclePhotoLightbox', () => ({ openVehiclePhoto: () => { throw Error('Unexpected photo open'); }, openVehiclePhotoByUrl: () => { throw Error('Unexpected URL open'); } }));
vi.mock('../popups/PopupStack', async () => { const { createContext } = await import('react'); return { PopupStackContext: createContext(null) }; });
vi.mock('../popups/MakePopup', () => ({ MakePopup: () => null }));
vi.mock('../popups/ModelPopup', () => ({ ModelPopup: () => null }));
vi.mock('../popups/SourcePopup', () => ({ SourcePopup: () => null }));
import VehicleHeroImage from '../../pages/vehicle-profile/VehicleHeroImage';
import { BadgePortal } from './BadgePortal';

type Purpose = 'count' | 'preview' | 'details' | 'stored';
type Read = { purpose: Purpose; filters: URLSearchParams; resolve: (response: Response) => void; reject: (reason: Error) => void };
let root: Root, host: HTMLDivElement, reads: Read[], serial = 0, year: number, source: string;
const privateMessage = 'Synthetic private badge read refused';
const panel = () => host.querySelector<HTMLElement>('div[style*="z-index: 500"]');
function Location() { const loc = useLocation(); return <output data-location>{loc.pathname + loc.search}</output>; }
async function draw(sourceMode = false) {
  await act(async () => root.render(<MemoryRouter><>{sourceMode ? <BadgePortal dimension="source" value={source} label="SYNTHETIC SOURCE" /> : <VehicleHeroImage />}<Location /></></MemoryRouter>));
}
async function remount(sourceMode = false) { await act(async () => root.render(null)); await draw(sourceMode); }
function badge(sourceMode = false) { return [...host.querySelectorAll<HTMLElement>('[role="button"]')].find(node => node.firstChild?.textContent === (sourceMode ? 'SYNTHETIC SOURCE' : String(year)))!; }
async function click(sourceMode = false) { await act(async () => badge(sourceMode).dispatchEvent(new MouseEvent('click', { bubbles: true }))); }
function graph(start = 0) { expect(reads.slice(start).map(read => read.purpose).sort()).toEqual(['count', 'preview']); }
function payload(purpose: Purpose, sourceMode: boolean) {
  if (purpose === 'preview') return [{ id: 'synthetic-preview', year, make: 'Ford', model: 'Coupe', primary_image_url: 'https://images.test/badge.jpg', sale_price: 10000 }];
  return [
    { make: 'Ford', sale_price: 10000, year: sourceMode ? 1970 : year, mileage: 0, vin: 'SYNTHETICVIN', primary_image_url: 'https://images.test/badge.jpg', canonical_body_style: 'Coupe' },
    { make: 'Ford', sale_price: 20000, year: sourceMode ? 1980 : year, mileage: 12000, vin: '', primary_image_url: null, canonical_body_style: null },
    { make: 'Chevrolet', sale_price: null, year, mileage: 0, vin: null, primary_image_url: null, canonical_body_style: 'Coupe' },
  ];
}
interface Answer {
  failed?: Purpose;
  rejected?: boolean;
  empty?: boolean;
  start?: number;
  sourceMode?: boolean;
  total?: number;
  photos?: number;
  detailCount?: number;
  rowsReturned?: number;
  omit?: Purpose;
}
async function settle({ failed, rejected = false, empty = false, start = 0, sourceMode = false, total = 3, photos = 1, detailCount = total, rowsReturned, omit }: Answer = {}) {
  if (empty) total = photos = 0;
  graph(start);
  function answer(read: Read) {
    if (read.purpose === failed && rejected) { read.reject(new Error(privateMessage)); return; }
    const error = read.purpose === failed, status = error ? 403 : 200;
    const count = read.purpose === 'count' ? total : read.purpose === 'preview' ? photos : detailCount;
    const head = read.purpose === 'count';
    const rows = head || !count ? [] : read.purpose === 'preview'
      ? Array.from({ length: Math.min(6, photos) }, (_, i) => ({ ...payload('preview', false)[0], id: i ? 'vehicle-' + i : 'synthetic-preview' }))
      : Array.from({ length: rowsReturned ?? Math.min(total, count) }, (_, i) => payload('details', sourceMode)[i % 3]);
    const headers = new Headers({ 'Content-Type': 'application/json' });
    if (omit !== read.purpose) headers.set('Content-Range', (rows.length ? '0-' + (rows.length - 1) : '*') + '/' + count);
    read.resolve(new Response(head ? null : JSON.stringify(error ? { code: '42501', message: privateMessage } : rows),
      { status, statusText: error ? 'Forbidden' : 'OK', headers }));
  }
  await act(async () => { reads.slice(start).forEach(answer); });
  if (reads.length > start + 2) {
    expect(reads.slice(start + 2).map(r => r.purpose)).toEqual(['details']);
    expect(reads[start + 2].filters.get('limit')).toEqual(String(total));
    await act(async () => { answer(reads[start + 2]); });
  }
}
function unavailable(sourceMode = false) {
  expect(panel()).not.toBeNull(); expect(panel()!.firstElementChild!.textContent).toBe(`${sourceMode ? 'SYNTHETIC SOURCE' : year}UNAVAILABLE`); expect(panel()!.textContent).toContain('Badge details unavailable.');
  expect(panel()!.textContent).not.toMatch(/\d[\d,.]* VEHICLES|NO PREVIEW AVAILABLE|YEARS|TOP MAKES|FILL RATE|Ford|Chevrolet|VIEW IN FEED|BROWSE MODEL/);
  expect(panel()!.querySelectorAll('a,img')).toHaveLength(0); expect(host.textContent).not.toContain(privateMessage);
}
const full = () => `${year}3 VEHICLESYEARS${year}Ford2Chevrolet11 with a photo URL · 1 previewPublic vehicle and photo counts update separately.${year} Ford CoupeVIEW IN FEED →`;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true; reads = []; year = 1990 + ++serial; source = `synthetic-badge-source-${serial}`;
  fixture.current = { vehicleId: 'synthetic-badge-hero', leadImageUrl: null, heroMeta: null, vehicle: Object.freeze({ id: 'synthetic-badge-hero', year, make: 'Synthetic', model: 'Specimen' }) };
  vi.stubGlobal('fetch', vi.fn(() => { throw Error('Real network forbidden'); }));
  fixture.client = createClient('https://badge-depth.test', 'synthetic-anon', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: `synthetic-badge-depth-${serial}` },
    global: { fetch: async (input, init) => {
      const url = new URL(input instanceof Request ? input.url : String(input)), q = url.searchParams, select = q.get('select'), sourceMode = q.has('platform_source');
      if (url.pathname === '/rest/v1/popup_make_stats') {
        expect(init?.method ?? 'GET').toBe('GET');
        expect([...q]).toEqual([['select', 'total,computed_at'], ['make', 'eq.Make ' + serial], ['computed_at', 'not.is.null']]);
        return new Promise<Response>((resolve, reject) => reads.push({ purpose: 'stored', filters: q, resolve, reject }));
      }
      expect(url.pathname).toBe('/rest/v1/vehicles'); expect(init?.method ?? 'GET').toBe(select === 'id' ? 'HEAD' : 'GET');
      expect(new Headers(init?.headers).get('prefer')).toBe('count=exact');
      const model = q.has('model'), spec = q.has('canonical_body_style') || q.has('transmission');
      const population = spec
        ? [...(q.has('canonical_body_style') ? [['canonical_body_style', 'eq.COUPE']] : [['transmission', 'eq.Automatic']]), ['make', 'eq.Ford'], ['model', 'eq.Specimen']]
        : model
          ? [['model', 'eq.Specimen'], ['make', reads.length < 2 ? 'eq.Ford' : 'eq.Dodge']]
          : [[sourceMode ? 'platform_source' : 'year', 'eq.' + (sourceMode ? source : year)]];
      const base = [['select', select], ['is_public', 'eq.true'], ['deleted_at', 'is.null'], ['or', '(listing_kind.is.null,listing_kind.neq.non_vehicle_item)'],
        ...population];
      let purpose: Purpose;
      if (select === 'id') { purpose = 'count'; expect([...q]).toEqual(base); }
      else if (select === 'id,year,make,model,primary_image_url') {
        purpose = 'preview';
        expect([...q]).toEqual([...base, ['primary_image_url', 'not.is.null'], ['primary_image_url', 'neq.'], ['order', 'created_at.desc.nullslast,id.asc'], ['limit', '6']]);
      } else {
        expect(select).toBe(sourceMode ? 'year,make,sale_price,mileage,vin,primary_image_url,canonical_body_style' : 'year,make');
        purpose = 'details'; expect([...q.keys()].at(-1)).toBe('limit'); expect([...q].slice(0, -1)).toEqual(base);
      }
      return new Promise<Response>((resolve, reject) => reads.push({ purpose, filters: q, resolve, reject }));
    } },
  });
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); expect(globalThis.fetch).not.toHaveBeenCalled(); vi.useRealTimers(); vi.unstubAllGlobals(); });

it.each(['count', 'preview', 'details'] as const)('refuses a complete-looking Hero year panel after %s API error', async failed => {
  await draw(); expect(reads).toHaveLength(0); await click(); await settle({ failed }); unavailable(); expect(reads).toHaveLength(failed === 'details' ? 3 : 2);
});
it('refuses a complete-looking panel after installed SDK normalizes a rejected fetch', async () => {
  await draw(); await click(); await settle({ failed: 'preview', rejected: true }); unavailable(); expect(reads).toHaveLength(2);
});
it('refuses failed fill rates on the legitimate standalone source fallback without popup context', async () => {
  await draw(true); await click(true); await settle({ failed: 'details', sourceMode: true }); unavailable(true); expect(reads).toHaveLength(3);
});
it('preserves the complete successful Hero year panel, preview and filter links', async () => {
  await draw(); await click(); await settle(); expect(panel()!.textContent).toBe(full());
  expect([...panel()!.querySelectorAll('a')].map(a => [a.textContent, a.getAttribute('href')])).toEqual([[`${year} Ford Coupe`, '/vehicle/synthetic-preview'], ['VIEW IN FEED →', `/?tab=feed&year_min=${year}&year_max=${year}`]]);
  expect(panel()!.querySelector('img')!.getAttribute('src')).toBe('https://images.test/badge.jpg'); expect(reads).toHaveLength(3);
});
it('preserves successful zero as zero vehicles and the existing empty-preview caption', async () => {
  await draw(); await click(); await settle({ empty: true }); expect(panel()!.textContent).toBe(`${year}0 VEHICLESNO PREVIEW AVAILABLE`); expect(reads).toHaveLength(2);
});
it('shows pending feedback without a complete panel and one read graph across a rerender', async () => {
  await draw(); await click(); expect(panel()).toBeNull(); await draw(); expect(badge().getAttribute('aria-busy')).toBe('true'); expect(badge().textContent).toContain('Loading'); graph();
  await settle(); expect(panel()!.textContent).toBe(full()); expect(reads).toHaveLength(3);
});
it('preserves successful same-mount reopen and new-mount cache reuse', async () => {
  await draw(); await click(); await settle(); await click(); expect(panel()).toBeNull(); await click(); expect(panel()!.textContent).toBe(full());
  await remount(); await click(); expect(panel()!.textContent).toBe(full()); expect(reads).toHaveLength(3);
});
it('preserves valid empty cache reuse on a new mount', async () => {
  await draw(); await click(); await settle({ empty: true }); await remount(); await click();
  expect(panel()!.textContent).toBe(`${year}0 VEHICLESNO PREVIEW AVAILABLE`); expect(reads).toHaveLength(2);
});
it('does not automatically retry a failed same-mount read when reopened', async () => {
  await draw(); await click(); await settle({ failed: 'count' }); await click(); await click(); expect(reads).toHaveLength(2); unavailable();
});
it('does not poison a new mount with the prior explicit API-failed combined result', async () => {
  await draw(); await click(); await settle({ failed: 'count' }); await remount(); await click(); expect(reads).toHaveLength(4);
  await settle({ start: 2 }); expect(panel()!.textContent).toBe(full());
});
it('preserves successful standalone source fill-rate/facet output from the full group', async () => {
  await draw(true); await click(true); await settle({ sourceMode: true });
  expect(panel()!.textContent).toBe(`SYNTHETIC SOURCE3 VEHICLESFILL RATEPRICE67%BODY67%MILEAGE33%VIN33%PHOTO33%TOP MAKESFord2Chevrolet11 with a photo URL · 1 previewPublic vehicle and photo counts update separately.${year} Ford CoupeVIEW IN FEED →`); expect(reads).toHaveLength(3);
});
it('preserves view-all navigation and closing without another read', async () => {
  await draw(); await click(); await settle(); const anchor = [...panel()!.querySelectorAll('a')].find(a => a.textContent === 'VIEW IN FEED →')!;
  await act(async () => anchor.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))); expect(panel()).toBeNull();
  expect(host.querySelector('output')!.textContent).toBe(`/?tab=feed&year_min=${year}&year_max=${year}`); expect(reads).toHaveLength(3);
});
it('preserves lazy 200ms hover demand and leave-before-debounce refusal', async () => {
  vi.useFakeTimers(); await draw(); await act(async () => badge().dispatchEvent(new MouseEvent('mouseover', { bubbles: true })));
  await act(async () => vi.advanceTimersByTime(199)); expect(reads).toHaveLength(0);
  await act(async () => badge().dispatchEvent(new MouseEvent('mouseout', { bubbles: true, relatedTarget: document.body })));
  await act(async () => vi.advanceTimersByTime(1)); expect(reads).toHaveLength(0);
  await act(async () => badge().dispatchEvent(new MouseEvent('mouseover', { bubbles: true })));
  await act(async () => vi.advanceTimersByTime(200)); graph(); expect(panel()).toBeNull();
});

it('keeps the full counts for a large year and requests only six previews', async () => {
  await draw(); await click(); await settle({ total: 16353, photos: 9567 });
  const result = panel()!;
  expect(reads).toHaveLength(2);
  expect(result.textContent).toContain('16,353 VEHICLES');
  expect(result.textContent).toContain('9,567 with a photo URL · 6 previews');
  expect(result.textContent).not.toMatch(/500|YEARS|TOP MAKES/);
  expect(result.querySelectorAll('img')).toHaveLength(6);
  expect(result.textContent).toContain('VIEW IN FEED →');
});
it('keeps the count when the detail read no longer covers the same group', async () => {
  await draw(); await click(); await settle({ detailCount: 4 });
  expect(panel()!.textContent).toContain('3 VEHICLES');
  expect(panel()!.textContent).not.toMatch(/YEARS|Ford2|Chevrolet1/);
});
it.each(['count', 'preview'] as const)('does not present a missing %s count as zero', async omit => {
  await draw(); await click(); await settle({ omit }); unavailable();
});
it('refuses inconsistent coverage instead of caching an impossible count', async () => {
  await draw(); await click(); await settle({ total: 2, photos: 3 }); unavailable();
});
it('keeps make-specific model counts separate in the query, navigation and cache', async () => {
  for (const [i, make] of ['Ford', 'Dodge', 'Ford'].entries()) {
    await act(async () => root.render(null));
    await act(async () => root.render(<MemoryRouter><BadgePortal dimension="model" value="Specimen" modelMake={make} label="Specimen" /></MemoryRouter>));
    const button = host.querySelector<HTMLElement>('[role="button"]')!;
    await act(async () => button.dispatchEvent(new MouseEvent('click', { bubbles: true })));
    if (i < 2) await settle({ start: 2 * i, total: 1001 + i });
    expect(panel()!.textContent).toContain(i === 1 ? '1,002 VEHICLES' : '1,001 VEHICLES');
    expect(reads.slice(i === 1 ? 2 : 0, i === 1 ? 4 : 2).map(r => r.filters.get('make'))).toEqual(['eq.' + make, 'eq.' + make]);
    expect([...panel()!.querySelectorAll('a')].at(-1)?.getAttribute('href')).toBe('/?tab=feed&make=' + make + '&model=Specimen');
  }
  expect(reads).toHaveLength(4);
});

it('withholds rankings and years when the server truncates a detail read despite an exact count', async () => {
  await draw(); await click(); await settle({ rowsReturned: 2 });
  expect(panel()!.textContent).toContain('3 VEHICLES');
  expect(panel()!.textContent).not.toMatch(/YEARS|Ford2|Chevrolet1/);
  expect(reads).toHaveLength(3);
});
it.each([500, 501])('only produces details for a complete group at the %i boundary', async total => {
  await draw(); await click(); await settle({ total });
  expect(panel()!.textContent).toContain(total + ' VEHICLES');
  expect(reads).toHaveLength(total === 500 ? 3 : 2);
  expect(panel()!.textContent!.includes('Ford334')).toBe(total === 500);
});
it('shows full counts on hover without changing the badge label or giving a preview price', async () => {
  vi.useFakeTimers(); await draw();
  await act(async () => badge().dispatchEvent(new MouseEvent('mouseover', { bubbles: true })));
  await act(async () => vi.advanceTimersByTime(200));
  await settle({ total: 16354, photos: 14820 });
  expect(badge().textContent).toContain('16,354 vehicles');
  expect(badge().textContent).toContain('14,820 with a photo URL · 6 previews');
  expect(badge().textContent).not.toMatch(/16K|\$|500/);
  expect(panel()).toBeNull();
});
it('refreshes old counts when the user returns after a minute', async () => {
  vi.useFakeTimers(); await draw(); await click(); await settle({ total: 907 }); await click();
  await act(async () => vi.advanceTimersByTime(61000)); await click(); await settle({ start: 2, total: 921 });
  expect(panel()!.textContent).toContain('921 VEHICLES'); expect(reads).toHaveLength(4);
});
it.each([['transmission', 'Automatic'], ['body_style', 'Coupe']] as const)('compares raw %s within the named model and links to the model feed', async (dimension, value) => {
  await act(async () => root.render(<MemoryRouter><BadgePortal dimension={dimension} label={value} value={value} modelName="Specimen" modelMake="Ford" /></MemoryRouter>));
  const entry = host.querySelector<HTMLElement>('[role="button"]')!;
  await act(async () => entry.dispatchEvent(new MouseEvent('click', { bubbles: true })));
  await settle({ total: 845 });
  expect(panel()!.textContent).toContain('Ford · Specimen · ' + value);
  expect(panel()!.textContent).toContain('BROWSE MODEL');
  expect([...panel()!.querySelectorAll('a')].at(-1)?.getAttribute('href')).toBe('/?tab=feed&make=Ford&model=Specimen');
  expect(reads).toHaveLength(2);
});

it.each([
  { total: 163947, computed_at: '2026-12-22T20:17:00.656842+00:00', expected: '163,947 VEHICLES' },
  { total: 0, computed_at: '2026-12-22T20:17:00Z', expected: '0 VEHICLES' },
  { total: null, computed_at: '2026-12-22T20:17:00Z', expected: 'UNAVAILABLE' },
  { total: 2, computed_at: 'invalid', expected: 'UNAVAILABLE' },
])('dates stored make totals and never infers photo coverage from a preview ($total, $computed_at)', async ({ total, computed_at, expected }) => {
  await act(async () => root.render(<MemoryRouter><BadgePortal dimension="make" value={'Make ' + serial} label="SYNTHETIC MAKE" /></MemoryRouter>));
  await act(async () => host.querySelector('[role="button"]')!.dispatchEvent(new MouseEvent('click', { bubbles: true })));
  expect(reads.map(r => r.purpose)).toEqual(['stored']);
  await act(async () => reads[0].resolve(new Response(JSON.stringify([{ total, computed_at }]), {
    status: 200, headers: { 'Content-Type': 'application/json' },
  })));
  expect(panel()!.textContent).toContain(expected);
  if (expected !== 'UNAVAILABLE') expect(panel()!.textContent).toContain('Public count as of 2026-12-22 20:17 UTC');
  expect(panel()!.textContent).not.toContain('photo URL');
  expect(reads).toHaveLength(1);
});
