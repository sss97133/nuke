// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { expect, it, vi } from 'vitest';
import { PopupStackProvider } from '../../components/popups/PopupStack';
import VehicleDossierPanel from './VehicleDossierPanel';

const state = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn(), route: '', liveUrl: '', read: undefined as unknown }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: state.rpc,
    from: state.from.mockImplementation(() => ({ select: () => ({ eq: () => ({ order: () => ({ limit: async () => ({ data: [] }) }) }) }) })),
  },
  SUPABASE_ANON_KEY: 'fixture', getSupabaseFunctionsUrl: () => 'https://fixture.test',
}));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({
  vehicleId: state.route || fact.vehicle_id,
  vehicle: { id: fact.vehicle_id, year: 1973, make: 'Pontiac', model: 'Firebird' },
  auctionPulse: state.liveUrl ? { platform: 'bat', listing_status: 'active', listing_url: state.liveUrl, current_bid: 33500 }
    : { current_bid: fact.price_amount, listing_url: fact.source_url, currency_code: 'CAD' },
}) }));
vi.mock('./profileDocument', () => ({ useProfileRead: () => ({ data: state.read }) }));
vi.mock('./hooks/useFieldEvidence', () => ({ useFieldEvidence: () => ({ evidence: {
  sale_price: { sources: [{ source_type: 'user_input', field_value: '90000' }], primary: { field_value: '90000' } },
} }) }));
vi.mock('./hooks/useFieldProvenance', async original => ({
  ...await original<typeof import('./hooks/useFieldProvenance')>(), useFieldProvenance: () => ({}),
}));

// Public vehicle_price_facts and the matching reader SELECT, checked 2026-12-13 UTC.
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

it('cites the ended bid, clears stale proof on mismatch, failure or switch and stops asking after sale', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const host = document.createElement('div');
  const root = createRoot(host);
  let failed = false;
  let sold = false;
  state.rpc.mockImplementation((name: string) => {
    if (name === 'vehicle_price_facts') return Promise.resolve({ data: [sold
      ? { ...fact, price_kind: 'sold', sold_amount: 40000, price_amount: 40000 } : fact] });
    if (name === 'ended_bid_currency') return Promise.resolve(failed ? { error: new Error('unavailable') } : { data: proof });
    return { abortSignal: () => Promise.resolve({ data: [] }) };
  });
  const visible = async (label: string) => vi.waitFor(async () => {
    await act(async () => { await new Promise(resolve => setTimeout(resolve, 5)); });
    expect(host.textContent).toContain(label);
  });
  const render = () => act(async () => root.render(<QueryClientProvider client={client}><MemoryRouter>
    <PopupStackProvider><VehicleDossierPanel /></PopupStackProvider>
  </MemoryRouter></QueryClientProvider>));
  const dialog = () => document.querySelector('[role="dialog"]');
  const open = async () => {
    const trigger = host.querySelector<HTMLElement>('[aria-label^="HIGH BID:"]')!;
    expect(trigger.closest('[data-field]')?.getAttribute('title')).toContain('Bring a Trailer');
    expect(host.querySelector('[aria-label="Show HIGH BID source claims"]')?.hasAttribute('disabled')).toBe(true);
    const calls = [state.rpc.mock.calls.length, state.from.mock.calls.length];
    await act(async () => trigger.click());
    expect(dialog()?.textContent).toContain('Reserve not met');
    expect(dialog()?.textContent).not.toMatch(/IMAGE CITATION|RECORDED VEHICLE VALUE|No source claim/i);
    expect(dialog()?.querySelector('a')?.getAttribute('href')).toBe(fact.source_url);
    expect([state.rpc.mock.calls.length, state.from.mock.calls.length]).toEqual(calls);
  };
  try {
    await render();
    await visible('$32,513');
    expect(host.textContent).toContain('HIGH BID');
    expect(host.textContent).not.toContain('CA$');
    expect(host.textContent).not.toContain('SALE PRICE');
    expect(state.rpc).toHaveBeenCalledWith('ended_bid_currency', { p_vehicle_id: fact.vehicle_id });
    await open();
    expect(dialog()?.textContent).toContain('$32,513 · Dec 7, 2026');
    expect(dialog()?.textContent).toContain('USD');
    expect(dialog()?.textContent).toContain('19:44 UTC');
    expect(dialog()?.textContent).toContain('07:17 UTC');
    expect(dialog()?.querySelector('a[href^="/stacks"]')?.getAttribute('href')).toBe(
      `/stacks/order-book/${fact.vehicle_id}?lot=${proof.auction_event_id}`);

    for (const data of [{ ...proof, amount: 32500 }, { ...proof, source_url: fact.source_url + '-2' }, null]) {
      await act(async () => {
        client.setQueriesData({ queryKey: ['ended-bid-currency'] }, () => data);
        await new Promise(resolve => setTimeout(resolve, 5));
      });
      expect(dialog()).toBeNull();
      await open();
      expect(dialog()?.textContent).toContain('currency unrecorded');
      expect(dialog()?.textContent).not.toMatch(/USD|captured|UTC/);
      expect(dialog()?.querySelector('a[href^="/stacks"]')).toBeNull();
    }
    await act(async () => { client.setQueriesData({ queryKey: ['ended-bid-currency'] }, () => proof); });
    await visible('$32,513');
    await open();
    state.route = '21622ea8-a847-4d70-9e31-a0eee8634b93';
    await render();
    expect(dialog()).toBeNull();
    expect(host.textContent).not.toContain('32,513');
    state.route = '';
    await render();
    await visible('$32,513');
    await open();
    failed = true;
    const refresh = () => client.invalidateQueries({ queryKey: ['vehicle-price-facts'] });
    await act(async () => { await refresh(); });
    await visible('32,513 (currency unrecorded)');
    expect(dialog()).toBeNull();
    await vi.waitFor(() => expect(state.rpc.mock.calls.filter(([name]) => name === 'ended_bid_currency')).toHaveLength(2));
    await open();
    sold = true;
    await act(async () => { await refresh(); });
    await visible('SALE PRICE');
    expect(host.querySelector('[aria-label="Show SALE PRICE source claims"]')?.hasAttribute('disabled')).toBe(false);
    expect(dialog()).toBeNull();
    expect(host.textContent).not.toContain('32,513');
    expect(state.rpc.mock.calls.filter(([name]) => name === 'ended_bid_currency')).toHaveLength(2);
  } finally {
    await act(async () => root.unmount());
    client.clear();
    vi.unstubAllGlobals();
  }
});

it('removes the stale bid from the dossier and retains only a cited prior sale while its source is current', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const host = document.createElement('div');
  const root = createRoot(host);
  const url = fact.source_url;
  const earlier = 'https://pcarmarket.com/auction/1973-example';
  const instant = proof.ended_at;
  const header = {
    kind: 'masthead',
    price: { source: { kind: 'listing', method: 'bid', url, label: 'Bring a Trailer' }, unit: 'USD',
      observed_at: instant, value: fact.price_amount },
    header_form: { version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only',
      appearance_id: '059af6aa-6515-4a46-9eb3-4629c8b88110',
      evidence: { vehicle_id: fact.vehicle_id, tracker_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88111',
        source_checked_at: proof.observed_at, source_url: url, source_listing_id: '34751',
        observation_id: '059af6aa-0000-4a46-9eb3-4629c8b88111', auction_event_id: proof.auction_event_id },
      items: [{ key: 'auction_state', origin: 'bat_public_live_v1', status: 'source_reported',
        value: { reported: 'reserve_not_met', result_kind: 'reserve_not_met', on: fact.bid_on,
          at: instant, currency: 'USD', amount: fact.price_amount }, action: { kind: 'source_listing', url } }],
    },
  };
  const doc = { vehicle_id: fact.vehicle_id, read_at: '2026-12-10T00:00:00Z' };
  const old = { unit: 'USD', value: 19200, observed_at: '2022-05-01T00:00:00+00:00',
    source: { kind: 'listing', method: 'sold', url: earlier } };
  const render = () => act(async () => root.render(<QueryClientProvider client={client}><MemoryRouter>
    <PopupStackProvider><VehicleDossierPanel /></PopupStackProvider>
  </MemoryRouter></QueryClientProvider>));
  state.route = '';
  state.rpc.mockClear().mockImplementation((name: string) => {
    if (name === 'vehicle_price_facts') return Promise.resolve({ data: [{ ...fact, price_live: true, price_amount: 29500 }] });
    return { abortSignal: () => Promise.resolve({ data: [] }) };
  });
  try {
    state.read = { ...doc, sections: [header] };
    await render();
    await vi.waitFor(() => expect(client.getQueryState(['vehicle-price-facts', fact.vehicle_id])?.status).toBe('success'));
    await render();
    expect(host.textContent).not.toMatch(/29,500|CURRENT BID|32,513|HIGH BID|SALE PRICE/);
    const withPrior = (prior_sale: unknown) => ({ ...doc, sections: [{ ...header, header_form: { ...header.header_form, prior_sale } }] });
    state.read = withPrior(old);
    await render();
    const sale = host.querySelector<HTMLElement>('[aria-label^="PRIOR SALE:"]')!;
    expect(sale.textContent).toContain('$19,200 · May 1, 2022');
    await act(async () => sale.click());
    expect(document.querySelector('[role="dialog"] a')?.getAttribute('href')).toBe(earlier);
    state.read = withPrior({ ...old, source: { ...old.source, url: 'javascript:void(0)' } });
    await render();
    expect(document.querySelector('[role="dialog"]')).toBeNull();
    expect(host.textContent).not.toContain('19,200');
    const current = header.header_form.items[0];
    const foreign = { ...header, price: { ...header.price, unit: 'EUR' }, header_form: { ...header.header_form,
      evidence: { ...header.header_form.evidence, binding: 'bat_relisted_native_bid_v1', comment_id: '979779' },
      items: [{ ...current, value: { ...current.value, currency: 'EUR' } }], prior_sale: old } };
    state.read = { ...doc, sections: [foreign] };
    await render();
    expect(host.textContent).not.toMatch(/CURRENT BID|29,500|€19,200|32,513/);
    const previous = host.querySelector<HTMLElement>('[aria-label^="PRIOR SALE:"]')!;
    expect(previous.textContent).toContain('$19,200 · May 1, 2022');
    await act(async () => previous.click());
    expect(document.querySelector('[role="dialog"] a')?.getAttribute('href')).toBe(earlier);
    state.read = withPrior({ ...old, sale_truth_role: 'unsupported' });
    await render();
    expect(host.textContent).not.toContain('19,200');
    state.read = withPrior({ ...old, sale_truth_role: 'hammer_unverified' });
    await render();
    const held = host.querySelector<HTMLElement>('[aria-label^="PRIOR SALE:"]')!;
    expect(held.textContent).toContain('$19,200 · May 1, 2022 · Unverified');
    await act(async () => held.click());
    const detail = document.querySelector('[role="dialog"]')!;
    expect(detail.textContent).toContain('Hammer price unverified');
    expect(detail.querySelector('[aria-label="May 1, 2022"]')).toBeTruthy();
    expect(detail.querySelector('a.k-claim__link')?.getAttribute('href')).toBe(earlier);
    expect(detail.textContent).not.toContain('Sold');
    state.read = undefined;
    await render();
    expect(host.textContent).toContain('CURRENT BID');
    state.liveUrl = url + '/';
    await render();
    expect(host.textContent).not.toMatch(/29,500|CURRENT BID|33,500/);
    state.liveUrl = url + '-4';
    await render();
    expect(host.textContent).toContain('CURRENT BID');
  } finally {
    state.liveUrl = '';
    state.read = undefined;
    await act(async () => root.unmount());
    client.clear();
    vi.unstubAllGlobals();
  }
});
