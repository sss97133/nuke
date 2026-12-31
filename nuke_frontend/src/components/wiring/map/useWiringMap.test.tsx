// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

// The API as it is: one answer holds at most 1,000 rows, whatever is asked, and does not say that there were more.
const api = vi.hoisted(() => ({ rows: {} as Record<string, unknown[]>, refuse: '', asked: [] as string[], check: null as unknown }));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: (table: string) => {
      let from = 0, to = Infinity, ordered = false;
      const q: any = {
        order: (c: string) => { ordered = c === 'id'; return q; },
        range: (a: number, b: number) => { from = a; to = b; return q; },
        limit: (n: number) => { to = n - 1; return q; },
        then: (ok: (v: unknown) => unknown) => {
          api.asked.push(`${table}${ordered ? ' by id' : ''} ${from}`);
          if (api.refuse === table) return Promise.resolve({ data: null, error: { message: `${table} refused` } }).then(ok);
          return Promise.resolve({ data: (api.rows[table] ?? []).slice(from, Math.min(to + 1, from + 1000)), error: null }).then(ok);
        },
      };
      for (const m of ['select', 'eq', 'in', 'not']) q[m] = () => q;
      return q;
    },
    rpc: async (name: string, args: unknown) => {
      api.asked.push(`${name} ${JSON.stringify(args)}`);
      return api.refuse === name ? { data: null, error: { message: `${name} refused` } } : { data: api.check, error: null };
    },
  },
}));

// the page around the harness: its owner is signed in, and nothing else is on file
vi.mock('../../../hooks/useAuth', () => ({ useAuth: () => ({ session: { user: { id: 'owner' } } }) }));
vi.mock('../../../hooks/useVehiclePermissions', () => ({ useVehiclePermissions: () => ({ isOwner: true }) }));
vi.mock('../connector-inspector/useWiringFacts', () => ({ useWiringFacts: () => ({ loaded: true, error: null, byWire: {}, byPlug: {}, total: 0 }) }));
vi.mock('./usePhysicalHarnessModel', () => ({ usePhysicalHarnessModel: () => ({ model: null, error: null, loading: false }) }));
vi.mock('./MountsPanel', () => ({ DevicePhoto: () => null, EnginePhoto: () => null, MountsPanel: () => null, PartPhotos: () => null, WhereOnTruck: () => null }));

import { WiringMap } from './WiringMap';
import { useWiringMap, type WiringMapData } from './useWiringMap';
import { coverage, liveSite, type SiteFiles } from './useWorkspaceSelection';
import { missingOf } from './MissingList';
import { verdictOf } from './wireChecks';

const EMPTY_MAP = { loaded: true, error: null, nodes: [], wires: [], ends: [], calls: [] };

let seen: WiringMapData;
const Probe = () => { seen = useWiringMap('car'); return null; };
const list = (n: number, row: (i: number) => object) => Array.from({ length: n }, (_, i) => row(i));

beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  api.refuse = ''; api.asked = []; api.check = { state: 'none', checked_at: null, rules: [], wires: {} };
  api.rows = {
    harness_designs: [{ id: 'design' }], vehicle_wiring_overlays: [{ id: 'overlay' }], wiring_decisions: [{ id: 'call', slug: 'one-plug' }],
    harness_endpoints: list(3, i => ({ id: `n${i}`, code: `PLUG-${i}` })),
    vehicle_custom_circuits: list(1000, i => ({ id: `w${i}`, circuit_code: `W${i}` })),
    wire_termination_specs: list(1077, i => ({ id: `e${i}`, circuit_id: `w${i % 1000}`, endpoint_id: 'n0' })),
    wiring_decision_links: list(1841, i => ({ decision_id: 'call', relation: 'touches', endpoint_id: `n${i % 3}` })),
  };
});
afterEach(() => { document.body.innerHTML = ''; vi.unstubAllGlobals(); });

async function read() {
  const root = createRoot(document.body.appendChild(document.createElement('div')));
  await act(async () => { root.render(<Probe />); });
  await vi.waitFor(() => { if (!seen.loaded) throw new Error('still reading'); });
  await act(async () => { root.unmount(); });
}

it('reads every wire end and every link, past the 1,000 rows of one answer', async () => {
  await read();
  expect(seen.error).toBeNull();
  expect(seen.ends).toHaveLength(1077);
  expect(new Set(seen.ends.map(e => e.id)).size).toBe(1077);
  expect(seen.calls[0].links).toHaveLength(1841);
  expect(seen.wires).toHaveLength(1000);           // exactly one full answer: the empty one after it ends the reading
  expect(api.asked).toEqual(expect.arrayContaining(['wire_termination_specs by id 0', 'wire_termination_specs by id 1000',
    'wiring_decision_links by id 1000', 'vehicle_custom_circuits by id 1000', 'harness_endpoints by id 0']));
});

it('says so when one of the lists is refused, and shows no part of the harness', async () => {
  api.refuse = 'wiring_decision_links';
  await read();
  expect(seen.error).toBe('wiring_decision_links refused');
  expect(seen.wires).toHaveLength(0);
});

const end = { xyz: [0, 0, 0] as [number, number, number], basis: '', margin_mm: null, dev: 'BOX', dev_name: 'Box' };
const loom = (id: string, w: string[]) => ({ id, w, b: null, od: 6, par: 1, len: 1, mar: null, cov: null, f: '', t: '', clips: 0, pts: [] });
const site: SiteFiles = {
  loaded: true, routesOn: null, ends: { 'PLUG-0': end, 'OLD-BOX': end },
  segs: [loom('mixed', ['W1', 'GONE']), loom('empty', ['GONE'])],
  models: { parts: { a: { shape_basis: 'maker drawing' }, b: { shape_basis: 'maker drawing' } },
    ends: { 'PLUG-0': { models: ['a'], complete: true }, 'OLD-BOX': { models: ['b'], complete: true } }, ends_by_shape_basis: { 'maker drawing': 2 } },
};

it('draws no plug, wire or loom that has stepped back in the rows', async () => {
  await read();
  const live = liveSite(site, seen);
  expect(Object.keys(live.ends)).toEqual(['PLUG-0']);
  expect(live.segs.map(s => [s.id, s.w])).toEqual([['mixed', ['W1']]]);
  expect(coverage(live)).toMatchObject({ total: 1, bySource: { 'maker drawing': 1 } });
});

it('keeps the design files whole for a reader who gets no rows', () => {
  expect(liveSite(site, { loaded: true, error: null, nodes: [], wires: [], ends: [], calls: [], checks: { state: 'none', checkedAt: null, rules: [] } })).toBe(site);
});

it('a check that cannot be read leaves the harness standing, without a verdict on any wire', async () => {
  api.refuse = 'harness_wire_checks';
  await read();
  expect(seen.error).toBeNull();
  expect(seen.wires).toHaveLength(1000);
  expect(seen.wires.every(w => w.checks === null)).toBe(true);
  expect(seen.checks).toEqual({ state: 'unread', checkedAt: null, rules: [] });
});

const RULES = [{ key: 'wire_both_ends', name: 'Both ends', says: 'A plug at each end.', to_do: 'Record the plug.' },
  { key: 'wire_protection', name: 'Protected', says: 'The feed lets through no more than the wire carries.', to_do: 'Lower the limit.' }];

it('the page draws the live rows only, and says of each wire what the check in the database says', async () => {
  const plug = (code: string) => ({ id: code, code, harness_section: 'engine' });
  // the retired hand-written verdicts still stand in the rows, and count for nothing
  const wire = (code: string) => ({ id: code, circuit_code: code, circuit_name: `Wire ${code}`, harness_section: 'engine', design_status: 'decided',
    from_endpoint_id: 'PLUG-0', to_endpoint_id: 'PLUG-1', checks: { 'R8 ends': ['PASS', 'fits'] }, checked_at: '2026-10-16', checks_version: 'old' });
  api.rows.harness_endpoints = [plug('PLUG-0'), plug('PLUG-1')];
  api.rows.vehicle_custom_circuits = ['W1', 'W2', 'W3', 'W4', 'W5'].map(wire);
  api.check = { state: 'pending', checked_at: '2026-12-31T12:06:30Z', rules: RULES, wires: {
    W1: { wire_both_ends: ['pass', 'PLUG-0 1 to PLUG-1 2'], wire_protection: ['pass', 'BOX output 1 lets 5 A through; 20 AWG carries 6 A'] },
    W2: { wire_protection: ['fail', 'BOX output 2 lets 10 A through; 18 AWG carries 9 A'], wire_both_ends: ['hold', 'no contact named at PLUG-1'] },
    W3: { wire_both_ends: ['hold', 'no contact named at PLUG-1'], wire_protection: ['pass', 'fine'] },
    W4: { wire_both_ends: ['pass', 'PLUG-0 7 to PLUG-1 8'] } } };
  api.rows.wire_termination_specs = []; api.rows.wiring_decision_links = [];
  const files: Record<string, object> = {
    '/wiring/k5-positions.json': { vehicle_id: 'car', ends: { 'PLUG-0': end, 'OLD-BOX': end } },
    '/wiring/k5-routes.json': { vehicle_id: 'car', segments: site.segs },
    '/wiring/part-models/index.json': site.models!,
  };
  vi.stubGlobal('fetch', async (u: string) => ({ ok: u in files, json: async () => structuredClone(files[u]) }));
  const host = document.body.appendChild(document.createElement('div')), root = createRoot(host);
  await act(async () => { root.render(<MemoryRouter initialEntries={['/?tab=map&door=truck&view=plan']}><WiringMap vehicleId="car" /></MemoryRouter>); });
  await vi.waitFor(() => { if (!/1 of 1 connection points have a 3D model/.test(host.textContent ?? '')) throw new Error(host.textContent ?? ''); });
  expect(host.textContent).toContain('RIGHT 2 · WRONG 1 · INCOMPLETE 1 · UNCHECKED 1 OF 5');
  expect(host.textContent).toContain('2 of 4 checked wires pass every rule.');
  expect(api.asked).toContain('harness_wire_checks {"p_vehicle_id":"car"}');
  // the split under the status line says how many go against a rule, and that the records have moved on since
  const line = [...host.querySelectorAll('button')].find(b => /checked wires pass/.test(b.textContent ?? ''))!;
  await act(async () => { line.click(); });
  expect(host.textContent).toContain('against 2 rules (both ends, protected): 1 go against one, 1 have a point that isn\'t settled.');
  expect(host.textContent).toContain('Something has changed since; the next check is on its way.');
  await act(async () => { root.unmount(); });
}, 15000);

it('lists a wire once, by its worst point, and in the words of the check', () => {
  const wire = (id: string, more: object = {}): any => ({ id, code: id, name: id, section: 'engine', designStatus: 'decided', fromId: 'a', toId: 'b', fromText: null, toText: null, checks: null, ...more });
  const rules = RULES.map(r => ({ key: r.key, name: r.name, says: r.says, toDo: r.to_do }));
  const data: any = { ...EMPTY_MAP, checks: { state: 'current', checkedAt: null, rules }, wires: [
    wire('FINE', { checks: { wire_both_ends: ['pass', 'x'] } }), wire('NEVER'),
    wire('BOTH', { checks: { wire_both_ends: ['hold', 'no contact named at PLUG-1'], wire_protection: ['fail', 'lets 10 A through; 18 AWG carries 9 A'] } }),
    wire('HELD', { checks: { wire_both_ends: ['hold', 'no contact named at PLUG-1'] } }),
    wire('LOOSE', { toId: null, toText: 'the horn', checks: { wire_both_ends: ['hold', 'no plug at the far end'] } })] };
  const hop = [{ code: 'PLUG-0' }, { code: 'PLUG-1' }], byId = new Map([['a', { code: 'PLUG-0' }], ['b', { code: 'PLUG-1' }]]);
  const ix: any = { byCode: new Map(), byId, chain: new Map([['FINE', hop], ['NEVER', hop], ['BOTH', hop], ['HELD', hop], ['LOOSE', hop.slice(0, 1)]]) };
  expect(missingOf(data, ix, { ...site, models: null }).map(i => [i.code, i.kind, i.closes])).toEqual([
    ['#BOTH', 'wrong', 'Protected — lets 10 A through; 18 AWG carries 9 A'],
    ['#HELD', 'unsettled', 'Both ends — no contact named at PLUG-1'],
    ['#LOOSE', 'end', 'the horn — connection point not on file']]);
  expect(verdictOf(data.wires[1])).toBe('UNCHECKED');
});
