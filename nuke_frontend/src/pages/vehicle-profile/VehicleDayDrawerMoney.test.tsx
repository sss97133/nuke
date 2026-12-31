// @vitest-environment jsdom
import React, { act, useLayoutEffect } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ client: null as any }));
vi.mock('../../lib/supabase', () => ({ get supabase() { return fixture.client; } }));
vi.mock('../../hooks/useVehiclePermissions', () => ({ useVehiclePermissions: () => ({
  isOwner: false, hasContributorAccess: false, contributorRole: null, canEdit: false,
}) }));
vi.mock('../../hooks/useAdminAccess', () => ({ useAdminAccess: () => ({ isAdmin: false }) }));
vi.mock('../../hooks/useViewHistory', () => ({ useViewHistory: () => ({ recordView() {}, endView() {} }) }));
vi.mock('./hooks/useVehicleIntel', () => ({ useVehicleIntel: () => ({ vehicleIntel: null, vehicleIntelLoading: false }) }));
import { VehicleProfileProvider, useVehicleProfile } from './VehicleProfileContext';
import BarcodeTimeline from './BarcodeTimeline';

const day = '2026-10-02', lotUrl = 'https://bringatrailer.com/listing/synthetic-money-lot/';
let root: Root, host: HTMLDivElement, queryClient: QueryClient, current: ReturnType<typeof useVehicleProfile>;
let vehicleId: string, serial = 0, path: 'rpc' | 'fallback', row: any, extraSessions: any[], nativeEvents: any[];
let includeAuction: boolean;
let requests: { method: string; url: URL; body: any; authorization: string | null }[];
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
const photo = () => ({ id: 'synthetic-photo', image_url: 'https://photos.test/synthetic.jpg', vehicle_id: vehicleId,
  is_primary: true, source: 'manual', vehicle_zone: 'ext_front', taken_at: `${day}T12:00:00Z` });
const vehicle = () => ({ id: vehicleId, is_public: true, year: 1966, make: 'Ford', model: 'Mustang', auction_currency: 'EUR', price_currency: 'GBP',
  listing_url: includeAuction ? lotUrl : null });
function Probe() {
  const profile = useVehicleProfile(); useLayoutEffect(() => { current = profile; });
  return <BarcodeTimeline />;
}
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  window.history.replaceState({}, '', '/');
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} });
  vi.spyOn(HTMLElement.prototype, 'clientWidth', 'get').mockReturnValue(800);
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue({ measureText: (text: string) => ({ width: text.length * 5 }) } as any);
  vi.useFakeTimers(); vi.setSystemTime(new Date('2026-10-18T12:00:00Z'));
  vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => setTimeout(() => cb(Date.now()), 0));
  vi.stubGlobal('cancelAnimationFrame', (id: number) => clearTimeout(id));
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Real network forbidden'); }));
  const cache = new Map<string, string>();
  vi.stubGlobal('localStorage', { getItem: (key: string) => cache.get(key) ?? null,
    setItem: (key: string, value: string) => cache.set(key, value), removeItem: (key: string) => cache.delete(key) });
  vehicleId = `00000000-0000-0000-0000-${String(++serial).padStart(12, '0')}`;
  path = 'rpc'; requests = []; extraSessions = []; nativeEvents = []; includeAuction = false;
  row = { id: 'synthetic-session', vehicle_id: vehicleId, session_date: day, title: 'Synthetic recorded work',
    work_type: 'work', image_count: 0, duration_minutes: 60, total_parts_cost: 25, total_labor_cost: 100,
    total_job_cost: 125, work_description: 'Synthetic fixture only', status: 'completed', session_type: 'manual' };
  fixture.client = createClient('https://timeline-cost.test', 'synthetic-anon', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: `synthetic-cost-${serial}` },
    global: { fetch: async (input, init) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      const method = init?.method ?? (input instanceof Request ? input.method : 'GET');
      const body = typeof init?.body === 'string' ? JSON.parse(init.body) : null;
      requests.push({ method, url, body, authorization: new Headers(init?.headers).get('authorization') });
      const endpoint = url.pathname.replace('/rest/v1/', '');
      const allowedRpc = ['get_vehicle_profile_data', 'get_vehicle_day_depth', 'get_vehicle_days', 'get_daily_work_receipt', 'vehicle_timeline_rows'];
      if (method !== 'GET' && method !== 'HEAD' && !(method === 'POST' && allowedRpc.some(name => endpoint === `rpc/${name}`))) {
        return json({ code: '42501', message: 'Synthetic transport denies every write and function' }, 403);
      }
      if (endpoint === 'rpc/get_vehicle_profile_data') return path === 'fallback' ? json({ code: '57014', message: 'synthetic fallback' }, 500)
        : json({ vehicle: vehicle(), images: [photo()], timeline_events: nativeEvents, work_sessions: [row, ...extraSessions], stats: { comment_count: 0, observation_count: 0 } });
      if (endpoint === 'vehicles') return json(url.searchParams.get('select') === 'id' ? [{ id: vehicleId }] : vehicle());
      if (endpoint === 'auction_comments') return json(includeAuction && !url.searchParams.has('id') ? [{ id: '00000000-0000-4000-8000-000000000001', vehicle_id: vehicleId, posted_at: `${day}T18:00:00Z`, comment_type: 'bid', bid_amount: 95, source_url: lotUrl, bat_comment_id: 321, author_username: 'Synthetic bidder' }] : []);
      if (endpoint === 'auction_events_canonical') return json(includeAuction ? [{ id: 'synthetic-auction', source: 'bat', source_url: lotUrl, outcome: 'sold', winning_bid: 95 }] : []);
      if (endpoint === 'vehicle_events') return json(includeAuction ? [{ id: 'synthetic-event', source_platform: 'bat', source_url: lotUrl, started_at: `${day}T12:00:00Z`, ended_at: `${day}T20:00:00Z`, event_status: 'sold' }] : []);
      if (endpoint === 'rpc/get_daily_work_receipt') return json({ photos: [] });
      if (endpoint === 'vehicle_images') return json([photo()]);
      if (endpoint === 'rpc/vehicle_timeline_rows') return json(nativeEvents);
      if (endpoint === 'work_sessions') {
        const fields = url.searchParams.get('select')!.split(',');
        return json([row, ...extraSessions].map(session => Object.fromEntries(fields.filter(f => f in session).map(f => [f, session[f]]))));
      }
      return json([]);
    } },
  });
  const user = { id: '00000000-0000-0000-0000-000000000099' };
  const session = { user, access_token: 'test-token', expires_at: 9999999999 };
  vi.spyOn(fixture.client.auth, 'getSession').mockResolvedValue({ data: { session }, error: null });
  vi.spyOn(fixture.client.auth, 'getUser').mockResolvedValue({ data: { user }, error: null });
  vi.spyOn(fixture.client.auth, 'onAuthStateChange').mockReturnValue({ data: { subscription: { unsubscribe() {} } } } as any);
  const channel: any = { on: () => channel, subscribe: () => channel };
  vi.spyOn(fixture.client, 'channel').mockReturnValue(channel); vi.spyOn(fixture.client, 'removeChannel').mockResolvedValue('ok');
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
  queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: Infinity } } });
});
afterEach(async () => {
  await act(async () => root.unmount()); queryClient.clear(); host.remove();
  expect(globalThis.fetch).not.toHaveBeenCalled();
  expect(requests.some(r => r.url.pathname.startsWith('/functions/'))).toBe(false);
  expect(requests.filter(r => r.method === 'POST' && !r.url.pathname.includes('/rpc/')).every(r =>
    ['/rest/v1/vehicle_views', '/rest/v1/user_presence'].includes(r.url.pathname))).toBe(true);
  vi.useRealTimers(); vi.unstubAllGlobals(); vi.restoreAllMocks();
});
async function showDay() {
  // The actual lazy-loaded day consumer is preloaded without replacing its implementation.
  await Promise.all([import('./VehicleDayDrawer'), import('./AuctionSequenceBand')]);
  await act(async () => root.render(<QueryClientProvider client={queryClient}><MemoryRouter initialEntries={[`/vehicle/${vehicleId}`]}>
    <Routes><Route path="/vehicle/:vehicleId" element={<VehicleProfileProvider><Probe /></VehicleProfileProvider>} /></Routes>
  </MemoryRouter></QueryClientProvider>));
  await act(async () => { await vi.advanceTimersByTimeAsync(5); });
  expect(current.session?.user?.id).toBe('00000000-0000-0000-0000-000000000099');
  await act(async () => (host.querySelector('[aria-label="Vehicle timeline"]') as HTMLButtonElement).click());
  await act(async () => (host.querySelector(`[data-date="${day}"]`) as HTMLElement).click());
  await act(async () => { await vi.advanceTimersByTimeAsync(5); });
  const work = current.timelineEvents.find(event => event.id === row.id)!;
  expect(work.metadata).toMatchObject({ total_job_cost: row.total_job_cost, total_parts_cost: row.total_parts_cost, total_labor_cost: row.total_labor_cost });
  expect(requests.find(r => r.url.pathname.endsWith('/rpc/get_vehicle_profile_data'))?.authorization).toBe('Bearer test-token');
  const wsReads = requests.filter(r => r.url.pathname === '/rest/v1/work_sessions');
  expect(wsReads).toHaveLength(path === 'rpc' ? 0 : 1);
  if (wsReads.length) expect(wsReads[0].url.searchParams.get('or')).toBe('(session_type.is.null,session_type.not.in.(imessage_sync,baseline_backfill))');
  return { projected: work.cost_amount, text: host.querySelector('[data-day-drawer]')?.textContent ?? '' };
}

function valueText(title: string): string {
  const label = [...host.querySelectorAll('[data-day-drawer] span')].find(node => node.textContent === title);
  return label?.nextElementSibling?.textContent ?? '';
}
function facets(): string {
  return [...host.querySelectorAll('[data-day-drawer] span')].find(node => /^WORK \d+$/.test(node.textContent ?? ''))?.parentElement?.textContent ?? '';
}
const retainedEvent = (currency: unknown, extra: Record<string, unknown> = {}) => ({ id: 'synthetic-retained-amount', event_date: day,
  event_type: 'service', title: 'Synthetic retained amount', cost_amount: 800, cost_currency: currency, ...extra });

it.each(['rpc', 'fallback'] as const)('keeps %s recorded job total once without inventing its currency or a day aggregate', async mode => {
  path = mode; const actual = await showDay();
  expect({ amount: actual.projected, individual: valueText(row.title), facets: facets() }).toEqual({ amount: 125,
    individual: expect.stringContaining('125 (currency unknown)'), facets: 'WORK 1' });
});
it.each(['rpc', 'fallback'] as const)('does not infer %s work currency from retained metadata, vehicle price or another row', async mode => {
  path = mode; row.cost_currency = 'USD'; row.metadata = { cost_currency: 'USD' }; nativeEvents = [retainedEvent('EUR')];
  await showDay(); expect(valueText(row.title)).toContain('125 (currency unknown)'); expect(valueText(row.title)).not.toContain('USD');
});
it.each(['rpc', 'fallback'] as const)('keeps individual mixed %s work amounts without claiming a complete unit-compatible total', async mode => {
  path = mode; extraSessions = [{ ...row, id: 'second', title: 'Second retained work', total_job_cost: 75 },
    { ...row, id: 'unknown', title: 'Unknown retained work', total_job_cost: null }];
  nativeEvents = [retainedEvent('EUR', { event_type: 'work_session', title: 'Explicit EUR work', cost_amount: 50 })];
  const actual = await showDay(); expect(actual.projected).toBe(125);
  expect({ first: valueText(row.title), second: valueText('Second retained work'), explicit: valueText('Explicit EUR work'), facets: facets() }).toEqual({
    first: expect.stringContaining('125 (currency unknown)'), second: expect.stringContaining('75 (currency unknown)'),
    explicit: expect.stringContaining('50 EUR'), facets: 'WORK 4' });
  expect(actual.text).toContain('Unknown retained work');
});
it.each(['rpc', 'fallback'] as const)('uses explicit retained currency in both %s timeline event paths', async mode => {
  path = mode; row.total_job_cost = null; nativeEvents = [retainedEvent('USD'), retainedEvent(' EUR ', { id: 'eur', title: 'Explicit EUR amount', cost_amount: 42.5 })];
  await showDay(); expect(valueText('Synthetic retained amount')).toContain('800 USD'); expect(valueText('Explicit EUR amount')).toContain('43 EUR');
  expect(current.timelineEvents.find(event => event.id === 'eur')).toEqual(nativeEvents[1]);
});
it.each([null, '', '   ', 42, {}, 'US dollars'])('does not invent USD for missing/blank/unusable retained currency %j', async currency => {
  row.total_job_cost = null; nativeEvents = [retainedEvent(currency)]; await showDay();
  expect(valueText('Synthetic retained amount')).toContain('800 (currency unknown)'); expect(valueText('Synthetic retained amount')).not.toContain('$');
});
it.each(['rpc', 'fallback'] as const)('preserves existing %s fractional rounding on individual unknown-unit amounts', async mode => {
  path = mode; row.total_job_cost = 125.5; const actual = await showDay(); expect(actual.projected).toBe(125.5);
  expect(valueText(row.title)).toContain('126 (currency unknown)');
});
it.each(['rpc', 'fallback'] as const)('keeps zero and absent %s amounts omitted while work/duration stay useful', async mode => {
  path = mode; row.total_job_cost = 0; extraSessions = [{ ...row, id: 'absent', title: 'Absent total work', total_job_cost: null }];
  nativeEvents = [retainedEvent('USD', { cost_amount: 0 })]; const actual = await showDay();
  expect(actual.projected).toBe(0); expect(valueText(row.title)).toContain('1h 0m'); expect(actual.text).toContain('Absent total work');
  expect(actual.text).not.toContain('currency unknown'); expect(actual.text).not.toContain('$0'); expect(facets()).toBe('WORK 2');
});
it('preserves known USD native auction bids and their original source links', async () => {
  row.total_job_cost = null; includeAuction = true; await showDay();
  expect(host.querySelector('.day-drawer__auction-row')?.textContent).toContain('BID $95');
  expect(host.querySelector('.day-drawer__auction-row a')?.getAttribute('href')).toBe(`${lotUrl}#comment-321`);
});
