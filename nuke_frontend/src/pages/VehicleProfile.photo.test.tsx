// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { BrowserRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({
  id: '', photos: vi.fn(), price: vi.fn(), header: vi.fn(), day: vi.fn(), missing: false,
}));
vi.mock('./vehicle-profile/VehicleProfileContext', () => ({
  VehicleProfileProvider: React.Fragment,
  useVehicleProfile: () => ({
    vehicleId: fixture.id, permissions: {}, loading: false,
    vehicle: fixture.missing ? null : { id: fixture.id, make: 'Synthetic', model: 'Coupe', year: 1978 },
  }),
}));
vi.mock('../contexts/AuthContext', () => ({ useAuthContext: () => ({ loading: false, user: null }) }));
vi.mock('../hooks/useVehicleMemeDrops', () => ({ useVehicleMemeDrops: () => ({}) }));
vi.mock('../hooks/usePageTitle', () => ({ usePageTitle: () => {} }));
vi.mock('../hooks/useResearchProfileOpen', () => ({
  publicResearchVehicleId: () => null, useResearchPhotoIntent: () => () => undefined,
}));
vi.mock('../lib/supabase', () => ({
  supabase: { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null }) }) }) }),
    // get_vehicle_days: both photos are of the 10th where the car was
    rpc: async () => ({ data: [{ day: '2026-09-10', kind: 'photo', n: 2, first_at: '2026-09-10T12:00:00Z', last_at: '2026-09-10T12:00:00Z' }], error: null }) },
}));
vi.mock('../lib/fetchVehicleImages', () => ({ fetchVehicleImages: fixture.photos }));
vi.mock('./stacks/orderBookReader', () => ({ useOrderBook: () => ({}) }));
vi.mock('./vehicle-profile/hooks/useVehiclePriceFacts', () => ({ useVehiclePriceFacts: fixture.price }));
vi.mock('./vehicle-profile/profileDocument', () => ({ useProfileRead: fixture.header }));
vi.mock('./vehicle-profile/ProfileHeader', () => ({ default: () => <div data-panel="header" /> }));
vi.mock('./vehicle-profile/VehicleBanners', () => ({ default: () => <div data-panel="banners" /> }));
vi.mock('./vehicle-profile/BarcodeTimeline', () => ({
  default: function Timeline() {
    React.useEffect(() => {
      const open = (event: Event) => fixture.day((event as CustomEvent).detail.date);
      window.addEventListener('nuke:vehicle-day-open', open);
      return () => window.removeEventListener('nuke:vehicle-day-open', open);
    }, []);
    return <div data-timeline />;
  },
}));
vi.mock('./vehicle-profile/VehicleHeroImage', () => ({ default: () => <div data-panel="hero" /> }));
vi.mock('../components/vehicle/VehicleMemeOverlay', () => ({ default: () => null }));
vi.mock('./stacks/VehicleCohort', () => ({ VehiclePerformance: () => <div data-panel="performance" /> }));
vi.mock('./vehicle-profile/VehicleBriefing', () => ({ default: () => <div data-panel="briefing" /> }));
vi.mock('./vehicle-profile/WorkspaceContent', () => ({ default: () => <div data-panel="workspace" /> }));
vi.mock('./vehicle-profile/VehicleEvidenceView', () => ({ default: () => <div data-evidence /> }));
vi.mock('../components/ownership/VehicleOwnershipPanel', () => ({ default: () => <div data-claim /> }));

import VehicleProfile from './VehicleProfile';
import { openVehiclePhoto } from './vehicle-profile/VehiclePhotoLightbox';

const photos = ['one', 'two'].map(id => ({
  id, source: 'user_upload', taken_at: '2026-09-10T12:00:00Z', image_url: 'https://example.test/' + id,
}));
let root: Root, host: HTMLElement, serial = 0;
const dialog = () => document.querySelector<HTMLElement>('[aria-label="Photo viewer"]');
const panels = () => Array.from(host.querySelectorAll<HTMLElement>('[data-panel]'), el => el.dataset.panel);
const close = async () => act(async () => dialog()!.querySelector<HTMLButtonElement>('[aria-label="Close photo viewer"]')!.click());
const fullProfile = () => {
  expect(panels()).toEqual(['header', 'banners', 'hero', 'performance', 'briefing', 'workspace']);
  expect(fixture.price).toHaveBeenLastCalledWith(fixture.id);
  expect(fixture.header).toHaveBeenLastCalledWith(fixture.id);
};

beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  fixture.id = '00000000-0000-0000-0000-' + String(++serial).padStart(12, '0');
  fixture.missing = false;
  fixture.photos.mockReset().mockResolvedValue(photos);
  fixture.price.mockReset().mockReturnValue({});
  fixture.header.mockReset().mockReturnValue({});
  fixture.day.mockReset();
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  history.replaceState(null, '', '/');
});
async function open(query: string) {
  history.replaceState(null, '', '/vehicle/' + fixture.id + query);
  await act(async () => root.render(<BrowserRouter><Routes>
    <Route path="/vehicle/:vehicleId" element={<VehicleProfile />} />
  </Routes></BrowserRouter>));
}

it('opens a citation before the hidden panels, then keeps the profile mounted on an ordinary reopen', async () => {
  await open('?photo=two');
  expect(dialog()?.textContent).toContain('2 / 2');
  expect(panels()).toEqual([]);
  expect(fixture.header).not.toHaveBeenCalledWith(fixture.id);
  expect(fixture.price).not.toHaveBeenCalledWith(fixture.id);
  await act(async () => dialog()!.querySelector<HTMLButtonElement>('[aria-label="Previous photo"]')!.click());
  expect(location.search).toBe('?photo=one');
  expect(panels()).toEqual([]);
  await close();
  expect(dialog()).toBeNull();
  expect(location.search).toBe('');
  fullProfile();
  const header = host.querySelector('[data-panel="header"]');
  await act(async () => openVehiclePhoto('two'));
  expect(dialog()?.textContent).toContain('2 / 2');
  expect(host.querySelector('[data-panel="header"]')).toBe(header);
  fullProfile();
});

it('keeps the same day listener when leaving the viewer for a date', async () => {
  await open('?photo=one');
  const timeline = host.querySelector('[data-timeline]');
  expect(timeline).not.toBeNull();
  await act(async () => dialog()!.querySelector<HTMLButtonElement>('.vp-photo-day button')!.click());
  expect(fixture.day).toHaveBeenCalledExactlyOnceWith('2026-09-10');
  expect(host.querySelector('[data-timeline]')).toBe(timeline);
  expect(dialog()).toBeNull();
  fullProfile();
});

it('can dismiss a pending read without reopening when it settles', async () => {
  let resolve!: (value: typeof photos) => void;
  fixture.photos.mockReturnValue(new Promise<typeof photos>(done => { resolve = done; }));
  await open('?photo=two');
  expect(dialog()?.textContent).toContain('Reading photo');
  await act(async () => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); });
  await act(async () => resolve(photos));
  expect(dialog()).toBeNull();
  fullProfile();
});

it('leaves a way back to the profile when a photo read fails', async () => {
  fixture.photos.mockRejectedValue(new Error('Read failed'));
  await open('?photo=one');
  expect(dialog()?.textContent).toContain('Photo could not be read');
  await close();
  fullProfile();
});

it.each(['', '?photo=', '?photo=two&day=2026-09-10', '?photo=two#vehicle-hero'])(
  'keeps normal panel mounting for a visit with %s', async query => {
    await open(query);
    fullProfile();
    if (!query.includes('two')) expect(fixture.photos).not.toHaveBeenCalled();
  },
);
it('preserves the claim flow when a photo is present', async () => {
  await open('?claim=1&photo=two');
  expect(host.querySelector('[data-claim]')).not.toBeNull();
  fullProfile();
});
it('does not open a photo over the evidence view', async () => {
  await open('?view=evidence&photo=two');
  expect(host.querySelector('[data-evidence]')).not.toBeNull();
  expect(fixture.photos).not.toHaveBeenCalled();
});
it('does not read the citation before the profile admits the vehicle', async () => {
  fixture.missing = true;
  await open('?photo=two');
  expect(host.textContent).toContain('Vehicle Not Found');
  expect(fixture.photos).not.toHaveBeenCalled();
});
