// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { expect, it, vi } from 'vitest';
import { HeaderPriceClaim } from './HeaderPriceClaim';
import { profileDocumentFrom, type ProfileRead } from './profileDocument';

const state = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: state.rpc } }));

// Only the public tuple is reproduced. No page content or commenter data.
const fact = {
  vehicle_id: '20d21fb0-4651-4469-a0ba-e751309a1e54', source_url: 'https://bringatrailer.com/listing/1973-pontiac-firebird-26',
  price_kind: 'bid', price_live: false, outcome: 'reserve_not_met', price_amount: 32513, price_as_of: '2026-12-07T00:00:00+00:00',
  bid_on: '2026-12-07', bid_amount: 32513, bid_from: 'high_bid', sold_on: null, sold_amount: null, platform: 'user-submission',
};
const proof = {
  vehicle_id: fact.vehicle_id, source_url: fact.source_url, auction_event_id: '20f5a874-7ab5-465d-80b3-8fdc5bbf8e0b',
  amount: 32513, ended_at: '2026-12-07T19:44:00+00:00', observed_at: '2026-12-08T07:17:51.112096+00:00',
  currency_code: 'USD', basis: 'bat_reserve_not_met_offer_v1',
};

function readPrice(label = 'High bid', method = 'bid', clock = fact.price_as_of) {
  const section = profileDocumentFrom({
    vehicle_id: fact.vehicle_id, viewer: 'anon', read_at: proof.observed_at,
    sections: [{ kind: 'masthead', identity_source: { make: 'Pontiac', model: 'Firebird' },
      price: { value: fact.price_amount, unit: 'USD', trust: 0.7,
        source: { kind: 'listing', url: fact.source_url, method, label: 'USER SUBMISSION' },
        observed_at: clock }, priceLabel: label }],
  } as ProfileRead, false).sections[0];
  if (section.kind !== 'masthead' || !section.price) throw new Error('Missing header price');
  return section.price;
}

it('keeps the typed event day separate from timestamped observations', () => {
  expect(readPrice().priceEvent).toEqual({ kind: 'bid', on: fact.bid_on });
  expect(readPrice().observed_at).toBe(fact.price_as_of);
  expect(readPrice('Last recorded sale', 'sold').priceEvent).toEqual({ kind: 'sold', on: fact.bid_on });
  expect(readPrice('Current bid').priceEvent).toBeUndefined();
  expect(readPrice('Asking', 'ask').priceEvent).toBeUndefined();
  expect(readPrice('High bid', 'bid', '2026-12-07T01:00:00Z').priceEvent).toBeUndefined();
});

it('binds an ended bid to its price owner, lot and calendar day and shares the read', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} });
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const host = document.body.appendChild(document.createElement('div'));
  const root = createRoot(host);
  const props = { vehicleId: fact.vehicle_id, claim: readPrice(), label: 'Reserve not met',
    format: () => 'UNQUALIFIED', extra: null };
  let evidence = proof;
  state.rpc.mockImplementation(async (name: string) => ({ data: name === 'vehicle_price_facts' ? [fact] : evidence }));
  const render = async (second = false) => act(async () => root.render(<QueryClientProvider client={client}>
    <HeaderPriceClaim {...props} />{second && <HeaderPriceClaim {...props} />}
  </QueryClientProvider>));
  const settle = async (label: string) => vi.waitFor(async () => {
    await act(async () => { await new Promise(resolve => setTimeout(resolve, 5)); });
    expect(document.body.textContent).toContain(label);
  });
  try {
    await render();
    await settle('$32,513');
    await act(async () => host.querySelector('button')!.click());
    await settle('Bid dateDec 7, 2026');
    expect(document.body.textContent).toContain('Bring a Trailer · user submission');
    expect(document.body.textContent).toContain('Auction result · USD');
    expect(document.body.textContent).not.toContain('Watch sale moment');
    expect(document.body.textContent).not.toContain('Watch auction moment');
    expect(document.body.querySelector('a')?.href).toBe(fact.source_url);
    await render(true);
    expect(state.rpc.mock.calls.map(([name]) => name)).toEqual(['vehicle_price_facts', 'ended_bid_currency']);
    evidence = { ...proof, source_url: proof.source_url + '-other' };
    await act(async () => { await client.invalidateQueries({ queryKey: ['vehicle-price-facts'] }); });
    await settle('Currency unrecorded');
    await vi.waitFor(() => expect(state.rpc.mock.calls).toHaveLength(4));
    expect(document.body.textContent).not.toContain('$32,513');
    expect(document.body.textContent).not.toContain('Bring a Trailer · user submission');
  } finally {
    await act(async () => root.unmount());
    host.remove();
    client.clear();
    vi.unstubAllGlobals();
  }
});

it('dates the specific Cars & Bids sale without claiming it is the latest transaction', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.body.appendChild(document.createElement('div'));
  const root = createRoot(host);
  const sale = readPrice('Last recorded sale', 'sold');
  const claim = { ...sale, source: { ...sale.source, url: 'https://carsandbids.com/auctions/3abcdefg/truck' } };
  const props = { vehicleId: fact.vehicle_id, label: 'Last recorded sale', format: String, extra: null };
  try {
    await act(async () => root.render(<HeaderPriceClaim {...props} claim={claim} />));
    expect(host.textContent).toContain('Sold Dec 7, 2026');
    expect(host.textContent).not.toContain('Last recorded sale');
    await act(async () => root.render(<HeaderPriceClaim {...props} claim={{ ...claim, priceEvent: undefined }} />));
    expect(host.textContent).toContain('Recorded sale');
    expect(host.textContent).not.toContain('Dec 7');
  } finally { act(() => root.unmount()); host.remove(); vi.unstubAllGlobals(); }
});
