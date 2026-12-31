// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

// Synthetic offline contracts; no production testimony is created.
const fixture = vi.hoisted(() => ({
  route: { vehicleId: 'offline-vehicle', obsId: 'offline-observation' },
  auth: { user: { id: 'viewer-a' } as { id: string } | null, loading: false }, read: vi.fn(), calls: [] as any[], history: [] as any[],
  rpcCalls: [] as any[], rpcResult: null as any, rpcReject: null as Error | null,
}));
vi.mock('../../hooks/useAuth', () => ({ useAuth: () => fixture.auth }));
vi.mock('react-router-dom', async original => ({
  ...await original<typeof import('react-router-dom')>(), useParams: () => fixture.route,
}));
vi.mock('../../lib/supabase', () => ({ supabase: { from(table: string) {
  const call = { table, filters: [] as any[], selected: '', limit: undefined as number | undefined,
    signal: undefined as AbortSignal | undefined };
  const query: any = {
    select: (selected: string) => { call.selected = selected; return query; },
    eq: (field: string, value: unknown) => { call.filters.push([field, value]); return query; },
    neq: () => query, filter: () => query, order: () => query,
    limit: (limit: number) => { call.limit = limit; return query; },
    abortSignal: (signal: AbortSignal) => { call.signal = signal; return query; },
    maybeSingle: () => query,
    then: (resolve: any, reject: any) => {
      fixture.calls.push(call); return Promise.resolve().then(() => fixture.read(call)).then(resolve, reject);
    },
  };
  return query;
}, rpc: (name: string, args: any) => ({ abortSignal: (signal: AbortSignal) => {
 fixture.rpcCalls.push({ name, args, signal });
 if (fixture.rpcReject) return Promise.reject(fixture.rpcReject);
 return Promise.resolve(fixture.rpcResult ?? { data: [{
  vehicle_id: args.p_vehicle_ids[0], schema_version: 'vehicle_data_model_v1', native_listing_history: {
   reader: 'cc_native_profile_history_v1', capture_limit: 50, has_more_captures: false, entries: fixture.history,
  },
 }], error: null }); } }) } }));
import ObservationPage from './ObservationPage';

const PARENT = 'offline-vehicle', OBS = 'offline-observation';
function observation(extra = {}) {
  return { id: OBS, vehicle_id: PARENT, kind: 'condition', observed_at: '2025-03-02T12:00:00Z',
    ingested_at: '2025-03-03T12:00:00Z', source_id: 'offline-source', confidence_score: 0,
    structured_data: { mileage: 731 }, is_superseded: false, superseded_by: null,
    observation_sources: { display_name: 'Offline source', slug: 'offline-source' }, ...extra };
}
function id(call: any, field = 'id') { return call.filters.find((f: any) => f[0] === field)?.[1]; }
function parent(call: any) { return { data: { id: id(call), year: 1965, make: 'Offline', model: 'Example' }, error: null }; }
let root: Root, host: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.auth = { user: { id: 'viewer-a' }, loading: false };
  fixture.route = { vehicleId: PARENT, obsId: OBS }; fixture.calls = []; fixture.history = [];
  fixture.rpcCalls = []; fixture.rpcResult = null; fixture.rpcReject = null; fixture.read.mockReset();
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: observation(), error: null });
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); });
async function mount() { await act(async () => root.render(<MemoryRouter><ObservationPage /></MemoryRouter>)); }

function sourceClaim(extra = {}) { return { observation_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', source_url: 'https://collectingcars.com/for-sale/fixture-car',
  source_listing_id: '1', source: 'collecting-cars', qualification: 'publisher_reported_unverified', reported_outcome: 'sold',
  reported_amount: 67500, reported_amount_kind: 'sale_price', currency: 'GBP', reported_event_at: '2019-06-06T15:02:00Z', source_captured_at: '2026-01-01T00:00:00Z',
  ingested_at: '2026-01-01T00:00:02Z', mileage: 283785, mileage_unit: 'mi', bid_count: 38, ...extra }; }

it('opens the exact public source claim without waiting for raw header or observation reads that never resolve', async () => {
 const claim = sourceClaim();
 fixture.route.obsId = claim.observation_id; fixture.history = [claim]; fixture.auth.user = null;
 fixture.read.mockImplementation(() => new Promise(() => {}));
 await mount();
 expect(host.textContent).toContain('67500'); expect(host.textContent).toContain('GBP');
 expect(host.textContent).toContain('2019-06-06T15:02:00.000Z');
 expect(host.textContent).toContain('Publisher report (unverified)');
 expect(host.textContent).toContain('283785'); expect(host.textContent).toContain('mi');
 expect(host.textContent).not.toContain('Private Seller');
 expect(fixture.calls).toEqual([]);
 expect(fixture.rpcCalls).toHaveLength(1);
 expect(fixture.rpcCalls[0].args).toEqual({ p_vehicle_ids: [PARENT], p_include_typed_claims: true, p_claim_cursor: {} });
 expect(fixture.rpcCalls[0].signal).toBeInstanceOf(AbortSignal);
 expect(host.querySelector('[role=status]')).toBeNull();
 expect(host.querySelector(`a[href="/vehicle/${PARENT}"]`)?.textContent).toBe('Vehicle');
});

it('keeps signed-in raw evidence ahead of an available sanitized claim', async () => {
 const claim = sourceClaim(); fixture.route.obsId = claim.observation_id; fixture.history = [claim];
 fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: observation({ id: claim.observation_id }), error: null });
 await mount();
 expect(host.textContent).toContain('731'); expect(host.textContent).not.toContain('67500');
 expect(fixture.rpcCalls).toEqual([]);
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
});

it('uses the original parent and raw-observation gates when no public claim matches', async () => {
 fixture.auth.user = null; fixture.history = [sourceClaim()];
 await mount();
 expect(host.textContent).toContain('731'); expect(host.textContent).not.toContain('67500');
 expect(fixture.rpcCalls).toHaveLength(1);
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
 expect(fixture.calls[1].filters).toContainEqual(['id', OBS]);
 expect(fixture.calls[1].filters).toContainEqual(['vehicle_id', PARENT]);
});

it.each([
 { data: null, error: null },
 { data: [{ vehicle_id: 'wrong-parent', schema_version: 'vehicle_data_model_v1' }], error: null },
])('refuses unavailable or foreign public reader responses before raw reads: %j', async result => {
 fixture.auth.user = null; fixture.rpcResult = result; await mount();
 expect(host.querySelector('[role=alert]')).not.toBeNull();
 expect(fixture.calls).toEqual([]); expect(host.textContent).not.toContain('private source');
 expect(host.textContent).not.toContain('67500');
});

it.each(['returned error', 'rejected transport'])('keeps ordinary anonymous evidence readable on RPC %s', async mode => {
 fixture.auth.user = null;
 if (mode === 'rejected transport') fixture.rpcReject = new Error('offline private source error');
 else fixture.rpcResult = { data: null, error: { message: 'offline private source error' } };
 await mount();
 expect(host.textContent).toContain('731'); expect(host.textContent).not.toContain('private source');
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
 expect(fixture.calls[0].signal).toBe(fixture.calls[1].signal);
 expect(fixture.rpcCalls[0].signal.aborted).toBe(true);
});

it.each(['unavailable RPC', 'absent public model'])('keeps raw parent visibility after %s', async mode => {
 fixture.auth.user = null;
 if (mode === 'unavailable RPC') fixture.rpcReject = new Error('offline transport');
 else fixture.rpcResult = { data: [], error: null };
 fixture.read.mockResolvedValue({ data: null, error: null }); await mount();
 expect(host.textContent).toContain('Vehicle unavailable.');
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles']);
 expect(host.querySelector('h1')).toBeNull();
});

it('retains ordinary public evidence when the optional profile model has no row', async () => {
 fixture.auth.user = null; fixture.rpcResult = { data: [], error: null }; await mount();
 expect(host.textContent).toContain('731');
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
});

async function openListing(fields: Record<string, unknown>, kind = 'listing') {
 fixture.auth.user = null;
 fixture.rpcResult = { data: [], error: null };
 fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call)
   : { data: observation({ kind, structured_data: fields }), error: null });
 await mount();
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
 return [...host.querySelectorAll('.evidence-field-row')].map(r => r.textContent);
}

it('keeps a broken odometer disclosure on the entered number in a listing observation', async () => {
 const rows = await openListing({ mileage: 79000, title_status: 'clean', odometer_broken: true, odometer_rolled_over: true });
 expect(rows.find(s => s?.includes('79,000'))).toContain('Odometer reported broken');
 expect(rows.some(s => s?.includes('Actual mileage unknown'))).toBe(true);
 expect(rows.some(s => s?.includes('rolled over'))).toBe(false);
 expect(rows.some(s => s?.includes('Title in ad') && s.includes('Clean'))).toBe(true);
});

it('cites the title field separately from prose and preserves the unqualified reading', async () => {
 const rows = await openListing({ title_status: ' Salvage ', mileage: 220000, description: 'Private seller details' });
 expect(rows).toContain('Title in adSalvage');
 expect(rows).toContain('Mileage220000');
 expect(host.textContent).not.toContain('Private seller details');
 expect(host.textContent).toContain('Nuke has not verified');
});

it('shows a rollover without inventing a missing number', async () => {
 expect(await openListing({ odometer_rolled_over: true })).toEqual(['Odometer in adReported rolled over']);
});

it('keeps arbitrary strings, nested flags and spoofed categories out of a listing', async () => {
 const rows = await openListing({ mileage: 18, title_status: 'salvage Owner Example', odometer_broken: 'false',
   odometer_rolled_over: { value: true }, reported_title: 'Owner Example', title_as_listed: 'Owner Example' });
 expect(rows).toEqual(['Mileage18']);
 expect(host.textContent).not.toContain('Owner Example');
});

it('does not make a listing out of a different observation with the same keys', async () => {
 expect(await openListing({ mileage: 18, title_status: 'clean', odometer_broken: true, kind: 'listing' }, 'condition'))
   .toEqual(['Mileage18']);
});

it('bounds a stalled public RPC to three seconds and aborts it before raw fallback succeeds', async () => {
 vi.useFakeTimers(); fixture.auth.user = null; fixture.rpcResult = new Promise(() => {});
 await mount(); expect(fixture.calls).toEqual([]);
 await act(async () => { await vi.advanceTimersByTimeAsync(2_999); });
 expect(fixture.calls).toEqual([]);
 await act(async () => { await vi.advanceTimersByTimeAsync(1); });
 expect(fixture.rpcCalls[0].signal.aborted).toBe(true);
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
 expect(host.textContent).toContain('731'); expect(host.querySelector('[role=status]')).toBeNull();
});

it('keeps the original ten-second whole deadline after a stalled public RPC', async () => {
 vi.useFakeTimers(); fixture.auth.user = null; fixture.rpcResult = new Promise(() => {});
 fixture.read.mockImplementation(call => new Promise((_, reject) => call.signal.addEventListener('abort', () => reject(new Error('offline timeout')), { once: true })));
 await mount();
 await act(async () => { await vi.advanceTimersByTimeAsync(3_000); });
 expect(fixture.calls.map(c => c.table)).toEqual(['vehicles']);
 await act(async () => { await vi.advanceTimersByTimeAsync(6_999); });
 expect(host.querySelector('[role=alert]')).toBeNull();
 await act(async () => { await vi.advanceTimersByTimeAsync(1); });
 expect(fixture.calls[0].signal.aborted).toBe(true);
 expect(host.querySelector('[role=alert]')).not.toBeNull();
 expect(host.querySelector('[role=status]')).toBeNull();
});

it('gates the parent before reading the observation and binds both URL IDs', async () => {
  await mount();
  expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'vehicle_observations']);
  expect(fixture.calls[1].filters).toContainEqual(['id', OBS]);
  expect(fixture.calls[1].filters).toContainEqual(['vehicle_id', PARENT]);
  expect(fixture.calls.every(c => c.signal instanceof AbortSignal)).toBe(true);
  expect(host.querySelector('h1')?.textContent).toBe('Condition observation');
  expect(host.textContent).toContain('731');
  expect(host.textContent).toContain('0%');
  expect(host.textContent).toContain('offline-source');
});

it.each([
  { data: null, error: null },
  { data: null, error: { message: 'offline sensitive SQL and contact' } },
  { data: { id: 'offline-other-vehicle' }, error: null },
])('stops denied, failed or wrong parent responses before any child request: %j', async result => {
  fixture.read.mockResolvedValue(result); await mount();
  expect(fixture.calls.map(c => c.table)).toEqual(['vehicles']);
  expect(host.querySelector('h1')).toBeNull();
  expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.textContent).not.toContain('sensitive');
  expect(host.textContent).not.toContain('731');
});

it.each([{ vehicle_id: 'offline-other-vehicle' }, { id: 'offline-other-observation' }])(
  'refuses a payload that contradicts the requested observation/vehicle binding: %j', async extra => {
    fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: observation(extra), error: null });
    await mount();
    expect(host.textContent).toContain('Observation unavailable for this vehicle.');
    expect(host.querySelector('h1')).toBeNull();
    expect(host.textContent).not.toContain('731');
  },
);

it.each([
  { data: null, error: null },
  { data: null, error: { message: 'offline private source and SQL' } },
])('keeps missing and failed children unavailable with sanitized messages: %j', async result => {
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : result);
  await mount();
  expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.textContent).not.toContain('private source');
  expect(host.textContent).not.toContain('SQL');
  expect(host.querySelector('h1')).toBeNull();
});

it('handles a rejected transport and finishes loading without exposing the error', async () => {
  fixture.read.mockRejectedValue(new Error('offline secret transport detail')); await mount();
  expect(host.textContent).toContain('Unable to load this observation. Try again.');
  expect(host.textContent).not.toContain('secret');
  expect(host.querySelector('[role=status]')).toBeNull();
});

it('withholds previous observation and related links when the route changes', async () => {
  await mount();
  let resolve: (value: any) => void = () => {};
  fixture.read.mockImplementation(() => new Promise(r => { resolve = r; }));
  fixture.route = { vehicleId: 'offline-next-vehicle', obsId: 'offline-next-observation' };
  await mount();
  expect(host.textContent).not.toContain('731');
  expect(host.textContent).not.toContain('Offline Example');
  expect(host.querySelector('h1')).toBeNull();
  await act(async () => resolve({ data: null, error: { message: 'offline sensitive failure' } }));
  expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.textContent).not.toContain('731');
});

it('ignores a cancelled parent completion and never starts its child query', async () => {
  let release: (value: any) => void = () => {};
  fixture.read.mockImplementation(call => id(call) === PARENT
    ? new Promise(r => { release = r; }) : { data: null, error: null });
  await mount();
  const oldSignal = fixture.calls[0].signal;
  fixture.route = { vehicleId: 'offline-next-vehicle', obsId: 'offline-next-observation' }; await mount();
  expect(oldSignal.aborted).toBe(true);
  await act(async () => release({ data: { id: PARENT }, error: null }));
  expect(fixture.calls.every(c => c.table === 'vehicles')).toBe(true);
  expect(host.querySelector('h1')).toBeNull();
});

it('ignores a late child when only the observation ID changes', async () => {
  let release: (value: any) => void = () => {};
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call)
    : id(call) === OBS ? new Promise(r => { release = r; })
    : { data: observation({ id: 'offline-next-observation', structured_data: { mileage: 902 } }), error: null });
  await mount();
  const oldSignal = fixture.calls.find(c => c.table === 'vehicle_observations').signal;
  fixture.route = { vehicleId: PARENT, obsId: 'offline-next-observation' }; await mount();
  expect(oldSignal.aborted).toBe(true);
  expect(host.textContent).toContain('902');
  await act(async () => release({ data: observation(), error: null }));
  expect(host.textContent).toContain('902');
  expect(host.textContent).not.toContain('731');
  expect(host.textContent).not.toContain(`id: ${OBS}`);
});

it('scopes supersession and related queries and refuses foreign lineage rows', async () => {
  fixture.read.mockImplementation(call => {
    if (call.table === 'vehicles') return parent(call);
    if (id(call) === OBS) return { data: observation({ superseded_by: 'offline-successor',
      structured_data: { mileage: 731, supersedes_original_id: 'offline-original', merchant: 'Offline workshop' } }), error: null };
    if (call.limit === 10) return { data: [observation({ id: 'offline-related' }), observation({ id: 'offline-foreign', vehicle_id: 'offline-other-vehicle' })], error: null };
    return { data: observation({ id: id(call), vehicle_id: 'offline-other-vehicle' }), error: null };
  });
  await mount();
  expect(fixture.calls.filter(c => c.table === 'vehicle_observations').every(c => id(c, 'vehicle_id') === PARENT)).toBe(true);
  expect(host.querySelector('a[href*="offline-related"]')).not.toBeNull();
  expect(host.querySelector('a[href*="offline-foreign"]')).toBeNull();
  expect(host.querySelector('a[href*="offline-original"]')).toBeNull();
  expect(host.querySelector('a[href*="offline-successor"]')).toBeNull();
});

it('keeps valid same-vehicle supersession links drillable', async () => {
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call)
    : { data: observation({ id: id(call), superseded_by: id(call) === OBS ? 'offline-successor' : null }), error: null });
  await mount();
  expect(host.querySelector('a[href$="/observation/offline-successor"]')).not.toBeNull();
});

it.each(['vehicles', 'vehicle_observations'])('ends a stalled %s reader at a finite deadline rather than claiming an empty result', async table => {
  vi.useFakeTimers();
  fixture.read.mockImplementation(call => call.table !== table ? parent(call)
    : new Promise((_, reject) => call.signal.addEventListener('abort', () => reject(new Error('offline timeout')), { once: true })));
  await mount();
  await act(async () => { await vi.advanceTimersByTimeAsync(10_000); });
  expect(fixture.calls.map(c => c.table)).toEqual(table === 'vehicles' ? ['vehicles'] : ['vehicles', 'vehicle_observations']);
  expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.querySelector('[role=status]')).toBeNull();
  expect(host.querySelector('h1')).toBeNull();
});


it('clears prior viewer data immediately on logout and while the next read is pending', async () => {
  await mount();
  expect(host.textContent).toContain('731');
  let finish: (value: any) => void = () => {};
  fixture.read.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
  fixture.auth = { user: null, loading: false };
  await mount();
  expect(host.textContent).not.toContain('731');
  expect(host.querySelector('[role=status]')).not.toBeNull();
  await act(async () => finish({ data: null, error: null }));
  expect(host.querySelector('[role=alert]')).not.toBeNull();
});
it('waits for auth resolution and preserves the reader on a same-ID session refresh', async () => {
  fixture.auth.loading = true; await mount();
  expect(fixture.calls).toHaveLength(0);
  fixture.auth.loading = false; await mount();
  const calls = fixture.calls.length;
  fixture.auth = { user: { id: 'viewer-a' }, loading: false };
  await mount(); expect(fixture.calls).toHaveLength(calls);
  expect(host.textContent).toContain('731');
  fixture.auth.loading = true; await mount();
  expect(host.textContent).not.toContain('731');
});

it('does not publish a late viewer-A observation after viewer B replaces the reader', async () => {
  let release: (v: any) => void = () => {};
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : new Promise(resolve => { release = resolve; }));
  await mount(); const oldSignal = fixture.calls.find(call => call.table === 'vehicle_observations').signal;
  fixture.auth.user = { id: 'viewer-b' };
  fixture.read.mockResolvedValue({ data: null, error: null });
  await mount(); expect(oldSignal.aborted).toBe(true);
  await act(async () => release({ data: observation(), error: null }));
  expect(host.querySelector('h1')).toBeNull(); expect(host.textContent).not.toContain('731');
});
it('reports unavailable linked observations while retaining the visible observation and retries', async () => {
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call)
    : id(call) === OBS ? { data: observation({ superseded_by: 'next-report' }), error: null }
    : { data: null, error: { message: 'private linked query error' } });
  await mount();
  expect(host.textContent).toContain('731');
  expect(host.textContent).toContain('Linked observations could not be read completely');
  expect(host.textContent).not.toContain('private linked query error');
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: observation(), error: null });
  await act(async () => [...host.querySelectorAll<HTMLButtonElement>('button')].find(button => button.textContent === 'Retry linked observations')!.click());
  expect(host.textContent).not.toContain('Linked observations could not be read completely');
  expect(host.textContent).toContain('731');
});
