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

it('keeps the cited lot and vehicle sale days separate at the same amount', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.body.appendChild(document.createElement('div'));
  const root = createRoot(host);
  const sale = readPrice('Last recorded sale', 'sold', '2015-01-15T00:00:00+00:00');
  const url = 'https://www.bonhams.com/auction/22792/lot/45/example';
  const props = { vehicleId: fact.vehicle_id, label: 'Last recorded sale', format: String, extra: null };
  const show = async (on: string | null | undefined, base = sale, href = url,
    venue = 'Bonhams', precision: 'day' | 'unrecorded' = 'day') => {
    const eventDate = on == null ? on : { on, precision };
    const source = { ...base.source, label: venue, url: href, eventDate };
    const claim = { ...base, value: 70000, source };
    await act(async () => root.render(<HeaderPriceClaim {...props} claim={claim} />));
    const button = host.querySelector('button.k-claim__value') as HTMLButtonElement;
    await act(async () => button.click());
    const panel = document.querySelector('.k-claim__source');
    expect(panel?.querySelector('a.k-claim__link')?.getAttribute('href')).toBe(href);
    const text = panel?.textContent;
    await act(async () => button.click());
    return text;
  };
  try {
    const other = await show('2015-08-14');
    expect(host.textContent).toContain('Recorded sale');
    expect(host.textContent).not.toContain('Last recorded sale');
    expect(host.textContent).not.toContain('Sold Jan');
    expect(other).toContain('Sale event date (UTC)Aug 14, 2015');
    expect(other).toContain('Date on vehicle recordJan 15, 2015');
    const same = await show('2015-01-15');
    expect(host.textContent).toContain('Sold Jan 15, 2015');
    expect(same).toContain('Sale dateJan 15, 2015');
    expect(same?.match(/Jan 15/g)).toHaveLength(1);
    expect(await show(null)).toContain('Sale event date (UTC)unknown date');
    expect(host.textContent).toContain('Recorded sale');
    expect(await show('2015-02-31')).toContain('Sale event date (UTC)unknown date');
    expect(await show('2015-08-14', { ...sale, priceEvent: undefined, observed_at: null }))
      .toContain('Sale event date (UTC)Aug 14, 2015');
    expect(host.textContent).not.toContain('Sold Aug');
    expect(await show('2015-08-14', sale, 'https://bringatrailer.com/listing/example/', 'Bring a Trailer'))
      .toContain('Sale event date (UTC)Aug 14, 2015');
    expect(host.textContent).toContain('Recorded sale');
    expect(await show(null, sale, 'https://carsandbids.com/auctions/abcd/car', 'Cars & Bids'))
      .toContain('Sale event date (UTC)unknown date');
    expect(host.textContent).not.toContain('Sold Jan');
    const unmarked = await show('2015-08-14', sale, url, 'Auction', 'unrecorded');
    expect(unmarked).toContain('Event record (UTC)Aug 14, 2015');
    expect(unmarked).toContain('Exact sale day unconfirmed.');
    expect(unmarked).toContain('Date on vehicle recordJan 15, 2015');
    expect(host.textContent).toContain('Recorded sale');
    const onFile = await show('2015-01-15', sale, url, 'Auction', 'unrecorded');
    expect(host.textContent).toContain('Sale record · Jan 15, 2015');
    expect(onFile).toContain('Both records (UTC)Jan 15, 2015');
    expect(onFile).toContain('Exact sale day unconfirmed.');
    expect(onFile?.match(/Jan 15/g)).toHaveLength(1);
    // Older readers omit the event day. Keep their original behaviour.
    expect(await show(undefined)).toContain('Sale dateJan 15, 2015');
    expect(host.textContent).toContain('Last recorded sale');
  } finally { await act(async () => root.unmount()); host.remove(); vi.unstubAllGlobals(); }
});

it('says what the house sold it for when the price shown is that amount in dollars', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.body.appendChild(document.createElement('div'));
  const root = createRoot(host);
  const sale = readPrice('Last recorded sale', 'sold');
  const show = async (currency: string, amount: number) => {
    const source = { ...sale.source, label: 'Collecting Cars', url: 'https://collectingcars.com/for-sale/synthetic-lot',
      eventDate: { on: fact.bid_on, precision: 'unrecorded' as const }, reported: { amount, currency } };
    await act(async () => root.render(<HeaderPriceClaim vehicleId={fact.vehicle_id} label="Last recorded sale"
      format={() => '$60,955'} extra={null} claim={{ ...sale, source }} />));
  };
  try {
    await show('GBP', 48000);
    expect(host.textContent).toContain('Sale record · Dec 7, 2026 · £48,000');
    expect(host.textContent).toContain('$60,955');
    await act(async () => (host.querySelector('button.k-claim__value') as HTMLButtonElement).click());
    const panel = document.querySelector('.k-claim__source');
    expect(panel?.textContent).toContain('Sold for£48,000');
    expect(panel?.textContent).toContain('Shown in dollars at the sale day’s exchange rate.');
    await show('AUD', 40750);
    expect(host.textContent).toContain('Sale record · Dec 7, 2026 · AUD 40,750');
  } finally { await act(async () => root.unmount()); host.remove(); vi.unstubAllGlobals(); }
});

it('keeps the vehicle calendar day and currency warning for a source on a classified profile', async () => {
  const label = 'Last recorded sale · currency unrecorded';
  const on = '2026-12-26';
  const clock = on + 'T00:00:00+00:00';
  const sale = readPrice(label, 'sold', clock);
  expect(sale.priceEvent).toEqual({ kind: 'sold', on });
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.body.appendChild(document.createElement('div'));
  const root = createRoot(host);
  try {
    const claim = { ...sale, unit: '', source: { ...sale.source, label: 'Auction', eventDate: { on: '2026-12-27', precision: 'day' as const } } };
    await act(async () => root.render(<HeaderPriceClaim vehicleId={fact.vehicle_id} label={label}
      claim={claim} format={String} extra={null} />));
    expect(host.textContent).toContain('Recorded sale · currency unrecorded');
    expect(host.textContent).not.toContain('Sold Dec');
    expect(readPrice(label, 'sold', '2026-12-26T06:47:57Z').priceEvent).toBeUndefined();
  } finally { await act(async () => root.unmount()); host.remove(); vi.unstubAllGlobals(); }
});
