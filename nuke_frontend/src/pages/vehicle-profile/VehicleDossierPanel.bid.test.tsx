// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { expect, it, vi } from 'vitest';
import VehicleDossierPanel from './VehicleDossierPanel';

const state = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: state.rpc,
    from: () => ({ select: () => ({ eq: () => ({ order: () => ({ limit: async () => ({ data: [] }) }) }) }) }),
  },
  SUPABASE_ANON_KEY: 'fixture', getSupabaseFunctionsUrl: () => 'https://fixture.test',
}));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({
  vehicle: { id: fact.vehicle_id, year: 1973, make: 'Pontiac', model: 'Firebird' },
  auctionPulse: { current_bid: fact.price_amount, listing_url: fact.source_url, currency_code: 'CAD' },
}) }));
vi.mock('../../components/popups/usePopup', () => ({ usePopup: () => ({}) }));
vi.mock('./profileDocument', () => ({ useProfileRead: () => ({}) }));
vi.mock('./hooks/useFieldEvidence', () => ({ useFieldEvidence: () => ({ evidence: {} }) }));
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

it('shows the ended high bid, drops stale currency on read failure and stops asking after a later sale', async () => {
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
  try {
    await act(async () => root.render(<QueryClientProvider client={client}><MemoryRouter><VehicleDossierPanel /></MemoryRouter></QueryClientProvider>));
    await visible('$32,513');
    expect(host.textContent).toContain('HIGH BID');
    expect(host.textContent).not.toContain('CA$');
    expect(host.textContent).not.toContain('SALE PRICE');
    expect(state.rpc).toHaveBeenCalledWith('ended_bid_currency', { p_vehicle_id: fact.vehicle_id });
    failed = true;
    const refresh = () => client.invalidateQueries({ queryKey: ['vehicle-price-facts'] });
    await act(async () => { await refresh(); });
    await visible('32,513 (currency unrecorded)');
    await vi.waitFor(() => expect(state.rpc.mock.calls.filter(([name]) => name === 'ended_bid_currency')).toHaveLength(2));
    sold = true;
    await act(async () => { await refresh(); });
    await visible('SALE PRICE');
    expect(host.textContent).not.toContain('32,513');
    expect(state.rpc.mock.calls.filter(([name]) => name === 'ended_bid_currency')).toHaveLength(2);
  } finally {
    await act(async () => root.unmount());
    client.clear();
    vi.unstubAllGlobals();
  }
});
