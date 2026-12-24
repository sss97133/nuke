// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
vi.mock('../lib/supabase', () => ({ supabase: {} }));
import { AuctionCard, type MarketplaceAuction } from './AuctionMarketplace';

let root: Root, host: HTMLDivElement;
beforeEach(() => { (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true; host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host); });
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });

const now = Date.parse('2026-12-01T12:00:00Z');
const lot = (over: Partial<MarketplaceAuction> = {}): MarketplaceAuction => ({
  id: 'e-1', vehicle_id: 'v-1', platform: 'bat', source_url: 'https://bringatrailer.com/listing/1970-porsche-911t-targa/',
  end_time: '2026-12-03T16:00:00Z', current_price_cents: 4500000, currency_code: 'USD', bid_count: 12, comment_count: 30, no_reserve: false,
  vehicle: { id: 'v-1', year: 1970, make: 'PORSCHE', model: '911T', trim: 'Targa', mileage: 80000, primary_image_url: null }, ...over,
});
const render = (a: MarketplaceAuction) => act(async () => root.render(<MemoryRouter><AuctionCard auction={a} now={now} /></MemoryRouter>));

it('shows the car, the cited current bid, the time left and the source link', async () => {
  await render(lot());
  expect(host.querySelector('[data-testid="auction-identity"]')?.textContent).toBe('1970 Porsche 911T Targa');
  const price = host.querySelector('[data-testid="auction-price"]');
  expect(price?.textContent).toBe('Current bid $45,000');
  expect(price?.getAttribute('title')).toBe('Current bid on Bring a Trailer');
  expect(host.querySelector('[data-testid="auction-time-left"]')?.textContent).toBe('2d 4h left');
  const source = host.querySelector('a[data-testid="auction-source"]') as HTMLAnchorElement;
  expect(source.href).toBe('https://bringatrailer.com/listing/1970-porsche-911t-targa/');
  expect(source.textContent).toContain('View on Bring a Trailer');
  expect(host.textContent).not.toMatch(/reader|snapshot|receipt|discovery|queue|extract/i);
  // The source link is not nested inside the vehicle link.
  expect(source.closest('a[href="/vehicle/v-1"]')).toBeNull();
});

it('labels an ended lot by its outcome and a lot without bids plainly', async () => {
  await render(lot({ end_time: '2026-11-30T12:00:00Z', status: 'sold' }));
  expect(host.querySelector('[data-testid="auction-price"]')?.textContent).toBe('Sold for $45,000');
  expect(host.querySelector('[data-testid="auction-time-left"]')?.textContent).toBe('Ended');
  await render(lot({ end_time: '2026-11-30T12:00:00Z', status: 'reserve_not_met' }));
  expect(host.querySelector('[data-testid="auction-price"]')?.textContent).toBe('High bid $45,000');
  await render(lot({ current_price_cents: null }));
  expect(host.querySelector('[data-testid="auction-price"]')?.textContent).toBe('No bids yet');
});

it('shows the sale day, not a countdown, when the house gave no hour', async () => {
  await render(lot({ platform: 'mecum', end_time: '2026-12-02T06:00:00Z', sale_day: '2026-12-02' }));
  expect(host.querySelector('[data-testid="auction-time-left"]')?.textContent).toBe('Sells Dec 2');
  await render(lot({ platform: 'mecum', end_time: '2026-12-01T06:00:00Z', sale_day: '2026-12-01' }));
  expect(host.querySelector('[data-testid="auction-time-left"]')?.textContent).toBe('Sells today');
  await render(lot({ platform: 'mecum', end_time: '2026-11-30T06:00:00Z', sale_day: '2026-11-30' }));
  expect(host.querySelector('[data-testid="auction-time-left"]')?.textContent).toBe('Ended');
});
