// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Listing } from './criteria';
import { ListingCard } from './ListingCard';

const read = vi.hoisted(() => vi.fn());
vi.mock('../../../lib/fetchVehicleImages', () => ({ fetchVehicleImages: read }));
vi.mock('../../../lib/supabase', () => ({ supabase: {}, SUPABASE_URL: 'https://example.test' }));
vi.mock('../../PrefetchLink', async () => ({ default: (await import('react-router-dom')).Link }));
vi.mock('../../common/MakeIdentity', () => ({ VehicleIdentity: () => null }));
vi.mock('../../map/SaveVehicle', () => ({ SaveVehicle: () => null }));
vi.mock('./SaleEvidence', () => ({ SaleEvidence: () => null }));

const pic = (n: number) => 'https://images.craigslist.org/vehicle_' + n + '_1200x900.jpg';
const page = 'https://www.craigslist.org/view/d/classic-truck/ABCD123';
const listing = {
  vehicle_id:'vehicle', listing_event_id:'listing', year:1970, make:'Chevrolet', model:'C10',
  listing_url:page, discovery_source:'craigslist', display_price:5780, asking_price:5780,
  primary_image_url:pic(1), odometer_phrases:[], running_phrase:'runs and drives',
} as unknown as Listing;
const album = (n: number) => Array.from({ length:n }, (_, i) => ({ image_url:pic(i + 1) }));
const image = () => document.querySelector<HTMLImageElement>('.cb-open-photo img:not(.cb-last)')!;
const control = (label: string) => document.querySelector<HTMLButtonElement>('button[aria-label^="' + label + '"]')!;
const open = async (label: string) => { await act(async () => control(label).click()); };
const swipe = async (start: number, end: number, dy = 0) => {
  const box = document.querySelector('.cb-media')!;
  await act(async () => {
    box.dispatchEvent(Object.assign(new Event('touchstart', {bubbles:true}), {touches:[{clientX:start,clientY:100}]}));
    box.dispatchEvent(Object.assign(new Event('touchend', {bubbles:true}), {changedTouches:[{clientX:end,clientY:100+dy}]}));
  });
};
const mount = async () => {
  await act(async () => root.render(<MemoryRouter><ListingCard row={listing} first /></MemoryRouter>));
};

Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT:true });
let root: ReturnType<typeof createRoot>;
beforeEach(() => {
  read.mockReset();
  root = createRoot(document.body.appendChild(document.createElement('div')));
});
afterEach(async () => {
  await act(async () => root.unmount());
  vi.unstubAllGlobals();
  document.body.replaceChildren();
});

describe('browsing a classified gallery', () => {
  it('keeps a long gallery on the card with one bounded read on demand', async () => {
    read.mockImplementation(async (_id, _fields, options) => album(28).slice(0,options.maxRows));
    await mount();
    expect(image().src).toBe(pic(1));
    await swipe(240,160,150);
    expect(read).not.toHaveBeenCalled();
    await open('View gallery');
    expect(read).toHaveBeenCalledWith('vehicle', expect.stringContaining('image_url'),
      {maxRows:32, count:false, timeoutMs:7500, includeMismatchFilter:true});
    expect(image().src).toBe(pic(2));
    expect(document.querySelector('.cb-pager span')?.textContent).toBe('2 / 28');
    for (let n=3; n<=28; n++) {
      await open('Next photo');
      expect(image().src).toBe(pic(n));
    }
    await open('Next photo');
    expect(image().src).toBe(pic(1));
    expect(read).toHaveBeenCalledTimes(1);
    expect(image().closest('a')?.getAttribute('href')).toBe('/vehicle/vehicle');
    expect(document.querySelector<HTMLAnchorElement>('.cb-links a')?.href).toBe(page);
  });

  it('goes back to the last usable photo on the first right swipe', async () => {
    read.mockResolvedValue([...album(23), {image_url:pic(1)}, {image_url:'http://example.test/car'}]);
    await mount();
    await swipe(74,203);
    expect(image().src).toBe(pic(23));
    await swipe(230,70);
    expect(image().src).toBe(pic(1));
    await open('Previous photo');
    expect(image().src).toBe(pic(23));
    expect(read).toHaveBeenCalledTimes(1);
  });

  it('keeps forward swipes and retries usable, including after a failed image', async () => {
    read.mockRejectedValueOnce(new Error('timeout')).mockResolvedValueOnce(album(3));
    await mount();
    await swipe(240,88);
    expect(control('View gallery').textContent).toContain('Retry');
    await swipe(240,88);
    expect(image().src).toBe(pic(2));
    await act(async () => { image().dispatchEvent(new Event('error')); });
    expect(image().src).toBe(pic(1));
    await open('Next photo');
    expect(image().src).toBe(pic(3));
    expect(read).toHaveBeenCalledTimes(2);
  });

  it('keeps a single cover and a record link when no other photo is admitted', async () => {
    read.mockResolvedValue([]);
    await mount();
    await swipe(10,110);
    expect(image().src).toBe(pic(1));
    expect(document.querySelector('.cb-pager')).toBeNull();
    expect(document.querySelector('.cb-photo-label')?.getAttribute('href')).toBe('/vehicle/vehicle');
    expect(control('View gallery')).toBeNull();
  });
});

describe('opening a classified search', () => {
  function observe() {
    const disconnect = vi.fn();
    const seen = vi.fn();
    let notify: (visible: boolean) => void = () => { throw Error('missing observer'); };
    vi.stubGlobal('IntersectionObserver', class {
      constructor(callback: (entries: { isIntersecting: boolean }[]) => void) {
        notify = visible => callback([{isIntersecting:visible}]);
      }
      observe = seen;
      disconnect = disconnect;
    });
    return {enter: (visible:boolean) => act(async () => notify(visible)), seen, disconnect};
  }
  const later = async (row = listing) => {
    await act(async () => root.render(<MemoryRouter><ListingCard row={row} first={false}/></MemoryRouter>));
  };

  it('paints the first cover immediately without a gallery request', async () => {
    const io = observe();
    await mount();
    expect(image().src).toBe(pic(1));
    expect(image().getAttribute('fetchpriority')).toBe('high');
    expect(image().getAttribute('loading')).toBe('eager');
    expect(io.seen).not.toHaveBeenCalled();
    expect(read).not.toHaveBeenCalled();
  });

  it('keeps the card link before loading a distant photo, then keeps the original image', async () => {
    const io = observe();
    await later();
    expect(io.seen).toHaveBeenCalledWith(document.querySelector('.cb-media'));
    expect(document.querySelector('.cb-open-photo')?.getAttribute('href')).toBe('/vehicle/vehicle');
    expect(document.querySelector('.cb-empty-photo')).toBeNull();
    await io.enter(false);
    expect(image()).toBeNull();
    await io.enter(true);
    expect(image().src).toBe(pic(1));
    expect(image().hasAttribute('fetchpriority')).toBe(false);
    expect(io.disconnect).toHaveBeenCalled();
    expect(read).not.toHaveBeenCalled();
  });

  it('lets a keyboard user reach the photo before an observer callback', async () => {
    observe();
    await later();
    await act(async () => document.querySelector<HTMLElement>('.cb-open-photo')!.focus());
    expect(image().src).toBe(pic(1));
    expect(read).not.toHaveBeenCalled();
  });

  it('handles a swipe before an observer callback', async () => {
    observe();
    read.mockResolvedValue(album(3));
    await later();
    await swipe(250,110);
    expect(read).toHaveBeenCalledTimes(1);
    expect(image().src).toBe(pic(2));
  });

  it('only looks up a missing cover on approach', async () => {
    const io = observe();
    read.mockResolvedValue(album(2));
    await later({...listing,primary_image_url:null});
    expect(read).not.toHaveBeenCalled();
    await io.enter(true);
    expect(read).toHaveBeenCalledTimes(1);
    expect(image().src).toBe(pic(1));
  });

  it('uses the browser fallback when visibility events are unavailable', async () => {
    vi.stubGlobal('IntersectionObserver', undefined);
    await later();
    expect(image().src).toBe(pic(1));
    expect(read).not.toHaveBeenCalled();
  });
});
