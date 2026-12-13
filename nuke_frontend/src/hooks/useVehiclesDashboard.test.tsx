import { sortVehicles } from './useVehiclesDashboard';
// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ rows: {} as Record<string, any[]>, fail: '', forbiddenVehicleColumns: [] as string[], calls: [] as any[], hold: null as Promise<void> | null, rpcHolds: {} as Record<string, Promise<void>> }));
vi.mock('../lib/supabase', () => ({ supabase: {
  auth: {
    getUser: async () => ({ data: { user: { id: 'user' } }, error: null }),
    // Garage actions mount the account-bound upload queue alongside the dashboard.
    getSession: async () => ({ data: { session: { user: { id: 'user' }, access_token: 'fixture-user' } }, error: null }),
    onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
  },
  from: (table: string) => {
    let rows = fixture.rows[table] ?? [];
    let denied = false;
    const q: any = { then: (fn: any) => Promise.resolve(fixture.hold).then(() => ({
      data: table === fixture.fail || denied ? null : rows,
      error: table === fixture.fail || denied ? { message: 'permission denied' } : null,
    })).then(fn) };
    q.select = (...args: any[]) => {
      fixture.calls.push([table, 'select', ...args]);
      denied = table === 'vehicles' && args[0].split(',').some((column: string) => fixture.forbiddenVehicleColumns.includes(column.trim()));
      return q;
    };
    q.eq = (key: string, value: any) => { rows = rows.filter(r => r[key] === value); return q; };
    q.in = (key: string, values: any[]) => { rows = rows.filter(r => values.includes(r[key])); return q; };
    q.gte = (key: string, value: any) => { rows = rows.filter(r => r[key] >= value); return q; };
    q.order = () => q;
    q.limit = () => q;
    return q;
  },
  rpc: (name: string, params: unknown) => {
    fixture.calls.push(['rpc', name, params]);
    if (name === 'get_user_garage') {
      let rows = [...(fixture.rows.garage_records ?? [])];
      let limit = Infinity;
      const q: any = {
        order: (key: string) => { rows.sort((a, b) => a[key].localeCompare(b[key])); return q; },
        limit: (value: number) => { limit = value; return q; },
        gt: (key: string, value: string) => { rows = rows.filter(row => row[key] > value); return q; },
        then: (fn: any) => Promise.resolve(fixture.hold).then(() => ({
          data: fixture.fail === name ? null : rows.slice(0, limit),
          error: fixture.fail === name ? { message: 'read failed' } : null,
        })).then(fn),
      };
      return q;
    }
    return Promise.resolve(fixture.rpcHolds[name] ?? fixture.hold).then(() => ({
      data: fixture.fail === name ? null : name === 'get_my_garage_owner_corrections' ? fixture.rows.garage_owner_corrections ?? []
        : name === 'get_first_image_batch' ? (fixture.rows.garage_covers ?? []).filter(row => (params as any).vehicle_ids.includes(row.vehicle_id))
        : name === 'get_vehicle_contribution_days_batch' ? (fixture.rows.garage_timelines ?? []).filter(row => (params as any).p_vehicle_ids.includes(row.vehicle_id))
        : name === 'get_vehicle_class_prices' ? (fixture.rows.vehicle_class_prices ?? []).filter(row => (params as any).p_vehicle_ids.includes(row.vehicle_id)) : [],
      error: fixture.fail === name ? { message: 'read failed' } : null,
    }));
  },
} }));

import { includeGarageRecords, resolveGarageRelationships, useVehiclesDashboard } from './useVehiclesDashboard';
import { GarageVehicleCard } from '../components/vehicles/GarageVehicleCard';
import GarageTab from '../components/garage/GarageTab';

const now = new Date('2026-10-07T12:00:00Z');
const period = (changes: Record<string, unknown> = {}) => ({
  id: 'period', vehicle_id: 'car', role: 'verified_owner', is_current: true,
  start_date: '2020-01-01', end_date: null, verification_id: 'proof', created_at: '2020-02-01T00:00:00Z',
  ...changes,
});
const proof = (changes: Record<string, unknown> = {}) => ({
  id: 'proof', vehicle_id: 'car', status: 'approved', expires_at: '2027-01-01T00:00:00Z',
  verification_category: 'title_document', title_document_url: 'https://example.test/title', ...changes,
});

it('keeps ended ownership despite an approval and uses the acquisition clock', () => {
  const result = resolveGarageRelationships([period({ is_current: false, end_date: '2023-01-01' })], [proof()], [], now);
  expect(result.get('car')).toMatchObject({ type: 'PREVIOUSLY OWNED', source: 'ownership',
    id: 'period', start_date: '2020-01-01', end_date: '2023-01-01' });
});

it('selects reacquisition over earlier periods independently of row order', () => {
  const rows = [period({ id: 'old', is_current: false, end_date: '2023-01-01' }),
    period({ id: 'new', start_date: '2024-01-01' })];
  for (const input of [rows, [...rows].reverse()]) {
    expect(resolveGarageRelationships(input, [proof()], [], now).get('car'))
      .toMatchObject({ type: 'VERIFIED OWNER', id: 'new', start_date: '2024-01-01' });
  }
});

it('does not promote expired, mismatched, unverified or unknown roles to verified ownership', () => {
  expect(resolveGarageRelationships([period()], [proof({ expires_at: '2025-01-01' })], [], now).get('car')?.type).toBe('OWNERSHIP CLAIM');
  expect(resolveGarageRelationships([period()], [proof({ vehicle_id: 'other' })], [], now).get('car')?.type).toBe('OWNERSHIP CLAIM');
  for (const role of ['unverified_claim', 'photographer', null]) {
    expect(resolveGarageRelationships([period({ role })], [], [], now).get('car')?.type).toBe('OWNERSHIP CLAIM');
  }
  expect(resolveGarageRelationships([], [proof({ expires_at: '2025-01-01' })], [], now).get('car')?.type).toBe('OWNERSHIP CLAIM');
});

it('retains a current title when another period row only records photography', () => {
  expect(resolveGarageRelationships([period({ role: 'photographer' })], [proof()], [], now).get('car'))
    .toMatchObject({ type: 'VERIFIED OWNER', source: 'verification', id: 'proof' });
});

it('keeps a recorded disposal authoritative when a later row only records photography', () => {
  const rows = [period({ id: 'ended', is_current: false, end_date: '2023-01-01' }),
    period({ id: 'photo', role: 'photographer', start_date: '2025-01-01' })];
  for (const input of [rows, [...rows].reverse()]) {
    expect(resolveGarageRelationships(input, [proof()], [], now).get('car'))
      .toMatchObject({ type: 'PREVIOUSLY OWNED', id: 'ended' });
  }
});

it('retains a declared prior relationship without inventing its dates or an acquisition', () => {
  const result = resolveGarageRelationships([], [], [{ id: 'discovery', vehicle_id: 'car' }], now);
  expect(result.get('car')).toMatchObject({ type: 'PREVIOUSLY OWNED', start_date: null, end_date: null });
  expect(resolveGarageRelationships([period({ start_date: '2027-01-01' })], [], [], now).get('car')?.type).toBe('OWNERSHIP CLAIM');
});

it('requires current title proof for either ownership role, preserving unsupported claims', () => {
  for (const role of ['owner', 'verified_owner', 'co_owner', 'co-owner']) {
    for (const changes of [{ verification_category: 'custody_evidence' },
      { verification_category: null }, { title_document_url: null },
      { title_document_url: 'iphoto://local' }, { expires_at: 'malformed' }]) {
      expect(resolveGarageRelationships([period({ role })], [proof(changes)], [], now).get('car')?.type)
        .toBe('OWNERSHIP CLAIM');
    }
    expect(resolveGarageRelationships([period({ role, verification_id: null })], [], [], now).get('car')?.type)
      .toBe('OWNERSHIP CLAIM');
  }
  expect(resolveGarageRelationships([period({ role: 'co_owner' })], [proof()], [], now).get('car')?.type)
    .toBe('CO-OWNER');
  expect(resolveGarageRelationships([period({ verification_id: null })], [proof()], [], now).get('car')?.type)
    .toBe('VERIFIED OWNER');
});

it('keeps a photo-backed co-owner account record findable outside owned and asset totals', async () => {
  seedGarage();
  fixture.rows.vehicle_ownerships = [period({ owner_profile_id: 'user', role: 'co_owner', verification_id: null })];
  fixture.rows.ownership_verifications = [];
  fixture.rows.garage_records = [{ vehicle_id: 'car', relationship: 'owner' }];
  await act(async () => root.render(<Harness />));
  expect(state.vehicles.find(v => v.id === 'car')?.relationship_type).toBe('OWNERSHIP CLAIM');
  expect(state.totalEstimatedValue).toBe(0);
  expect(state.data?.my_vehicles).toEqual([]);
  await act(async () => root.render(<MemoryRouter><GarageTab dashboard={state} /></MemoryRouter>));
  expect(container.querySelector('a[href="/vehicle/car"]')).not.toBeNull();
});

let state: ReturnType<typeof useVehiclesDashboard>, root: Root, container: HTMLDivElement;
const snapshots: { viewer: string | null; ids: string[]; loading: boolean; dataIds: string[]; sources: string[]; warnings: string[]; error: string | null }[] = [];
function Harness({ viewer = 'user', scope = 'all' }: { viewer?: string | null; scope?: 'all' | 'ownership' }) {
  state = useVehiclesDashboard(viewer, scope);
  snapshots.push({viewer, ids: state.vehicles.map(v => v.id), loading: state.isLoading,
    dataIds: state.data?.my_vehicles.map(v => v.vehicle_id) ?? [], sources: state.unresolvedSources?.map(s => s.id) ?? [],
    warnings: state.warnings ?? [], error: state.error});
  return null;
}
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.rows = {}; fixture.fail = ''; fixture.forbiddenVehicleColumns = []; fixture.calls = []; fixture.hold = null; fixture.rpcHolds = {}; snapshots.length = 0;
  container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

function seedGarage() {
  fixture.rows.ownership_verifications = [proof({ user_id: 'user', expires_at: null })];
  fixture.rows.vehicle_ownerships = [period({ owner_profile_id: 'user', role: 'owner' }),
    period({ id: 'ended', vehicle_id: 'old', owner_profile_id: 'user', is_current: false, end_date: '2023-01-01' })];
  fixture.rows.vehicles = ['car', 'old'].map(id => ({ id, year: 1970, make: 'Example', model: 'Car', status: 'active',
    current_value: 999999, purchase_price: 5000, image_count: 4, primary_image_url: 'photo',
    created_at: '2025-01-01', updated_at: '2026-01-01' }));
  fixture.rows.vehicle_class_prices = ['car', 'old'].map(vehicle_id => ({ vehicle_id, status: 'priced', value: 12000,
    value_low: 10000, value_high: 14000, n: 6, subject_class: 'build', basis: 'median of 6 sold comps of the same build class',
    blocked_reason: null, computed_at: '2026-10-06T00:00:00Z' }));
  fixture.rows.garage_covers = ['car', 'old'].map(vehicle_id => ({ vehicle_id, image_url: 'photo' }));
}

it('reuses the evidence fold for Owned consumers when work relationships fail', async () => {
  // Work relationships (documenting, consigned) are now fetched even in ownership scope,
  // but failure is non-fatal — evidence-based ownership still works.
  seedGarage(); fixture.fail = 'get_user_garage';
  await act(async () => root.render(<Harness scope="ownership" />));
  expect(state.error).toBeNull();
  expect(state.vehicles.find(v => v.id === 'car')?.relationship_type).toBe('VERIFIED OWNER');
  expect(fixture.calls.filter(call => call[0] === 'rpc').map(call => call[1]))
    .toEqual(['get_my_garage_owner_corrections', 'get_user_garage']);
});

it('finds created zero-photo profiles and contributed records without promoting either to ownership', async () => {
  seedGarage();
  fixture.rows.garage_records = [
    { vehicle_id: 'created-record', relationship: 'profile_record' },
    { vehicle_id: 'contributed-record', relationship: 'contributor' },
    { vehicle_id: 'car', relationship: 'profile_record' },
  ];
  fixture.rows.vehicles.push(...['created-record', 'contributed-record'].map(id => ({
    ...fixture.rows.vehicles[0], id, year: 1973, make: 'Fixture', model: 'Coupe',
    primary_image_url: null, image_count: 0,
  })));
  await act(async () => root.render(<Harness />));
  expect(state.vehicles).toHaveLength(4);
  expect(state.vehicles.find(v => v.id === 'created-record')).toMatchObject({
    relationship_type: 'PROFILE RECORD', relationship_source: 'profile_record', image_count: 0,
    ownership_start_date: null, ownership_end_date: null,
  });
  expect(state.vehicles.find(v => v.id === 'contributed-record')?.relationship_type).toBe('CONTRIBUTOR');
  expect(state.vehicles.find(v => v.id === 'car')?.relationship_type).toBe('VERIFIED OWNER');
  expect(state.totalEstimatedValue).toBe(12000);
  expect(state.data?.my_vehicles.map(v => v.vehicle_id).sort()).toEqual(['car', 'old']);
  await act(async () => root.render(<MemoryRouter><GarageTab dashboard={state} /></MemoryRouter>));
  expect(container.querySelector('a[href="/vehicle/created-record"]')).not.toBeNull();
  expect(container.textContent).toContain('Profile record');
  // An unrecorded period or estimate is left off the card instead of printed as a gap.
  expect(container.textContent).not.toContain('OWNERSHIP NOT RECORDED');
});

it('walks the account reader beyond the REST row cap without losing vehicle records', async () => {
  fixture.rows.garage_records = Array.from({ length: 1003 }, (_, i) => ({
    vehicle_id: `record-${String(i).padStart(4, '0')}`, relationship: 'profile_record',
  }));
  fixture.rows.vehicles = fixture.rows.garage_records.map(row => ({
    id: row.vehicle_id, year: 1973, make: 'Fixture', model: 'Coupe', status: 'active',
    image_count: 0, primary_image_url: null, created_at: '2025-01-01', updated_at: '2026-01-01',
  }));
  await act(async () => root.render(<Harness />));
  expect(state.vehicles).toHaveLength(1003);
  expect(state.sections.find(s => s.relationship_type === 'PROFILE RECORD')?.vehicles).toHaveLength(1003);
  expect(state.data?.my_vehicles).toEqual([]);
  expect(fixture.calls.filter(c => c[0] === 'rpc' && c[1] === 'get_user_garage')).toHaveLength(3);
});

it('reports an incomplete account read instead of presenting only the ownership subset as the whole garage', async () => {
  seedGarage(); fixture.fail = 'get_user_garage';
  await act(async () => root.render(<Harness />));
  expect(state.error).toContain('Garage account records unavailable');
  expect(state.vehicles).toEqual([]);
});

it('loads prior periods, excludes them from current asset totals, and does not report an unattributed gain', async () => {
  seedGarage(); await act(async () => root.render(<Harness />));
  expect(state.vehicles).toHaveLength(2);
  expect(state.totalEstimatedValue).toBe(12000);
  expect(state.vehicles.map(v => v.value_delta)).toEqual([null, null]);
  expect(state.vehicles[0].estimate_calculated_at).toBe('2026-10-06T00:00:00Z');
  expect(state.data?.my_vehicles[0].acquisition_date).toBe('2020-01-01');
  expect(fixture.calls.find(c => c[0] === 'vehicles')?.[2]).not.toContain('current_value');
});
it('follows merged garage memberships to one surviving vehicle with its VIN and photos', async () => {
  seedGarage();
  fixture.rows.vehicles[1].merged_into_vehicle_id='middle';
  fixture.rows.vehicles.push({...fixture.rows.vehicles[1],id:'middle',merged_into_vehicle_id:'terminal'},
    {...fixture.rows.vehicles[1],id:'terminal',merged_into_vehicle_id:null,vin:'REAL-SERIAL',image_count:31,primary_image_url:'retained-whole-truck'});
  fixture.rows.discovered_vehicles=[{id:'also-terminal',vehicle_id:'terminal',user_id:'user',relationship_type:'previously_owned',is_active:true}];
  fixture.rows.garage_covers.push({vehicle_id:'terminal',image_url:'retained-whole-truck'});
  await act(async()=>root.render(<Harness/>));
  const car=state.vehicles.find(v=>v.id==='terminal')!;
  expect(car).toMatchObject({vin:'REAL-SERIAL',image_count:31,resolved_image_url:'retained-whole-truck',relationship_type:'PREVIOUSLY OWNED'});
  expect(state.vehicles.map(v=>v.id).sort()).toEqual(['car','terminal']);
});

it('uses the qualified cover reader for every record instead of letting a legacy interior primary win', async () => {
  seedGarage();
  fixture.rows.vehicles[0].primary_image_url = 'https://example.invalid/legacy-interior.jpg';
  fixture.rows.garage_covers[0].image_url = 'https://example.invalid/retained-exterior.jpg';
  await act(async () => root.render(<Harness />));
  const vehicle = state.vehicles.find(v => v.id === 'car')!;
  expect(vehicle.resolved_image_url).toBe('https://example.invalid/retained-exterior.jpg');
  expect(state.data?.my_vehicles.find(v => v.vehicle_id === 'car')?.primary_image_url).toBe(vehicle.resolved_image_url);
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} /></MemoryRouter>));
  expect(container.querySelector('img')?.getAttribute('src')).toContain('retained-exterior');
  expect(container.innerHTML).not.toContain('legacy-interior');
});

it('keeps relationships visible and withholds an unqualified legacy primary when the cover read fails', async () => {
  seedGarage(); fixture.fail = 'get_first_image_batch';
  await act(async () => root.render(<Harness />));
  expect(state.error).toBeNull(); expect(state.vehicles).toHaveLength(2);
  expect(state.warnings).toContain('Some vehicle cover photos are unavailable.');
  expect(state.vehicles.every(v => v.resolved_image_url === null)).toBe(true);
  expect(state.data?.my_vehicles.every(v => v.primary_image_url === null)).toBe(true);
  const vehicle = state.vehicles.find(v => v.id === 'car')!;
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} /></MemoryRouter>));
  expect(container.querySelector('img')?.getAttribute('src') ?? '').not.toContain('photo');
});

it('recovers a failed image when a newly selected cover arrives', async () => {
  seedGarage(); await act(async () => root.render(<Harness />));
  const vehicle = {...state.vehicles.find(v => v.id === 'car')!, resolved_image_url:'https://example.invalid/failed.jpg'};
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} /></MemoryRouter>));
  const image = container.querySelector('img')!;
  await act(async () => image.dispatchEvent(new Event('error')));
  expect(image.style.display).toBe('none');
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={{...vehicle,resolved_image_url:'https://example.invalid/ready.jpg'}} /></MemoryRouter>));
  const ready = container.querySelector('img')!;
  expect(ready.getAttribute('src')).toContain('ready.jpg');
  expect(ready.style.display).toBe('block');
});

it('publishes the roster and ready covers while an unrelated activity reader is still waiting', async () => {
  seedGarage(); let release!: () => void;
  fixture.rpcHolds.get_vehicle_event_weeks_batch = new Promise<void>(resolve => { release = resolve; });
  await act(async () => root.render(<Harness />));
  try {
    expect(state.isLoading).toBe(false);
    expect(state.vehicles.find(v => v.id === 'car')?.resolved_image_url).toBe('photo');
    expect(state.vehicles).toHaveLength(2);
  } finally { await act(async () => release()); }
});

it('publishes estimates before the day reader lands, then applies every chunk of day grids together', async () => {
  seedGarage(); let release!: () => void;
  const ids = Array.from({ length: 30 }, (_, i) => `extra${i}`);
  fixture.rows.garage_records = ids.map(vehicle_id => ({ vehicle_id, relationship: 'profile_record' }));
  fixture.rows.vehicles.push(...ids.map(id => ({ ...fixture.rows.vehicles[0], id })));
  fixture.rows.garage_timelines = ['car', ...ids].map(vehicle_id => ({ vehicle_id, first_day: '2025-01-02', last_day: '2026-10-01',
    active_days: 2, photos: 3, work_days: 0, events: 0, documents: 0, days: [['2025-01-02', 3, 0, 0, 0], ['2026-10-01', 0, 0, 1, 0]] }));
  fixture.rpcHolds.get_vehicle_contribution_days_batch = new Promise<void>(resolve => { release = resolve; });
  await act(async () => root.render(<Harness />));
  try {
    expect(state.totalEstimatedValue).toBe(12000);
    expect(state.vehicles.find(v => v.id === 'car')?.timeline).toBeNull();
  } finally { await act(async () => release()); }
  const calls = fixture.calls.filter(c => c[0] === 'rpc' && c[1] === 'get_vehicle_contribution_days_batch');
  expect(calls.length).toBeGreaterThan(1);
  expect(calls.every(c => c[2].p_vehicle_ids.length <= 25)).toBe(true);
  expect(calls.flatMap(c => c[2].p_vehicle_ids).sort()).toEqual(['car', 'old', ...ids].sort());
  expect(state.vehicles.find(v => v.id === 'car')?.timeline).toMatchObject({ first_day: '2025-01-02', active_days: 2 });
  expect(state.vehicles.filter(v => v.timeline).length).toBe(31);
});

it('retains inactive and sold history while excluding removed and non-vehicle records', async () => {
  seedGarage();
  fixture.rows.vehicles[0].status = 'inactive'; fixture.rows.vehicles[1].status = 'sold';
  fixture.rows.garage_records = ['removed', 'item', 'rejected'].map(vehicle_id => ({vehicle_id, relationship:'profile_record'}));
  fixture.rows.vehicles.push(
    {...fixture.rows.vehicles[0],id:'removed',deleted_at:'2026-10-30'},
    {...fixture.rows.vehicles[0],id:'item',listing_kind:'non_vehicle_item'},
    {...fixture.rows.vehicles[0],id:'rejected',status:'rejected'},
  );
  await act(async () => root.render(<Harness />));
  expect(state.vehicles.map(v => v.id).sort()).toEqual(['car','old']);
  expect(state.vehicles.find(v => v.id === 'old')?.relationship_type).toBe('PREVIOUSLY OWNED');
});
it('keeps a denial attached to the surviving merged identity',async()=>{
  seedGarage();fixture.rows.vehicles[0].merged_into_vehicle_id='terminal';
  fixture.rows.vehicles.push({...fixture.rows.vehicles[0],id:'terminal',merged_into_vehicle_id:null});
  fixture.rows.garage_owner_corrections=[{id:'denial',vehicle_id:'car',observed_at:'2026-10-30',cover_image_url:null,
    correction:{relationship:{roles:[],ownership_denied:true,title_status:'unknown',disputed:false,start_date:null,end_date:null}}}];
  await act(async()=>root.render(<Harness/>));expect(state.vehicles.map(v=>v.id)).toEqual(['old']);
});
it('refuses broken and cyclic merge chains instead of displaying a misleading empty stub',async()=>{
  seedGarage();fixture.rows.vehicles[0].merged_into_vehicle_id='missing';
  await act(async()=>root.render(<Harness/>));expect(state.error).toContain('vehicle identities unavailable');
  fixture.rows.vehicles[0].merged_into_vehicle_id='car';
  await act(async()=>state.refresh());expect(state.error).toContain('vehicle identities unavailable');
});

it('withholds blocked and invalid class prices without falling back to paid price', async () => {
  seedGarage();
  const estimate = { ...fixture.rows.vehicle_class_prices[0] };
  for (const change of [{ status: 'blocked', value: null, blocked_reason: 'cohort not yet classified (1 of 15)' },
    { value: 0 }, { value: null }, { computed_at: null }, { status: 'pending' }]) {
    fixture.rows.vehicle_class_prices = [{ ...estimate, ...change }];
    await act(async () => { root.render(<Harness />); state?.refresh(); });
    expect(state.vehicles.find(v => v.id === 'car')?.estimated_value).toBeNull();
    expect(state.totalEstimatedValue).toBe(0);
  }
});

it('surfaces relationship and vehicle read failures instead of showing an empty successful garage', async () => {
  seedGarage(); fixture.fail = 'vehicle_ownerships';
  await act(async () => root.render(<Harness />));
  expect(state.error).toMatch(/relationships unavailable/);
  fixture.fail = 'vehicles'; await act(async () => state.refresh());
  expect(state.error).toMatch(/vehicles unavailable/);
  expect(state.vehicles).toEqual([]);
});

it('shows the recorded period and unknown estimate without a scalar-value action or ineffective period eject', async () => {
  seedGarage(); fixture.rows.vehicle_class_prices = [];
  await act(async () => root.render(<Harness />));
  const vehicle = state.vehicles.find(v => v.id === 'old')!;
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} /></MemoryRouter>));
  const markup = container.innerHTML;
  expect(markup).toContain('2020-01-01 → 2023-01-01');
  expect(markup).not.toContain('NOT ESTIMATED');
  expect(container.querySelector('.garage-card-estimate')).toBeNull();
  expect(markup).not.toContain('SET VALUE');
  expect(container.querySelector('button[aria-label="Remove discovery from garage"]')).toBeNull();
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={{ ...vehicle, relationship_source: 'discovered' }} /></MemoryRouter>));
  expect(container.querySelector('button[aria-label="Remove discovery from garage"]')).not.toBeNull();
});

it('keeps data confidence out of mechanical health in every card view', async () => {
  seedGarage();
  fixture.rows.vehicles[0] = { ...fixture.rows.vehicles[0], confidence_score: 50 };
  await act(async () => root.render(<Harness />));
  const vehicle = state.vehicles.find(v => v.id === 'car')!;
  expect(vehicle.health_score).toBeNull();
  expect(state.data?.my_vehicles.find(v => v.vehicle_id === 'car')?.confidence_score).toBe(50);
  for (const viewMode of ['GRID', 'LIST', 'COMPACT'] as const) {
    await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} viewMode={viewMode} /></MemoryRouter>));
    expect(container.textContent).not.toContain('HEALTH');
  }
});

it('uses the retained model name and keeps distinguishing trim in every garage view', async () => {
  seedGarage();
  fixture.rows.vehicles[0] = { ...fixture.rows.vehicles[0], model: 'Blazer',
    normalized_model: 'K5 Blazer', trim: 'Cheyenne' };
  await act(async () => root.render(<Harness />));
  const vehicle = state.vehicles.find(v => v.id === 'car')!;
  expect(vehicle.model).toBe('K5 Blazer');
  expect(state.data?.my_vehicles.find(v => v.vehicle_id === 'car')?.model).toBe('K5 Blazer');
  for (const viewMode of ['GRID', 'LIST', 'COMPACT'] as const) {
    await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} viewMode={viewMode} /></MemoryRouter>));
    expect(container.textContent).toMatch(/K5 BLAZER/i);
    expect(container.textContent).toMatch(/CHEYENNE/i);
  }
  fixture.rows.vehicles[0] = { ...fixture.rows.vehicles[0], model: 'K5',
    normalized_model: 'K5', trim: 'Jimmy' };
  await act(async () => root.render(<Harness />));
  await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={state.vehicles.find(v => v.id === 'car')!} /></MemoryRouter>));
  expect(container.textContent).toContain('K5');
  expect(container.textContent).toMatch(/JIMMY/i);
});

it('loads private corrections into sections, personal assets and the selected garage cover', async () => {
  seedGarage();
  fixture.rows.garage_owner_corrections = [
    { id: 'statement', vehicle_id: 'car', observed_at: '2026-10-07', cover_image_url: null,
      correction: { relationship: { roles: ['consignment'], ownership_denied: false,
        title_status: 'unknown', disputed: false, start_date: null, end_date: null } } },
    { id: 'cover', vehicle_id: 'car', observed_at: '2026-10-07', cover_image_url: 'chosen-whole-car',
      correction: { cover_image_id: 'chosen-image' } },
  ];
  await act(async () => root.render(<Harness />));
  const car = state.vehicles.find(v => v.id === 'car')!;
  expect(car.relationship_type).toBe('CONSIGNED');
  expect(car.resolved_image_url).toBe('chosen-whole-car');
  expect(state.sections.find(s => s.relationship_type === 'CONSIGNED')?.vehicles[0].id).toBe('car');
  expect(state.data?.my_vehicles.some(v => v.vehicle_id === 'car')).toBe(false);
  expect(state.data?.client_vehicles.map(v => v.vehicle_id)).toEqual(['car']);
  expect(state.totalEstimatedValue).toBe(0);
  await act(async () => state.setFilterMode('OWNED'));
  expect(state.vehicles.map(v => v.id)).toEqual(['old']);
});

it('excludes a rejected legacy association from rendered garage, every section and all dashboard counts', async () => {
  seedGarage();
  fixture.rows.garage_owner_corrections = [{ id: 'denial', vehicle_id: 'car', observed_at: '2026-10-08',
    cover_image_url: null, correction: { relationship: { roles: [], ownership_denied: true,
      title_status: 'unknown', disputed: false, start_date: null, end_date: null } } }];
  await act(async () => root.render(<Harness />));
  expect(state.vehicles.map(v => v.id)).toEqual(['old']);
  expect(state.sections.flatMap(s => s.vehicles.map(v => v.id))).toEqual(['old']);
  expect(state.sections.some(s => s.relationship_type === 'RELATIONSHIP REVIEW')).toBe(false);
  expect(state.data?.my_vehicles.map(v => v.vehicle_id)).toEqual(['old']);
  expect(state.totalEstimatedValue).toBe(0);
  await act(async () => root.render(<MemoryRouter><GarageTab dashboard={state} /></MemoryRouter>));
  expect(container.querySelector('a[href="/vehicle/car"]')).toBeNull();
  expect(container.querySelector('a[href="/vehicle/old"]')).not.toBeNull();
});

it('shows a pending-only garage with exact source context and no physical vehicle hydration or asset', async () => {
  fixture.rows.garage_owner_corrections = [{ id: 'raw', vehicle_id: null, observed_at: '2026-10-08',
    cover_image_url: null, source_excerpt: 'Synthetic shared interest, identity unknown.',
    correction: { unresolved_vehicle: { label: 'Synthetic shared vehicle', stated_roles: ['shared_interest'] } } }];
  await act(async () => root.render(<Harness />));
  expect(fixture.calls.find(c => c[0] === 'rpc' && c[1] === 'get_my_garage_owner_corrections')?.[2])
    .toEqual({ p_user_id: 'user', p_include_unresolved: true });
  expect(fixture.calls.some(c => c[0] === 'vehicles')).toBe(false);
  expect(state.vehicles).toEqual([]);
  expect(state.totalEstimatedValue).toBe(0);
  expect(state.data?.my_vehicles).toEqual([]);
  await act(async () => root.render(<MemoryRouter><GarageTab dashboard={state} /></MemoryRouter>));
  expect(container.textContent).toContain('Identity pending');
  expect(container.textContent).toContain('Synthetic shared vehicle');
  expect(container.querySelector('details')?.textContent).toContain('Synthetic shared interest, identity unknown.');
  expect(container.textContent).not.toContain('YOUR GARAGE IS EMPTY');
  expect([...container.querySelectorAll('a[href*="/vehicle/"]')].filter(link => link.getAttribute('href') !== '/vehicle/add')).toEqual([]);
});

it('withholds a previous viewer garage in the first render after identity change or sign-out', async () => {
  seedGarage(); await act(async () => root.render(<Harness />));
  snapshots.length = 0;
  await act(async () => root.render(<Harness viewer="other" />));
  expect(snapshots[0]).toMatchObject({ viewer: 'other', ids: [], loading: true });
  await act(async () => root.render(<Harness />));
  snapshots.length = 0;
  await act(async () => root.render(<Harness viewer={null} />));
  expect(snapshots[0]).toMatchObject({ viewer: null, ids: [], loading: false });
});

it.each(['records', 'error'])('withholds prior viewer %s throughout the next viewer deferred read', async (prior) => {
  seedGarage();
  fixture.rows.garage_owner_corrections = [{ id: 'private-source', vehicle_id: null, observed_at: '2026-10-08',
    correction: { unresolved_vehicle: { label: 'Private prior viewer source', stated_roles: ['shared_interest'] } },
    source_excerpt: 'Synthetic prior viewer testimony.' }];
  fixture.fail = prior === 'records' ? 'get_vehicle_class_prices' : 'vehicle_ownerships';
  await act(async () => root.render(<Harness />));
  if (prior === 'records') {
    expect(state.vehicles).toHaveLength(2); expect(state.unresolvedSources).toHaveLength(1); expect(state.warnings).not.toEqual([]);
  } else expect(state.error).not.toBeNull();

  let release!: () => void;
  fixture.hold = new Promise<void>(resolve => { release = resolve; });
  fixture.fail = ''; fixture.rows.garage_owner_corrections = [];
  fixture.rows.vehicle_ownerships = [period({ vehicle_id: 'other-car', owner_profile_id: 'other', role: 'owner', verification_id: null })];
  fixture.rows.vehicles = [{ ...fixture.rows.vehicles[0], id: 'other-car' }];
  snapshots.length = 0;
  await act(async () => root.render(<Harness viewer="other" />));
  await act(async () => root.render(<Harness viewer="other" />));
  expect(snapshots.length).toBeGreaterThanOrEqual(2);
  for (const snapshot of snapshots) expect(snapshot).toEqual({
    viewer: 'other', ids: [], loading: true, dataIds: [], sources: [], warnings: [], error: null,
  });
  await act(async () => release());
  expect(state.vehicles.map(v => v.id)).toEqual(['other-car']);
  expect(state.unresolvedSources).toEqual([]); expect(state.warnings).toEqual([]); expect(state.error).toBeNull();
});

it('retains known vehicle relationships when optional estimates fail and reports unavailable coverage', async () => {
  seedGarage(); fixture.fail = 'get_vehicle_class_prices';
  await act(async () => root.render(<Harness />));
  expect(state.error).toBeNull(); expect(state.vehicles).toHaveLength(2);
  expect(state.vehicles.every(v => v.estimated_value === null)).toBe(true);
  expect(state.warnings).toContain('Recorded estimates are unavailable. Vehicle relationships remain visible.');
});
it('marks optional event reads unavailable without inventing zero activity', async () => {
  seedGarage(); fixture.fail = 'vehicle_event_summary';
  await act(async () => root.render(<Harness />));
  expect(state.vehicles).toHaveLength(2);
  expect(state.vehicles.every(v => v.event_count === null)).toBe(true);
  expect(state.warnings).toContain('Event summaries are unavailable. Activity counts remain unknown.');
});

it('names real vehicle destinations and omits unsupported relationship and drag actions in every view', async () => {
  seedGarage(); await act(async () => root.render(<Harness />));
  const vehicle = state.vehicles[0];
  for (const viewMode of ['GRID','LIST','COMPACT'] as const) {
    await act(async () => root.render(<MemoryRouter><GarageVehicleCard vehicle={vehicle} viewMode={viewMode} /></MemoryRouter>));
    expect(container.querySelector('a[aria-label]')?.getAttribute('aria-label')).toContain('Open 1970 EXAMPLE CAR');
    expect(container.querySelector('a[aria-label]')?.getAttribute('href')).toBe(`/vehicle/${vehicle.id}`);
    expect(container.querySelector('a [role="button"],a button')).toBeNull();
    expect(container.querySelector('[draggable="true"]')).toBeNull();
    expect(container.textContent).not.toMatch(/ASSIGN RELATIONSHIP|CATEGORIZE|ADD PHOTOS/);
    if (viewMode === 'LIST') expect(container.querySelector('.garage-card-open')?.textContent).toBe('View vehicle');
  }
  expect(fixture.calls.some(call => ['upsert','insert','update'].includes(call[1]))).toBe(false);
});

it('loads the garage when direct purchase-price reads are denied', async () => {
  seedGarage(); fixture.forbiddenVehicleColumns = ['purchase_price'];
  await act(async () => root.render(<Harness />));
  expect(state.error).toBeNull();
  expect(state.vehicles).toHaveLength(2);
  expect(state.vehicles.every(vehicle => vehicle.purchase_price === null)).toBe(true);
  expect(state.vehicles[0].estimated_value).toBe(12000);
});

it('labels a garage record with the relationship get_user_garage states, keeping owner-only rows under review', () => {
  const relationships = new Map();
  includeGarageRecords(relationships, ['consigned', 'previously_owned', 'documenting', 'contributor', 'profile_record', 'owner']
    .map(relationship => ({ vehicle_id: relationship, relationship })));
  expect(Object.fromEntries([...relationships].map(([id, rel]) => [id, [rel.type, rel.source]]))).toEqual({
    consigned: ['CONSIGNED', 'account_record'], previously_owned: ['PREVIOUSLY OWNED', 'account_record'],
    documenting: ['DOCUMENTING', 'account_record'], contributor: ['CONTRIBUTOR', 'contributor'],
    profile_record: ['PROFILE RECORD', 'profile_record'], owner: ['RELATIONSHIP REVIEW', 'account_record'],
  });
});

it('shows the stored class price, keeps each car\'s reader row for the frame and never reads nuke_estimates', async () => {
  seedGarage();
  fixture.rows.nuke_estimates = [
    { vehicle_id: 'car', estimated_value: 112200, calculated_at: '2026-06-17T15:00:00Z', comp_method: 'class_stratified', is_stale: true, is_circular: false },
    { vehicle_id: 'old', estimated_value: 38500, calculated_at: '2026-07-10T05:00:00Z', comp_method: 'class_stratified_bodied', is_stale: false, is_circular: false },
  ];
  fixture.rows.vehicle_class_prices = [
    { ...fixture.rows.vehicle_class_prices[0], value: 30500, value_low: 21500, value_high: 39800, n: 24, computed_at: '2026-11-21T08:00:00Z' },
    { vehicle_id: 'old', status: 'blocked', value: null, value_low: null, value_high: null, n: null, subject_class: null, basis: null,
      blocked_reason: 'subject build class unknown: no text or paper signal yet (needs vision); not a stock verdict', computed_at: '2026-11-21T08:00:00Z' },
  ];
  await act(async () => root.render(<Harness />));
  expect(state.vehicles.find(v => v.id === 'car')).toMatchObject({ estimated_value: 30500, estimate_calculated_at: '2026-11-21T08:00:00Z',
    class_price: { status: 'priced', value: 30500, value_low: 21500, value_high: 39800, n: 24 } });
  expect(state.vehicles.find(v => v.id === 'old')).toMatchObject({ estimated_value: null, class_price: { status: 'blocked' } });
  expect(fixture.calls.some(call => call[0] === 'nuke_estimates')).toBe(false);
  const reads = fixture.calls.filter(call => call[0] === 'rpc' && call[1] === 'get_vehicle_class_prices');
  expect(reads.flatMap(call => call[2].p_vehicle_ids).sort()).toEqual(['car', 'old']);
});

it('reads class prices in chunks the reader accepts and marks a car with no row as read, not unknown', async () => {
  seedGarage();
  const ids = Array.from({ length: 450 }, (_, i) => `extra${String(i).padStart(3, '0')}`);
  fixture.rows.garage_records = ids.map(vehicle_id => ({ vehicle_id, relationship: 'contributor' }));
  fixture.rows.vehicles.push(...ids.map(id => ({ ...fixture.rows.vehicles[0], id })));
  await act(async () => root.render(<Harness />));
  const reads = fixture.calls.filter(call => call[0] === 'rpc' && call[1] === 'get_vehicle_class_prices');
  expect(reads.length).toBe(3);
  expect(reads.every(call => call[2].p_vehicle_ids.length <= 200)).toBe(true);
  expect(state.vehicles.find(v => v.id === 'extra000')?.class_price).toBeNull();
  expect(state.vehicles.find(v => v.id === 'car')?.class_price?.status).toBe('priced');
});

it('orders by any recorded measure, reversible, with cars that lack it last either way', ()=>{
  const car=(id:string,extra:any)=>({id,year:null,make:null,model:null,created_at:'',...extra}) as any;
  const cars=[car('none',{}),car('few',{image_count:2,year:1990,class_price:{value:'100'}}),car('many',{image_count:9,year:1970,class_price:{value:500}})];
  const order=(mode:any,reversed=false)=>[...cars].sort((a,b)=>sortVehicles(a,b,mode,reversed)).map(v=>v.id);
  expect(order('PHOTOS')).toEqual(['many','few','none']);
  expect(order('PHOTOS',true)).toEqual(['few','many','none']);
  expect(order('YEAR')).toEqual(['few','many','none']);
  expect(order('CLASS',true)).toEqual(['few','many','none']);
});
