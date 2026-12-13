// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, describe, it, expect, vi } from 'vitest';
import OrganizationSourceInventory, { currentSourceRows, type SourceInventory } from './OrganizationSourceInventory';
type Options = {
  queryFn: () => Promise<unknown>;
  refetchInterval: (query: { state: { data: unknown } }) => number | false;
};
const mock = vi.hoisted(() => ({
  query: {} as { data?: unknown; isError?: boolean }, rpc: vi.fn(), options: {} as Options,
}));
vi.mock('@tanstack/react-query', () => ({ useQuery: (options: Options) => {
  mock.options = options;
  return mock.query;
} }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: mock.rpc } }));
vi.mock('../PrefetchLink', () => ({ PrefetchLink: ({ to, children }: { to: string; children: React.ReactNode }) =>
  <a href={to}>{children}</a> }));
const data: SourceInventory = { source: 'mccormicks', checked_at: new Date().toISOString(), refresh_failed: false, stale: false,
  sales: [{ sale_key: 'mccormicks-91', name: 'Synthetic auction', starts_on: '2099-11-20', ends_on: '2099-11-22', location: 'Synthetic venue', source_url: 'https://www.classic-carauction.com/Auction-91', lots_listed: 1 },
    { sale_key: 'mccormicks-92', name: 'Later auction', starts_on: '2100-02-19', ends_on: '2100-02-21', location: 'Synthetic venue', source_url: 'https://www.classic-carauction.com/news_stories.cfm?newsid=1', lots_listed: null }],
  inventory: [
    { native_id: '1', source_url: 'https://www.classic-carauction.com/auction-cars?auctionid=1', inventory_kind: 'auction', sale_key: 'mccormicks-91', lot_number: '1', year: 1970, make: 'FORD', model: 'MUSTANG', source_status: 'scheduled', run_on: '2099-11-20', asking_amount: null, currency: null, vehicle_id: 'public-car' },
    { native_id: 'showroom:1', source_url: 'https://www.classic-carauction.com/Showroom-Inventory?sp=1&id=1', inventory_kind: 'showroom', sale_key: null, lot_number: '41', year: 2007, make: 'AUDI', model: 'A4', source_status: 'available', run_on: null, asking_amount: 8500, currency: null, vehicle_id: null },
    { native_id: 'showroom:2', source_url: 'https://www.classic-carauction.com/Showroom-Inventory?sp=1&id=2', inventory_kind: 'showroom', sale_key: null, lot_number: '42', year: 2008, make: 'AUDI', model: 'A4', source_status: 'sold', run_on: null, asking_amount: null, currency: null, vehicle_id: null },
  ] };
let root: Root | undefined;
let container: HTMLDivElement;
function renderPage(fallback?: React.ReactNode, initialFilter?: 'all' | 'auction', children?: React.ReactNode) { container=document.createElement('div'); document.body.appendChild(container); root=createRoot(container); act(()=>root!.render(<MemoryRouter><OrganizationSourceInventory organizationId="test" fallback={fallback} initialFilter={initialFilter}>{children}</OrganizationSourceInventory></MemoryRouter>)); return container; }
afterEach(()=>{ act(()=>root?.unmount()); root=undefined; document.body.innerHTML=''; });
describe('publisher schedule and inventory', () => {
  it('does not turn a missing first reading into an empty inventory count', () => {
    mock.query={data:{...data,checked_at:null,sales:[],inventory:[],stale:true}};renderPage(undefined,'auction',<p>Recorded auction results</p>);
    expect(container.querySelector('[role=status]')?.textContent).toContain('first complete source reading is pending');
    expect(container.querySelector('table')).toBeNull();
    expect(container.textContent).not.toContain('0 cars');
    expect(container.textContent).toContain('Recorded auction results');
  });
  it('opens the Auctions tab with auction entries selected', () => {
    mock.query={data};renderPage(undefined,'auction',<p>Recorded auction results</p>);
    expect(container.textContent).toContain('Recorded auction results');
    expect(container.querySelector('select')?.value).toBe('auction');
    expect(container.querySelectorAll('tbody tr')).toHaveLength(1);
    expect(container.querySelector('a[href="/vehicle/public-car"]')).toBeTruthy();
  });
  it('retains existing inventory for an organization without a publisher roster', () => {
    mock.query={data:null};renderPage(<p>Existing inventory</p>);
    expect(container.textContent).toBe('Existing inventory');
  });
  it('replaces legacy inventory with the publisher catalog used by overview', () => {
    mock.query={data};renderPage(<p>Existing inventory</p>);
    expect(container.textContent).not.toContain('Existing inventory');
    expect(container.querySelector('a[href="/vehicle/public-car"]')).toBeTruthy();
  });
  it('excludes sold showroom and ended-sale entries; filters by actual inventory type', () => {
    expect(currentSourceRows(data,'all','').map(r=>r.native_id)).toEqual(['1','showroom:1']);
    expect(currentSourceRows(data,'showroom','audi').map(r=>r.native_id)).toEqual(['showroom:1']);
    expect(currentSourceRows({...data,sales:[]},'all','').map(r=>r.native_id)).toEqual(['showroom:1']);
  });
  it('shows future unknown catalog, canonical link and source-only stock without a null vehicle route', () => {
    mock.query={ data };
    const container = renderPage();
    expect(container.textContent).toContain('Catalog not published');
    expect(container.querySelector('a[href="/vehicle/public-car"]')).toBeTruthy();
    expect(container.querySelector('a[href="/vehicle/null"]')).toBeNull();
    expect([...container.querySelectorAll('a')].filter(a=>a.textContent==='McCormick’s listing')).toHaveLength(2);
    act(()=>{ const select=container.querySelector('select')!; select.value='showroom'; select.dispatchEvent(new Event('change',{bubbles:true})); });
    expect(container.querySelector('a[href="/vehicle/public-car"]')).toBeNull();
  });
  it('keeps retained inventory visible with a delayed refresh warning', () => {
    mock.query={ data:{...data,stale:true,refresh_failed:true},isError:true };
    renderPage();
    expect(container.querySelector('[role=status]')?.textContent).toContain('last complete source reading');
    expect(container.textContent).toContain('Available showroom stock');
  });
});

describe('direct dealer publishing history', () => {
  const listing = {
    stock: 'aa:123', vehicle_id: '10000000-0000-4000-8000-000000000001',
    source_url: 'https://www.gatewayclassiccars.com/vehicles/aa/123/1966-ford',
    year: 1966, make: 'Ford', model: 'Mustang',
    readings: [
      { observed_at: '2025-01-03T12:00:00Z', ask_usd: 16500.50 },
      { observed_at: '2025-01-02T12:00:00Z', ask_usd: 18000 },
    ],
  };
  const history = {
    contract: 'direct_dealer_history_v1' as const, source: 'gateway-classic-cars' as const,
    organization_id: 'test', listings: [listing],
  };

  const read = (response: unknown) => {
    mock.rpc.mockResolvedValueOnce({ data: response, error: null });
    return mock.options.queryFn();
  };

  it('uses the existing RPC once, keeping the auction refresh separate', async () => {
    mock.query = { data: history };
    renderPage();
    await expect(read(history)).resolves.toEqual(history);
    expect(mock.rpc).toHaveBeenLastCalledWith('organization_source_inventory_read', { p_organization_id: 'test' });
    expect(mock.options.refetchInterval({ state: { data: history } })).toBe(false);
    expect(mock.options.refetchInterval({ state: { data } })).toBe(60_000);
  });

  it('links the exact source and public vehicle and keeps each quote on its own date', () => {
    mock.query = { data: history };
    const view = renderPage();
    expect(view.querySelector('summary')?.textContent).toContain('Ask $16,500.50');
    expect(view.querySelector('summary')?.textContent).toContain('Jan 3, 2025');
    expect(view.querySelector(`a[href="/vehicle/${listing.vehicle_id}"]`)).toBeTruthy();
    expect(view.querySelector(`a[href="${listing.source_url}"]`)?.textContent).toContain('123-AA');
    expect(view.querySelectorAll('time')).toHaveLength(2);
    expect(view.querySelector('ol li:last-child')?.textContent).toContain('$18,000');
    expect(view.textContent).not.toMatch(/sold|for sale|owner|seller|days on lot/i);
  });

  it('keeps a missing latest ask unknown even if there is an older amount', () => {
    mock.query = { data: { ...history, listings: [{ ...listing, readings: [
      { ...listing.readings[0], ask_usd: null }, listing.readings[1],
    ] }] } };
    const view = renderPage();
    expect(view.querySelector('summary')?.textContent).toContain('Ask not recorded');
    expect(view.querySelector('summary')?.textContent).not.toContain('$');
    expect(view.querySelector('ol')?.textContent).toContain('$18,000');
  });

  it('shows unpriced publishing evidence without borrowing the vehicle price', async () => {
    const streetside = { ...history, source: 'streetside-classics' as const, listings: [{
      ...listing, stock: '123-aa', source_url: 'https://www.streetsideclassics.com/vehicles/123-aa/1966-ford',
      readings: [{ ...listing.readings[0], ask_usd: null }],
    }] };
    mock.query = { data: streetside };
    const view = renderPage();
    await expect(read(streetside)).resolves.toEqual(streetside);
    expect(view.textContent).toContain('No asking prices recorded');
    expect(view.textContent).toContain('1 observation');
    expect(view.textContent).not.toContain('$');
  });

  it('rejects a wrong profile, wrong host, mismatched stock, malformed date, duplicate or unbounded readings', async () => {
    mock.query = {};
    renderPage();
    await expect(read({ ...history, organization_id: 'other' })).rejects.toThrow('Invalid source reading');
    await expect(read({ ...history, listings: [listing, listing] })).rejects.toThrow('Invalid source reading');
    for (const patch of [
      { source_url: listing.source_url.replace('.com/', '.com.invalid/') }, { source_url: 'javascript:alert(1)' },
      { source_url: listing.source_url + '?next=elsewhere' }, { stock: 'aa:456' }, { vehicle_id: '../other' },
      { readings: [] }, { readings: [...listing.readings].reverse() }, { readings: Array(7).fill(listing.readings[0]) },
      { readings: [{ observed_at: 'bad', ask_usd: null }] }, { readings: [{ ...listing.readings[0], ask_usd: -10 }] },
    ]) await expect(read({ ...history, listings: [{ ...listing, ...patch }] })).rejects.toThrow('Invalid source reading');
  });

  it('preserves the separate inventory tools', () => {
    mock.query = { data: history };
    expect(renderPage(<p>Existing inventory</p>).textContent).toBe('Existing inventory');
  });

  it('does not show dealer history under auctions', () => {
    mock.query = { data: history };
    expect(renderPage(<p>Existing auctions</p>, 'auction').textContent).toBe('Existing auctions');
  });

  it('withholds cached dealer data on a failed refresh or changed profile', () => {
    mock.query = { data: history, isError: true };
    const view = renderPage();
    expect(view.textContent).toBe('');
    mock.query = { data: { ...history, organization_id: 'another' } };
    act(() => root!.render(<MemoryRouter><OrganizationSourceInventory organizationId="test" /></MemoryRouter>));
    expect(view.textContent).toBe('');
  });
});
