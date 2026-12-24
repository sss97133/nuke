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
const mount = async (row: Listing = listing) => {
  await act(async () => root.render(<MemoryRouter><ListingCard row={row} first /></MemoryRouter>));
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
  it('keeps the previous picture while loading and numbers only the photo on screen', async () => {
    read.mockResolvedValue(album(4));
    await mount();
    const cover = image();
    const counter = () => document.querySelector('.cb-pager span')!;
    const link = () => document.querySelector('.cb-open-photo')!;
    await act(async () => { cover.dispatchEvent(new Event('load')); });
    await open('View gallery');
    expect(counter().textContent).toBe('Loading…');
    expect(link().getAttribute('aria-busy')).toBe('true');
    expect(document.querySelector('.cb-last')).toBe(cover);
    const second = image();
    await open('Next photo');
    expect(image().src).toBe(pic(3));
    await act(async () => { second.dispatchEvent(new Event('load')); });
    expect(counter().textContent).toBe('Loading…');
    expect(document.querySelector('.cb-last')).toBe(cover);
    await act(async () => { image().dispatchEvent(new Event('load')); });
    expect(counter().textContent).toBe('3 / 4');
    expect(link().getAttribute('aria-busy')).not.toBe('true');
    expect(document.querySelector('.cb-last')).toBeNull();
    expect(read).toHaveBeenCalledTimes(1);
  });

  it('returns to the visible photo immediately when reversing or losing a request', async () => {
    read.mockResolvedValue(album(4));
    await mount();
    await act(async () => { image().dispatchEvent(new Event('load')); });
    await swipe(80,230);
    const counter = () => document.querySelector('.cb-pager span')?.textContent;
    expect(counter()).toBe('Loading…');
    await open('Next photo');
    expect(image().src).toBe(pic(1));
    expect(counter()).toBe('1 / 4');
    await open('Next photo');
    await act(async () => { image().dispatchEvent(new Event('error')); });
    expect(image().src).toBe(pic(1));
    expect(counter()).toBe('1 / 3');
    await open('Next photo');
    expect(image().src).toBe(pic(3));
    await act(async () => { image().dispatchEvent(new Event('load')); });
    expect(counter()).toBe('2 / 3');
    expect(document.querySelector<HTMLAnchorElement>('.cb-links a')?.href).toBe(page);
  });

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
    await act(async () => { image().dispatchEvent(new Event('load')); });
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

describe('the source of a classified claim', () => {
  const ad: Listing = {
    ...listing, listing_url:'https://www.facebook.com/marketplace/item/1234567',
    discovery_source:'facebook_marketplace', listing_location:'Tulare, CA',
    city:null, state:null, latitude:null, longitude:null, condition_field:'vehicles.listing_title',
    running_phrase:'Runs & Drives', driving_phrase:'Runs & Drives',
  };
  const place = () => document.querySelector('.cb-place')!.textContent;
  const quote = () => document.querySelector('.cb-quote')!.textContent;

  it('lets a title and an unplaced area speak for themselves without inventing a seller quote or map point', async () => {
    await mount(ad);
    expect(place()).toBe('Listing area · Tulare, CA');
    expect(quote()).toBe('Listing title “Runs & Drives”');
    expect(ad).toMatchObject({ city:null, state:null, latitude:null, longitude:null });
    expect(document.querySelector('.cb-ask')!.getAttribute('href')).toBe(ad.listing_url);
    expect(document.querySelector('.cb-links a')!.getAttribute('href')).toBe(ad.listing_url);
    expect(read).not.toHaveBeenCalled();
  });

  it('preserves a matched place, mileage and captured seller text', async () => {
    await mount({ ...ad, city:'Brighton', state:'MO', mileage:43217,
      condition_field:'vehicle_observations.content_text', discovery_source:'craigslist', listing_url:page });
    expect(place()).toBe('Brighton, MO · 43,217 mi listed');
    expect(quote()).toBe('Seller “Runs & Drives”');
  });

  it('does not attribute a second phrase to the first field', async () => {
    await mount({ ...ad, condition_field:'vehicles.description' });
    expect(quote()).toBe('Description “Runs & Drives”');
    await mount({ ...ad, running_phrase:'Runs', driving_phrase:'I drive it to work' });
    expect(quote()).toBe('Listing “Runs” · “I drive it to work”');
    await mount({ ...ad, condition_field:null });
    expect(quote()).toBe('Listing “Runs & Drives”');
  });

  it('shows only a city and recognized state from free text', async () => {
    for (const bad of [null, 'CA', 'Tulare, XX', 'Tulare, CA 93274', '5 Main St, CA',
      'Call 555 123 0000', 'Near me', 'Tulare, CA, USA', 'Tulare\nContact, CA', 'https://example.test, CA']) {
      await mount({ ...ad, listing_location:bad });
      expect(place()).toBe('');
    }
    await mount({ ...ad, listing_location:'  Coeur d’Alene, ID ' });
    expect(place()).toBe('Listing area · Coeur d’Alene, ID');
  });
});
