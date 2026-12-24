// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { LiveRow } from './useLiveFloor';

const rows: LiveRow[] = [
  {
    id: 'veh-1',
    year: 1948,
    make: 'Chevrolet',
    model: 'Other Pickups',
    status: 'discovered',
    source: 'ebay_motors',
    sold_price: null,
    asking_price: 12500,
    primary_image_url: 'https://i.ebayimg.com/images/g/example/s-l1600.jpg',
    body_style: null,
  },
  {
    id: 'veh-2',
    year: 1991,
    make: 'Ford',
    model: 'ranger',
    status: 'discovered',
    source: 'gr_auto_gallery',
    sold_price: null,
    asking_price: null,
    primary_image_url: 'https://images.example.test/ranger.jpg',
    body_style: null,
  },
  {
    id: 'veh-3',
    year: 1970,
    make: 'Opel',
    model: 'GT',
    status: 'discovered',
    source: 'craigslist',
    sold_price: null,
    primary_image_url: null,
    body_style: null,
  },
];

vi.mock('./useLiveFloor', () => ({
  useLiveFloor: () => ({
    params: { sortBy: 'newest', sortDir: 'desc' },
    setParams: vi.fn(),
    rows,
    loading: false,
    error: null,
    newCount: 0,
    refresh: vi.fn(),
  }),
}));

vi.mock('../hooks/useIsMobile', () => ({
  useIsMobile: () => false,
}));

import LiveFloor from './LiveFloor';

let root: Root, host: HTMLDivElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

const render = () => act(() => root.render(<MemoryRouter><LiveFloor /></MemoryRouter>));

describe('LiveFloor cards', () => {
  it('shows a thumbnail, a formatted price or no-price label, and a human source — never slugs or long-press copy on desktop', () => {
    render();
    const text = host.textContent || '';

    expect(text).toContain('Live Floor');
    expect(text.toLowerCase()).not.toContain('long-press a rig');

    expect(text).toContain('1948 Chevrolet Pickup');
    expect(text).toContain('$12,500');
    expect(text).toContain('eBay Motors');
    expect(text).not.toContain('ebay_motors');

    expect(text).toContain('1991 Ford Ranger');
    expect(text).toContain('no price yet');
    expect(text).toContain('GR Auto Gallery');
    expect(text).not.toContain('gr_auto_gallery');

    // Cards without a photo are omitted.
    expect(text).not.toContain('Opel');

    const thumbs = [...host.querySelectorAll('a[href^="/vehicle/"] img')].filter((img) => img.getAttribute('alt'));
    expect(thumbs).toHaveLength(2);
    expect(thumbs[0].getAttribute('src')).toContain('ebayimg.com');
    expect(host.querySelector('a[href="/vehicle/veh-1"] img.live-floor__source-logo')?.getAttribute('src')).toBe('/source-logos/ebay_motors.png');

    expect(host.querySelectorAll('a[href^="/vehicle/"]').length).toBe(2);
  });

  it('points to the page that lists live auctions by closing time', () => {
    render();
    expect(host.querySelector('a[href="/auctions"]')?.textContent).toBe('Live auctions by closing time');
  });

  it('drops a card when its thumbnail fails to load', () => {
    render();
    const ranger = host.querySelector('a[href="/vehicle/veh-2"] img[alt="1991 Ford Ranger"]') as HTMLImageElement;
    expect(ranger).toBeTruthy();
    act(() => {
      ranger.dispatchEvent(new Event('error'));
    });
    expect(host.querySelector('a[href="/vehicle/veh-2"]')).toBeNull();
    expect(host.textContent).not.toContain('Ford Ranger');
    expect(host.querySelector('a[href="/vehicle/veh-1"]')).toBeTruthy();
  });
});
