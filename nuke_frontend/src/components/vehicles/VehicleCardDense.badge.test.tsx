// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import VehicleCardDense from './VehicleCardDense';

/** The price badge names the kind of money it shows. A bare number was nine kinds at once. */
describe('VehicleCardDense price badge', () => {
  let root: Root, container: HTMLDivElement;
  class Observer { observe() {} unobserve() {} disconnect() {} takeRecords() { return []; } }
  beforeEach(() => {
    (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
    vi.stubGlobal('IntersectionObserver', Observer);
    vi.stubGlobal('ResizeObserver', Observer); container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container); });
  afterEach(async () => { await act(async () => root.unmount()); container.remove(); vi.unstubAllGlobals(); });

  async function render(extra: Record<string, unknown>) {
    const vehicle: any = { id: 'v-badge', year: 1973, make: 'Porsche', model: '911', ...extra };
    await act(async () => { root.render(<MemoryRouter><VehicleCardDense vehicle={vehicle} /></MemoryRouter>); });
    return (container.textContent || '').replace(/\s+/g, ' ');
  }

  it('labels an estimate as one', async () => {
    const text = await render({ current_value: 31911 });
    expect(text).toMatch(/EST\s*\$31,911/);
  });
  it('labels an asking price when the vehicle is for sale', async () => {
    const text = await render({ asking_price: 55000, is_for_sale: true });
    expect(text).toMatch(/ASKING\s*\$55,000/);
  });
  it('labels a recorded sale', async () => {
    for (const said of [{ sale_status: 'sold' }, { auction_outcome: 'sold' }, { sale_status: 'available', auction_outcome: 'sold' }]) {
      expect(await render({ sale_price: 112800, ...said })).toMatch(/SOLD\s*\$112,800/);
    }
  });
  it('labels a sale price that equals the ask as the ask', async () => {
    const text = await render({ sale_price: 39500, asking_price: 39500, sale_status: 'available', source: 'facebook_marketplace' });
    expect(text).toMatch(/ASKING\s*\$39,500/);
    expect(text).not.toMatch(/SOLD/);
    const house = await render({ sale_price: 95200, asking_price: 95200, sale_status: 'available', discovery_source: 'broad_arrow' });
    expect(house).toMatch(/\$95,200/);
    expect(house).not.toMatch(/SOLD|ASKING/i);
  });
  it('prints an unexplained sale price without the word', async () => {
    const text = await render({ sale_price: 61000 });
    expect(text).toMatch(/\$61,000/);
    expect(text).not.toMatch(/SOLD|ASKING/);
  });
  it('labels the standing bid of an open lot as a bid', async () => {
    const text = await render({ current_bid: 967000, sale_status: 'auction_live',
      auction_end_date: new Date(Date.now() + 86_400_000).toISOString(), origin_metadata: { currency: 'USD' } });
    expect(text).toMatch(/BID\s*\$967,000/);
    expect(text).not.toMatch(/SOLD/);
  });
  it('prints a live lot\'s bid in its own currency, and the bare word when nobody has bid', async () => {
    const live = { sale_status: 'auction_live', auction_end_date: new Date(Date.now() + 86_400_000).toISOString() };
    expect(await render({ ...live, current_bid: 41000, origin_metadata: { currency: 'GBP' } })).toMatch(/BID\s*£41,000/);
    const quiet = await render(live);
    expect(quiet).toMatch(/BID/);
    expect(quiet).not.toMatch(/[$£]\d/);
  });
  it('prints an unsold lot\'s word with its own high bid, never the car\'s sale price', async () => {
    const lot = await render({ sale_status: 'not_sold', auction_outcome: 'reserve_not_met', lot_result: 'RESERVE NOT MET', high_bid: 26000 });
    expect(lot).toMatch(/RESERVE NOT MET\s*\$26,000/);
    const row = await render({ sale_price: 29200, sale_status: 'available', auction_outcome: 'reserve_not_met' });
    expect(row).toMatch(/RESERVE NOT MET/);
    expect(row).not.toMatch(/29,200|RESULT|SOLD/);
    expect(await render({ auction_outcome: 'no_sale', high_bid: 4000, origin_metadata: { currency: 'GBP' } })).toMatch(/NOT SOLD\s*£4,000/);
  });
  it('prints a sale after an unsold lot with its day', async () => {
    expect(await render({ sale_price: 63000, sale_status: 'sold', auction_outcome: 'sold', sold_on: '2026-11-04' })).toMatch(/SOLD\s*\$63,000 · Nov 4, 2026/);
    const noCurrency = await render({ sale_status: 'sold', auction_outcome: 'sold', sale_confirmed: true, sold_on: '2026-11-04' });
    expect(noCurrency).toMatch(/SOLD · Nov 4, 2026/);
    expect(noCurrency).not.toMatch(/\$/);
  });
  it('shows no badge when there is no money to show', async () => {
    const text = await render({});
    expect(text).not.toMatch(/\$\d/);
  });
});
