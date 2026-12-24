// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { renderToStaticMarkup } from 'react-dom/server';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ vehicle: null as any, depth: [] as { dimension: string; value: unknown }[], depthLoads: 0,
  media: [] as string[], photoOpens: [] as unknown[], leadImageUrl: null as string | null, isMobile: false,
  linkedPhoto: null as null | { vehicleId: string; url: string },
  facetEvidence: null as null | { citations: any[]; citedImages: any[] },
  galleryFilter: null as null | {field: string; label: string}, clear: vi.fn(),
  vehicleImages: [{ id: 'synthetic-unscreened', image_url: 'https://images.test/unscreened-gallery.jpg' }] }));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({ vehicle: fixture.vehicle, vehicleId: 'synthetic-spec-card', leadImageUrl: fixture.leadImageUrl, linkedPhoto: fixture.linkedPhoto, heroMeta: null, vehicleImages: fixture.vehicleImages, galleryFilter: fixture.galleryFilter, setGalleryFilter: fixture.clear }) }));
vi.mock('./hooks/useVehicleImageEvidence', async original => ({
  ...await original<typeof import('./hooks/useVehicleImageEvidence')>(),
  useVehicleImageEvidence: () => ({ data: { complete: true, images: [
    { id: 'drive-photo', image_url: 'https://images.test/drivetrain.jpg', vehicle_zone: 'mech_drivetrain', is_document: false },
    { id: 'engine-photo', image_url: 'https://images.test/engine.jpg', vehicle_zone: 'mech_engine_bay', is_document: false },
  ], ...fixture.facetEvidence } }),
}));
vi.mock('../../hooks/useIsMobile', () => ({ useIsMobile: () => fixture.isMobile }));
vi.mock('../../components/image/MobileImageGallery', () => ({ __esModule: true, default: () => { fixture.media.push('mobile'); return null; } }));
vi.mock('./VehiclePhotoLightbox', () => ({ openVehiclePhoto: (id: unknown) => fixture.photoOpens.push(id), openVehiclePhotoByUrl: (url: unknown) => fixture.photoOpens.push(url) }));
vi.mock('../../components/badges/useBadgeDepth', () => ({ useBadgeDepth: (dimension: string, value: unknown) => {
  fixture.depth.push({ dimension, value }); return { data: null, loading: false, load: () => { fixture.depthLoads++; } };
} }));
vi.mock('../../components/badges/BadgeClusterPanel', () => ({ BadgeClusterPanel: () => null }));
vi.mock('../../components/popups/PopupStack', async () => { const { createContext } = await import('react'); return { PopupStackContext: createContext(null) }; });
vi.mock('../../components/popups/MakePopup', () => ({ MakePopup: () => null }));
vi.mock('../../components/popups/ModelPopup', () => ({ ModelPopup: () => null }));
vi.mock('../../components/popups/SourcePopup', () => ({ SourcePopup: () => null }));
import VehicleHeroImage from './VehicleHeroImage';

let root: Root | null, host: HTMLDivElement | null;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true; root = null; host = null; fixture.leadImageUrl = null;
  fixture.vehicle = Object.freeze({ year: 1976, make: 'Synthetic', model: 'Specimen', body_style: 'Coupe', transmission: 'Manual' });
  fixture.depth = []; fixture.depthLoads = 0; fixture.media = []; fixture.photoOpens = [];
  fixture.galleryFilter = null; fixture.clear.mockReset(); fixture.isMobile = false;
  fixture.facetEvidence = null;
  fixture.linkedPhoto = null;
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Real network forbidden'); }));
});
afterEach(async () => { if (root) await act(async () => root!.unmount()); host?.remove(); expect(globalThis.fetch).not.toHaveBeenCalled(); vi.unstubAllGlobals(); });

it.each([
  { name: 'reported uncertainty', value: 'Unknown', label: 'UNKNOWN' },
  { name: 'unclassified four speed', value: '4-Speed', label: '4-SPEED' },
  { name: 'literal manual', value: 'Manual', label: 'MANUAL' },
  { name: 'literal auto', value: 'AUTO', label: 'AUTO' },
  { name: 'complete automatic wording', value: '3-Speed Automatic', label: '3-SPEED AUTOMATIC' },
  { name: 'complete manual wording', value: '5-Speed Manual', label: '5-SPEED MANUAL' },
  { name: 'null absent', value: null, label: null },
  { name: 'undefined absent', value: undefined, label: null },
  { name: 'empty absent', value: '', label: null },
])('shows $name without classifying the reported transmission and preserves its raw badge contract', ({ value, label }) => {
  fixture.vehicle = Object.freeze({ year: 1976, make: 'Synthetic', model: 'Specimen', body_style: 'Coupe', transmission: value });
  const raw = { ...fixture.vehicle }, host = document.createElement('div');
  host.innerHTML = renderToStaticMarkup(<VehicleHeroImage />);
  const buttons = [...host.querySelectorAll<HTMLElement>('[role="button"]')];
  const expectedDepth = [{ dimension: 'year', value: 1976 }, { dimension: 'make', value: 'Synthetic' },
    { dimension: 'model', value: 'Specimen' }, { dimension: 'body_style', value: 'Coupe' }, ...(label ? [{ dimension: 'transmission', value }] : [])];
  // Prerequisites identify the actual BadgePortal by ordered depth/role pairing, not an invented selector.
  expect(fixture.depth).toEqual(expectedDepth); expect(buttons).toHaveLength(expectedDepth.length);
  expect(buttons.every(button => button.getAttribute('tabindex') === '0')).toBe(true);
  const transmission = buttons[4];
  if (label) {
    expect(transmission.getAttribute('style')).toContain('color:var(--text-secondary)');
    expect(transmission.getAttribute('style')).toContain('background:transparent');
  }
  expect({ text: host.textContent, badges: buttons.map(button => ({ text: button.textContent, title: button.title })) }).toEqual({
    text: `1976 Synthetic Specimen1976SYNTHETICSPECIMENCOUPE${label ?? ''}NO PHOTO · EXPLORE BY BADGE`,
    badges: ['1976', 'SYNTHETIC', 'SPECIMEN', 'COUPE', ...(label ? [label] : [])].map(text => ({ text, title: text })),
  });
  expect(fixture.vehicle).toEqual(raw); expect(fixture.depthLoads).toBe(0); expect(fixture.media).toEqual([]); expect(fixture.photoOpens).toEqual([]);
  expect(host.querySelectorAll('img')).toHaveLength(0);
});


const chosen = 'https://images.test/chosen-screened.jpg', replacement = 'https://images.test/replacement-screened.jpg';
it('selects related drivetrain views explicitly and keeps the image original and clear path actionable', async () => {
  fixture.galleryFilter = { field: 'drivetrain', label: '4WD' };
  await client(chosen);
  const photo = host!.querySelector<HTMLImageElement>('.vp-context-hero__photo img')!;
  expect(photo.src).toBe('https://images.test/drivetrain.jpg');
  expect(host!.querySelectorAll('.vp-context-hero__thumbnails button')).toHaveLength(1);
  await act(async () => host!.querySelector<HTMLButtonElement>('.vp-context-hero__photo')!.click());
  expect(fixture.photoOpens).toEqual(['drive-photo']);
  await act(async () => host!.querySelector<HTMLButtonElement>('.vp-context-hero__head button')!.click());
  expect(fixture.clear).toHaveBeenCalledWith(null);
  fixture.galleryFilter = null; await client(chosen);
  expect(host!.querySelector('.vp-context-hero')).toBeNull();
  expect(actualImage().src).toBe(chosen);
});
it('renders a cited original HEIC through the existing browser rendition path', async () => {
  fixture.galleryFilter = { field: 'engine_type', label: '455 V8' };
  const citation = { imageId: 'current-photo', facet: 'current', status: 'reading', relation: 'source' };
  fixture.facetEvidence = { citations: [citation], citedImages: [{
    image: { id: 'current-photo', image_url: 'https://fixture.supabase.co/storage/v1/object/public/photos/source.HEIC' },
    citations: [citation],
  }] };
  await client(chosen);
  for (const image of host!.querySelectorAll<HTMLImageElement>('.vp-context-hero img')) {
    expect(image.src).toContain('/storage/v1/render/image/public/photos/source.HEIC');
    expect(image.src).toContain('format=origin');
  }
});
it('does not call an available as-built citation unavailable when current photos are selected', async () => {
  fixture.galleryFilter = { field: 'engine_type', label: '455 V8' };
  const current = { imageId: 'current-photo', facet: 'current', status: 'reading', relation: 'source' };
  const asBuilt = { imageId: 'factory-photo', facet: 'as_built', status: 'established', relation: 'source' };
  fixture.facetEvidence = { citations: [current, asBuilt], citedImages: [
    { image: { id: 'current-photo', image_url: 'https://images.test/current.jpg' }, citations: [current] },
    { image: { id: 'factory-photo', image_url: 'https://images.test/factory.jpg' }, citations: [asBuilt] },
  ] };
  await client(chosen);
  expect(host!.querySelector<HTMLImageElement>('.vp-context-hero__photo img')?.src).toBe('https://images.test/current.jpg');
  expect(host!.textContent).not.toContain('unavailable in the current public gallery');
  fixture.facetEvidence = { citations: [current, asBuilt], citedImages: [
    { image: { id: 'current-photo', image_url: 'https://images.test/current.jpg' }, citations: [current] },
  ] };
  await client(chosen);
  expect(host!.textContent).toContain('Some cited images are unavailable in the current public gallery.');
});
async function client(lead: string | null) {
  fixture.leadImageUrl = lead;
  if (!root) { host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host); }
  await act(async () => root!.render(<VehicleHeroImage />));
}
const actualImage = () => host!.querySelector<HTMLImageElement>('img:not([aria-hidden])')!;
async function imageEvent(type: 'load' | 'error') { const image = actualImage(); expect(image).not.toBeNull(); await act(async () => image.dispatchEvent(new Event(type))); }
const photoView = () => ({ text: host!.textContent, images: [...host!.querySelectorAll('img')].map(image => ({ src: image.getAttribute('src'), srcset: image.getAttribute('srcset') })),
  badges: [...host!.querySelectorAll<HTMLElement>('[role="button"]')].map(badge => ({ text: badge.textContent, title: badge.title })),
  controls: [...host!.querySelectorAll('button')].map(button => button.textContent) });
const fallbackView = (caption: string) => ({ text: `1976 Synthetic Specimen1976SYNTHETICSPECIMENCOUPEMANUAL${caption} · EXPLORE BY BADGE`, images: [],
  badges: ['1976', 'SYNTHETIC', 'SPECIMEN', 'COUPE', 'MANUAL'].map(text => ({ text, title: text })), controls: [] });
const chosenView = (url: string) => ({ text: 'FILL', images: [{ src: url, srcset: null }], badges: [], controls: ['FILL'] });
function expectBadgeFacts() {
  expect(fixture.depth.slice(-5)).toEqual([{ dimension: 'year', value: 1976 }, { dimension: 'make', value: 'Synthetic' },
    { dimension: 'model', value: 'Specimen' }, { dimension: 'body_style', value: 'Coupe' }, { dimension: 'transmission', value: 'Manual' }]);
  expect(host!.querySelectorAll('[role="button"]')).toHaveLength(5); expect(fixture.depthLoads).toBe(0);
}
it('photo-read-status preserves a truly absent selection and refuses the unscreened gallery', async () => {
  await client(null); expect(photoView()).toEqual(fallbackView('NO PHOTO')); expectBadgeFacts();
  expect(fixture.vehicleImages).toEqual([{ id: 'synthetic-unscreened', image_url: 'https://images.test/unscreened-gallery.jpg' }]);
  expect(fixture.media).toEqual([]); expect(fixture.photoOpens).toEqual([]);
});
it('photo-read-status qualifies a failed current screened image without dropping its retained source or promoting gallery', async () => {
  await client(chosen); expect(photoView()).toEqual(chosenView(chosen)); await imageEvent('error');
  expect(photoView()).toEqual(fallbackView('PHOTO UNAVAILABLE')); expectBadgeFacts(); expect(fixture.leadImageUrl).toBe(chosen);
  expect(host!.querySelectorAll('img')).toHaveLength(0); expect(fixture.photoOpens).toEqual([]);
});
it('preloads the smaller BaT cover but opens the screened original', async () => {
  const source = 'https://bringatrailer.com/wp-content/uploads/2026/01/synthetic.jpg';
  await client(source);
  expect(actualImage().src).toBe(source + '?w=1200');
  expect(actualImage().getAttribute('loading')).toBe('eager');
  expect(document.head.querySelector<HTMLLinkElement>('link[rel="preload"]')?.href).toBe(actualImage().src);
  await act(async () => actualImage().dispatchEvent(new MouseEvent('click', { bubbles: true })));
  expect(fixture.photoOpens).toEqual([source]);
});
it('retries the same original once if its display size fails and never picks an unscreened alternative', async () => {
  const source = 'https://bringatrailer.com/wp-content/uploads/2026/01/synthetic.jpeg';
  await client(source);
  await imageEvent('error');
  expect(actualImage()?.src).toBe(source);
  await imageEvent('error');
  expect(photoView()).toEqual(fallbackView('PHOTO UNAVAILABLE'));
  await client(replacement);
  expect(actualImage().src).toBe(replacement);
});
it('photo-read-status preserves loaded chosen rendering, current desktop open callback and fit toggle', async () => {
  await client(chosen); await imageEvent('load'); expect(photoView()).toEqual(chosenView(chosen)); expect(fixture.depth).toEqual([]);
  expect(actualImage().style.objectFit).toBe('contain');
  await act(async () => actualImage().dispatchEvent(new MouseEvent('click', { bubbles: true }))); expect(fixture.photoOpens).toEqual([chosen]);
  await act(async () => host!.querySelector<HTMLButtonElement>('button')!.click());
  expect(host!.textContent).toBe('FIT'); expect(actualImage().style.objectFit).toBe('cover'); expect(fixture.photoOpens).toEqual([chosen]);
  await act(async () => host!.querySelector<HTMLButtonElement>('button')!.click());
  expect(actualImage().style.objectFit).toBe('contain'); expect(actualImage().src).toBe(chosen);
});
it('shows the complete selected photograph on mobile and retains the existing gallery action', async () => {
  fixture.isMobile = true;
  await client(chosen); await imageEvent('load');
  expect(actualImage().style.objectFit).toBe('contain');
  expect(host!.querySelector('button')?.getAttribute('aria-label')).toBe('Fill photo area');
  await act(async () => actualImage().dispatchEvent(new MouseEvent('click', { bubbles: true })));
  expect(fixture.media).toEqual(['mobile']); expect(fixture.photoOpens).toEqual([]);
  expect(actualImage().src).toBe(chosen);
});
it('photo-read-status preserves a valid replacement after failure', async () => {
  await client(chosen); await imageEvent('error'); await client(replacement); await imageEvent('load');
  expect(photoView()).toEqual(chosenView(replacement)); expect(fixture.leadImageUrl).toBe(replacement);
});
it.each([null, 'undefined', 'null', '   '])('photo-read-status preserves current empty or screened-out selection %s despite old failures', async lead => {
  await client(chosen); await imageEvent('error'); await client(lead);
  expect(photoView()).toEqual(fallbackView('NO PHOTO')); expectBadgeFacts(); expect(fixture.leadImageUrl).toBe(lead);
});
it('photo-read-status retains failed URL eligibility on reselect without retry or gallery substitution', async () => {
  await client(chosen); await imageEvent('error'); await client(replacement); await client(chosen);
  expect(photoView()).toEqual(fallbackView('PHOTO UNAVAILABLE')); expectBadgeFacts();
  expect(host!.querySelectorAll('img')).toHaveLength(0); expect(fixture.photoOpens).toEqual([]);
});
it('photo-read-status preserves existing render srcset, full-image load and original chosen URL callback', async () => {
  const url = 'https://storage.test/storage/v1/object/public/vehicle-images/synthetic.jpg?public=1';
  const render = 'https://storage.test/storage/v1/render/image/public/vehicle-images/synthetic.jpg';
  await client(url); expect(host!.querySelectorAll('img')).toHaveLength(2);
  expect(actualImage().getAttribute('src')).toBe(`${render}?width=840&quality=90&resize=contain`);
  expect(actualImage().getAttribute('srcset')).toBe([420, 840, 1260].map(width => `${render}?width=${width}&quality=90&resize=contain ${width}w`).join(', '));
  expect([...host!.querySelectorAll('img')].every(image => image.style.objectFit === 'contain')).toBe(true);
  await imageEvent('load'); expect(host!.querySelectorAll('img')).toHaveLength(1); expect(host!.textContent).toBe('FILL');
  await act(async () => actualImage().dispatchEvent(new MouseEvent('click', { bubbles: true }))); expect(fixture.photoOpens).toEqual([url]);
});

it('links the selected history photograph to its own vehicle without opening the empty tracker gallery', async () => {
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  fixture.linkedPhoto = { vehicleId: car, url: 'https://images.test/selected-history.jpg' };
  await client(null);
  const target = host!.querySelector<HTMLAnchorElement>('.vp-linked-photo');
  expect(target?.getAttribute('href')).toBe('/vehicle/' + car);
  expect(target?.textContent).toContain('Photo from vehicle history');
  expect(actualImage().src).toBe(fixture.linkedPhoto.url);
  await imageEvent('error');
  expect(host!.querySelector('.vp-linked-photo')).toBeNull();
  expect(actualImage()).toBeNull();
  expect(fixture.photoOpens).toEqual([]);
});

it('the current gallery takes precedence over a linked vehicle', async () => {
  fixture.linkedPhoto = { vehicleId: 'other', url: 'https://images.test/elsewhere.jpg' };
  await client('https://images.test/own.jpg');
  expect(host!.querySelector('.vp-linked-photo')).toBeNull();
  expect(actualImage().src).toBe('https://images.test/own.jpg');
});
