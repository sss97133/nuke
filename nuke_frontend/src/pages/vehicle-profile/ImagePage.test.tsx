// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
// Offline contracts only; no synthetic testimony is written to production.
const fixture = vi.hoisted(() => ({ route: { vehicleId: 'offline-vehicle', imageId: 'offline-image' }, auth: { user: { id: 'viewer-a' } as { id: string } | null, loading: false }, read: vi.fn(), calls: [] as any[] }));
vi.mock('../../hooks/useAuth', () => ({ useAuth: () => fixture.auth }));
vi.mock('react-router-dom', async original => ({ ...await original<typeof import('react-router-dom')>(), useParams: () => fixture.route }));
vi.mock('../../lib/supabase', () => {
  const from = (table: string) => {
    // vehicle_images_public is the table's rows through the view that strips withheld ai_scan_metadata paths; the fixture
    // answers it as vehicle_images and keeps the relation the page named.
    const call = { table: table === 'vehicle_images_public' ? 'vehicle_images' : table, relation: table, filters: [] as any[],
      selected: '', single: false, limit: 0, signal: undefined as AbortSignal | undefined };
    const query: any = {
      select: (s: string) => { call.selected = s; return query; },
      eq: (k: string, v: unknown) => { call.filters.push([k, v]); return query; },
      in: (k: string, v: unknown) => { call.filters.push([k, v]); return query; },
      limit: (n: number) => { call.limit = n; return query; },
      abortSignal: (s: AbortSignal) => { call.signal = s; return query; },
      maybeSingle: () => { call.single = true; return query; },
      then: (resolve: any, reject: any) => { fixture.calls.push(call); return Promise.resolve().then(() => fixture.read(call)).then(resolve, reject); },
    }; return query;
  };
  // vehicle_row_read answers the one-row raw vehicles read (the owner's purchase facts masked server-side).
  const rpc = (name: string, args: any) => {
    const query = from(name === 'vehicle_row_read' ? 'vehicles' : name);
    return query.select('*').eq('id', args?.p_vehicle_id).maybeSingle();
  };
  return { supabase: { from, rpc } };
});

import ImagePage, { OBSERVATION_SOURCE_PUBLIC_COLUMNS } from './ImagePage';
const VEHICLE = 'offline-vehicle', IMAGE = 'offline-image', SOURCE = 'https://example.invalid/offline.jpg';
function id(c: any, key = 'id') { return c.filters.find((f: any) => f[0] === key)?.[1]; }
function image(extra = {}) { return { id: IMAGE, vehicle_id: VEHICLE, image_url: SOURCE, source: 'offline-source', ...extra }; }
function read(c: any) {
  const row = c.table === 'vehicles' ? { id: id(c), year: 1965, make: 'Offline', model: 'Example' } : c.table === 'vehicle_images' ? image() : null;
  return { data: c.single ? row : row ? [row] : [], error: null };
}
let root: Root, host: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.auth = { user: { id: 'viewer-a' }, loading: false };
  fixture.route = { vehicleId: VEHICLE, imageId: IMAGE }; fixture.calls = []; fixture.read.mockReset(); fixture.read.mockImplementation(read);
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); });
async function mount() { await act(async () => root.render(<MemoryRouter><ImagePage /></MemoryRouter>)); }
it('attributes a stored image interpretation without presenting its gate status as factual verification', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images'
    ? { data: c.single ? image({ vision_gate_status: 'approved', vision_gate_agent_reasoning: 'Prior image interpretation', caption: 'Prior caption' }) : [], error: null }
    : read(c));
  await mount();
  expect(host.textContent).toContain('Recorded review: approved');
  expect(host.textContent).toContain('Stored review interpretation');
  expect(host.textContent).toContain('This prior interpretation may differ from later claim corrections');
  expect(host.querySelector('aside img')?.getAttribute('alt')).toBe('Recorded caption: Prior caption');
});
it.each([null, { id: 'viewer-a' }])('reads only vehicle identity and withholds over-returned private parent context for viewer %j', async user => {
  fixture.auth.user = user;
  fixture.read.mockImplementation(c => c.table === 'vehicles'
    ? { data: { id: VEHICLE, year: 1965, make: 'Offline', model: 'Example', notes: 'private-accounting-canary', search_vector: 'private-search-canary', provenance_metadata: { private: 'private-metadata-canary' } }, error: null }
    : read(c));
  await mount();
  const parentReads = fixture.calls.filter(c => c.table === 'vehicles');
  expect(parentReads).toHaveLength(1);
  expect(parentReads[0].selected).toBe('id, year, make, model, trim');
  expect(host.textContent).toContain('vehicles · identity fields');
  expect(host.textContent).not.toContain('private-accounting-canary');
  expect(host.textContent).not.toContain('private-search-canary');
  expect(host.textContent).not.toContain('private-metadata-canary');
  expect(host.querySelector('aside img')?.getAttribute('src')).toBe(SOURCE);
});
it('keeps the cited original visible and links the separately read same-vehicle replacement', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images'
    ? { data: c.single ? id(c) === 'replacement' ? { id: 'replacement', vehicle_id: VEHICLE } : image({ is_superseded: true, superseded_by: 'replacement', superseded_at: '2026-01-02T00:00:00Z' }) : [], error: null }
    : read(c));
  await mount();
  expect(host.querySelector('aside img')?.getAttribute('src')).toBe(SOURCE);
  expect(host.textContent).toContain('You are viewing the original cited record');
  expect(host.querySelector('a[href="/vehicle/offline-vehicle/image/replacement"]')).not.toBeNull();
  expect(fixture.calls.find(c => c.table === 'vehicle_images' && id(c) === 'replacement')?.filters).toContainEqual(['vehicle_id', VEHICLE]);
});
it.each([
  { data: { id: 'replacement', vehicle_id: 'foreign-vehicle' }, error: null },
  { data: { id: 'different-image', vehicle_id: VEHICLE }, error: null },
  { data: null, error: null },
  { data: null, error: { message: 'private replacement payload' } },
])('withholds a foreign, hidden or failed replacement without discarding the original: %j', async result => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images'
    ? id(c) === 'replacement' ? result : { data: c.single ? image({ is_superseded: true, superseded_by: 'replacement' }) : [], error: null }
    : read(c));
  await mount();
  expect(host.querySelector('aside img')?.getAttribute('src')).toBe(SOURCE);
  expect(host.querySelector('a[href*="/image/replacement"]')).toBeNull();
  expect(host.textContent).toContain('Replacement record unavailable for this vehicle');
  expect(host.textContent).not.toContain('private replacement payload');
});
it('gates the parent and image before dependent reads, including scoped raw refetches', async () => {
  await mount();
  expect(fixture.calls.slice(0, 2).map(c => c.table)).toEqual(['vehicles', 'vehicle_images']);
  expect(fixture.calls.filter(c => c.table === 'vehicle_images').every(c => id(c) === IMAGE && id(c, 'vehicle_id') === VEHICLE)).toBe(true);
  const scanReads = fixture.calls.filter(c => String(c.selected).includes('ai_scan_metadata') || c.selected === '*');
  expect(scanReads.length).toBeGreaterThan(0);
  expect(scanReads.filter(c => c.table === 'vehicle_images').every(c => c.relation === 'vehicle_images_public')).toBe(true);
  expect(fixture.calls.every(c => c.signal instanceof AbortSignal)).toBe(true);
  expect(host.querySelector('aside img')?.getAttribute('src')).toBe(SOURCE);
  expect(host.textContent).toContain('Device metadata'); expect(host.textContent).not.toContain('Chain of Custody');
  expect(host.textContent).toContain('bounded reads');
});
it.each([{ data: null, error: null }, { data: { id: 'offline-other-vehicle' }, error: null }, { data: null, error: { message: 'offline private contact and SQL' } }])('stops unavailable parent responses before any image/dependent query: %j', async result => {
  fixture.read.mockResolvedValue(result); await mount();
  expect(fixture.calls.map(c => c.table)).toEqual(['vehicles']); expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.querySelector('aside')).toBeNull(); expect(host.textContent).not.toContain('private contact');
});
it.each([{ vehicle_id: 'offline-other-vehicle' }, { id: 'offline-other-image' }])('refuses contradictory image identity: %j', async extra => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' ? { data: image(extra), error: null } : read(c)); await mount();
  expect(fixture.calls).toHaveLength(2); expect(host.textContent).toContain('Image unavailable for this vehicle.'); expect(host.querySelector('aside')).toBeNull();
});
it.each([{ data: null, error: null }, { data: null, error: { message: 'offline sensitive source' } }])('keeps absent and failed images unavailable: %j', async result => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' ? result : read(c)); await mount();
  expect(fixture.calls).toHaveLength(2); expect(host.querySelector('[role=alert]')).not.toBeNull(); expect(host.querySelector('aside')).toBeNull(); expect(host.textContent).not.toContain('sensitive');
});
it('links a recorded witness to its actual vehicle and does not invent a parent for NULL', async () => {
  fixture.read.mockImplementation(c => c.table === 'observation_witnesses' && c.selected !== '*' ? { data: [
    { witness_role: 'source_image', observation: { id: 'offline-other-observation', vehicle_id: 'offline-other-vehicle', kind: 'condition', structured_data: {} } },
    { witness_role: 'source_image', observation: { id: 'offline-parent-unknown', vehicle_id: null, kind: 'condition' } },
  ], error: null } : read(c)); await mount();
  expect(fixture.calls.find(c => c.table === 'observation_witnesses' && c.selected !== '*').selected).toContain('vehicle_id');
  expect(host.querySelector('a[href="/vehicle/offline-other-vehicle/observation/offline-other-observation"]')).not.toBeNull();
  expect(host.querySelector('a[href="/vehicle/offline-vehicle/observation/offline-other-observation"]')).toBeNull();
  expect(host.querySelector('a[href*="offline-parent-unknown"]')).toBeNull();
});
it('distinguishes failed raw/device reads from completed empty projections', async () => {
  fixture.read.mockImplementation(c => c.table === 'device_attributions' || c.table === 'observation_witnesses' && c.selected === '*' ? { data: null, error: { message: 'offline private permission' } } : read(c)); await mount();
  expect(host.querySelector('aside img')).not.toBeNull(); expect(host.textContent).toContain('Device metadata unavailable.');
  expect(host.textContent?.match(/Read unavailable/g)).toHaveLength(4); expect(host.textContent).not.toContain('0 rows returned'); expect(host.textContent).not.toContain('private permission');
});
it('retains distinct witness roles as links without counting them as independent observations', async () => {
  fixture.read.mockImplementation(c => c.table === 'observation_witnesses' && c.selected !== '*' ? { data: ['source_image','install_witness'].map(witness_role => ({
    witness_role, observation: { id: 'offline-shared-observation', vehicle_id: VEHICLE, kind: 'condition', structured_data: {} },
  })), error: null } : read(c));
  const errors = vi.spyOn(console, 'error');
  try {
    await mount();
    expect(host.querySelectorAll('a[href="/vehicle/offline-vehicle/observation/offline-shared-observation"]')).toHaveLength(2);
    expect(host.textContent).toContain('Recorded vehicle observation links · 2');
    expect(host.textContent).toContain('Independent support remains unassessed');
    expect(errors.mock.calls.some(call => String(call[0]).includes('same key'))).toBe(false);
  } finally { errors.mockRestore(); }
});
it('refuses foreign raw image and witness payloads that contradict the query filters', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' && !c.single ? { data: [image({ id: 'offline-foreign-image', caption: 'offline foreign payload' })], error: null }
    : c.table === 'observation_witnesses' && c.selected === '*' ? { data: [{ image_id: 'offline-foreign-image', observation_id: 'offline-foreign-observation' }], error: null } : read(c)); await mount();
  expect(host.querySelector('aside img')).not.toBeNull(); expect(host.textContent).not.toContain('offline foreign payload');
  expect(host.textContent).not.toContain('offline-foreign-observation'); expect(fixture.calls.some(c => c.table === 'vehicle_observations_read')).toBe(false);
});
it('withholds the previous image and substrate on a route change', async () => {
  await mount(); let release: (v: any) => void = () => {};
  fixture.read.mockImplementation(() => new Promise(r => { release = r; })); fixture.route = { vehicleId: 'offline-next-vehicle', imageId: 'offline-next-image' }; await mount();
  expect(host.querySelector('aside')).toBeNull(); expect(host.textContent).not.toContain('offline-source'); expect(host.textContent).not.toContain('bounded reads');
  await act(async () => release({ data: null, error: null })); expect(host.textContent).toContain('Vehicle unavailable.');
});
it('ignores a cancelled completion when only the image ID changes', async () => {
  let release: (v: any) => void = () => {};
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' && id(c) === IMAGE ? new Promise(r => { release = r; })
    : c.table === 'vehicle_images' ? { data: c.single ? image({ id: 'offline-next-image', image_url: 'https://example.invalid/next.jpg' }) : [], error: null } : read(c));
  await mount(); const oldSignal = fixture.calls.find(c => c.table === 'vehicle_images').signal;
  fixture.route = { vehicleId: VEHICLE, imageId: 'offline-next-image' }; await mount(); expect(oldSignal.aborted).toBe(true);
  await act(async () => release({ data: image(), error: null })); expect(host.querySelector('aside img')?.getAttribute('src')).toBe('https://example.invalid/next.jpg');
  expect(host.querySelector('a[href="'+SOURCE+'"]')).toBeNull();
});
it.each(['vehicles', 'vehicle_images'])('ends a stalled %s read at a finite deadline', async table => {
  vi.useFakeTimers(); fixture.read.mockImplementation(c => c.table === table ? new Promise((_, reject) => c.signal.addEventListener('abort', () => reject(new Error('offline secret timeout')), { once: true })) : read(c));
  await mount(); await act(async () => { await vi.advanceTimersByTimeAsync(10_000); });
  expect(host.querySelector('[role=alert]')).not.toBeNull(); expect(host.querySelector('[role=status]')).toBeNull(); expect(host.querySelector('aside')).toBeNull();
  expect(host.textContent).not.toContain('secret'); expect(fixture.calls.some(c => ['device_attributions','observation_witnesses'].includes(c.table))).toBe(false);
});


it('clears prior viewer data immediately on logout and while the next read is pending', async () => {
  await mount();
  expect(host.textContent).toContain('offline-source');
  let finish: (value: any) => void = () => {};
  fixture.read.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
  fixture.auth = { user: null, loading: false };
  await mount();
  expect(host.textContent).not.toContain('offline-source');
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
  expect(host.textContent).toContain('offline-source');
  fixture.auth.loading = true; await mount();
  expect(host.textContent).not.toContain('offline-source');
});

it('does not describe pending or failed device evidence as absent EXIF', async () => {
  let release: (v: any) => void = () => {};
  fixture.read.mockImplementation(c => c.table === 'device_attributions' ? new Promise(r => { release = r; }) : read(c));
  await mount();
  expect(host.querySelector('aside img')).not.toBeNull();
  expect(host.textContent).not.toContain('no EXIF');
  expect(host.textContent).toContain('Reading device metadata');
  await act(async () => release({ data: null, error: { message: 'private failure' } }));
  expect(host.textContent).toContain('Device metadata unavailable');
  expect(host.textContent).not.toContain('no EXIF');
  expect(host.textContent).not.toContain('private failure');
});
it('reports failed witness reads without claiming there are no related observations', async () => {
  fixture.read.mockImplementation(c => c.table === 'observation_witnesses' ? { data: null, error: { message: 'private permission failure' } } : read(c));
  await mount();
  expect(host.querySelector('aside img')).not.toBeNull();
  expect(host.textContent).toContain('Observation links unavailable');
  expect(host.textContent).not.toContain('private permission');
});

it('shows an empty projection only after its upstream reader succeeds', async () => {
  await mount();
  expect(host.textContent).toContain('0 rows returned');
  expect(host.textContent).toContain('No visible device metadata returned');
  expect(host.textContent).not.toContain('Read unavailable');
});
it('keeps the verified image when an optional detail transport rejects and retries with the existing reader', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' && !c.single ? Promise.reject(new Error('private detail failure')) : read(c));
  await mount();
  expect(host.querySelector('aside img')?.getAttribute('src')).toBe(SOURCE);
  expect(host.textContent).toContain('Record details could not be read completely');
  expect(host.textContent).not.toContain('private detail failure');
  fixture.read.mockImplementation(read);
  await act(async () => [...host.querySelectorAll<HTMLButtonElement>('button')].find(button => button.textContent === 'Retry details')!.click());
  expect(host.textContent).not.toContain('could not be read completely');
  expect(host.textContent).toContain('vehicle_images · 1 row');
});
it('refuses an unsafe original image URL while keeping the visible metadata', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' ? { data: c.single ? image({ image_url: 'javascript:alert(1)' }) : [], error: null } : read(c));
  await mount();
  expect(host.querySelector('aside img')).toBeNull();
  expect(host.querySelector('a[href^="javascript:"]')).toBeNull();
  expect(host.textContent).toContain('Original image URL unavailable');
});
it('does not publish a late viewer-A image after viewer B has replaced the reader', async () => {
  let release: (v: any) => void = () => {};
  fixture.read.mockImplementation(c => c.table === 'vehicle_images' ? new Promise(r => { release = r; }) : read(c));
  await mount();
  const oldSignal = fixture.calls.find(call => call.table === 'vehicle_images').signal;
  fixture.auth.user = { id: 'viewer-b' };
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? { data: null, error: null } : read(c));
  await mount(); expect(oldSignal.aborted).toBe(true);
  await act(async () => release({ data: image(), error: null }));
  expect(host.querySelector('aside')).toBeNull();
  expect(host.textContent).not.toContain('offline-source');
});

it('offers retry when only a raw relation read is unavailable', async () => {
  fixture.read.mockImplementation(c => c.table === 'observation_witnesses' && c.selected === '*' ? { data: null, error: { message: 'unavailable' } } : read(c));
  await mount();
  const retry = Array.from(host.querySelectorAll('button')).find(button => button.textContent === 'Retry details');
  expect(retry).toBeDefined(); expect(host.querySelector('aside img')).not.toBeNull();
  fixture.read.mockImplementation(read);
  await act(async () => retry!.click());
  expect(host.textContent).not.toContain('Read unavailable'); expect(host.textContent).not.toContain('Retry details');
});
it('reads the source registry by its viewer columns, never * or the internal ones', async () => {
  fixture.read.mockImplementation(c => c.table === 'observation_witnesses' && c.selected === '*' ? { data: [{ image_id: IMAGE, observation_id: 'offline-observation' }], error: null }
    : c.table === 'vehicle_observations_read' ? { data: [{ id: 'offline-observation', source_id: 'offline-source-id' }], error: null }
    : c.table === 'observation_sources' ? { data: [{ id: 'offline-source-id', slug: 'offline-source' }], error: null } : read(c));
  await mount();
  const reads = fixture.calls.filter(c => c.table === 'observation_sources');
  expect(reads).toHaveLength(1);
  expect(reads[0].selected).toBe(OBSERVATION_SOURCE_PUBLIC_COLUMNS);
  const cols = reads[0].selected.split(',').map((s: string) => s.trim());
  expect(cols).toHaveLength(24);
  for (const internal of ['*', 'notes', 'trust_factors']) expect(cols).not.toContain(internal);
});
it.each([
  ['bat_import', 'Capture time unknown.', 'taken ·'],
  ['user_upload', 'taken · 2026-04-08 12:45:00', 'Capture time unknown.'],
])('separates the %s clock from row creation', async (source, expected, absent) => {
  fixture.read.mockImplementation(c => c.table === 'vehicle_images'
    ? { data: c.single ? image({ source, taken_at: '2026-04-08T12:45:00Z', created_at: '2026-04-08T12:45:00Z' }) : [], error: null }
    : read(c));
  await mount();
  expect(host.textContent).toContain(expected);
  expect(host.textContent).not.toContain(absent);
  expect(host.textContent).toContain('created · 2026-04-08 12:45:00');
});
