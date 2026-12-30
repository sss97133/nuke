// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { createClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ client: null as any, openPopup: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ get supabase() { return fixture.client; } }));
vi.mock('./usePopup', () => ({ usePopup: () => ({ openPopup: fixture.openPopup }) }));
vi.mock('./SourcePopup', () => ({ SourcePopup: () => null }));
vi.mock('./VehiclePopup', () => ({ VehiclePopup: () => null }));
import { MakePopup } from './MakePopup';
import { ModelPopup } from './ModelPopup';
import { SourcePopup } from './SourcePopup';
import { VehiclePopup } from './VehiclePopup';
import { VEHICLE_POPUP_COLUMNS } from './vehiclePopupColumns';

const owners = [{ name: 'Make', rpc: 'popup_make_intel' }, { name: 'Model', rpc: 'popup_model_intel' }] as const;
type Owner = typeof owners[number];
type Read = { url: URL; method: string; body: unknown; resolve: (response: Response) => void; reject: (reason: Error) => void };
let root: Root, host: HTMLDivElement, reads: Read[], serial = 0;
const make = 'Synthetic & Make', model = 'Coupe / Sport', privateMessage = 'Synthetic popup current read refused';
const emptyMake = { total: 0, for_sale: 0, recent_sales: [], live_now: [], top_models: [], sources: [], price_scatter: [] };
const emptyModel = { total: 0, for_sale: 0, recent_sales: [], live_now: [], price_scatter: [], year_range: null, sources: [] };
const emptyFor = (owner: Owner) => owner.name === 'Make' ? emptyMake : emptyModel;
const pendingFor = (owner: Owner) => owner.name === 'Make' ? 'LOADING...' : 'Loading model details…View matching vehicles';
const text = () => host.textContent;
async function draw(owner: Owner, searchQuery?: string) {
  await act(async () => root.render(owner.name === 'Make' ? <MakePopup make={make} searchQuery={searchQuery} /> : <ModelPopup make={make} model={model} searchQuery={searchQuery} />));
}
async function settle(value: unknown, status = 200, index = 0) {
  const before = structuredClone(value);
  await act(async () => reads[index].resolve(new Response(JSON.stringify(status === 200 ? value : { code: '42501', message: privateMessage }),
    { status, headers: { 'Content-Type': 'application/json' } })));
  expect(value).toEqual(before);
}
function rpc(owner: Owner) {
  expect(reads[0].method).toBe('POST'); expect(reads[0].url.pathname).toBe(`/rest/v1/rpc/${owner.rpc}`);
  expect([...reads[0].url.searchParams]).toEqual([]);
  expect(reads[0].body).toEqual(owner.name === 'Make' ? { p_make: make } : { p_make: make, p_model: model });
}
async function click(node: Element) { await act(async () => node.dispatchEvent(new MouseEvent('click', { bubbles: true }))); }
async function vehicleFollowup(owner: Owner, title: string, id: string) {
  const titleNode = [...host.querySelectorAll('div')].find(node => node.textContent === title)!;
  await click(titleNode); expect(reads).toHaveLength(2); rpc(owner); expect(reads[1].method).toBe('GET');
  expect(reads[1].url.pathname).toBe('/rest/v1/vehicles');
  expect([...reads[1].url.searchParams]).toEqual([['select', VEHICLE_POPUP_COLUMNS.replace(/\s/g, '')], ['id', `eq.${id}`]]);
  const vehicle = { id, make, model }; await settle(vehicle, 200, 1);
  const [element, popupTitle, width] = fixture.openPopup.mock.calls[0]; expect(element.type).toBe(VehiclePopup);
  expect(element.props).toEqual({ vehicle }); expect([popupTitle, width]).toEqual([`2000 ${make} ${model}`, 480]);
}
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true; reads = []; fixture.openPopup.mockReset();
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Real network forbidden'); }));
  fixture.client = createClient('https://make-model-popup.test', 'synthetic-anon', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: `synthetic-make-model-${++serial}` },
    global: { fetch: async (input, init) => new Promise<Response>((resolve, reject) => {
      reads.push({ url: new URL(input instanceof Request ? input.url : String(input)), method: init?.method ?? 'GET',
        body: init?.body ? JSON.parse(String(init.body)) : null, resolve, reject });
    }) },
  });
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
  vi.spyOn(window, 'open').mockReturnValue(null);
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount()); host.remove(); expect(globalThis.fetch).not.toHaveBeenCalled(); vi.restoreAllMocks(); vi.unstubAllGlobals();
});

describe.each(owners)('$name current RPC presentation', owner => {
  it('reports an explicit API failure after initial loading without raw error text', async () => {
    await draw(owner); expect(text()).toBe(pendingFor(owner)); rpc(owner); await settle(null, 403); expect(reads).toHaveLength(1);
    expect(text()).toBe(`${owner.name} details unavailable.`); expect(text()).not.toContain(privateMessage);
  });
  it('reports rejected transport through the installed client', async () => {
    await draw(owner); expect(text()).toBe(pendingFor(owner)); rpc(owner);
    await act(async () => reads[0].reject(new Error(privateMessage))); expect(reads).toHaveLength(1);
    expect(text()).toBe(`${owner.name} details unavailable.`); expect(text()).not.toContain(privateMessage);
  });
  it('preserves one useful pending read across a local-search rerender', async () => {
    await draw(owner); await draw(owner, 'unmatched'); expect(text()).toBe(pendingFor(owner)); expect(reads).toHaveLength(1); rpc(owner);
  });
  it('preserves successful zero counts and the existing tab', async () => {
    await draw(owner); await settle(emptyFor(owner)); expect(text()).toBe(owner.name === 'Make' ? 'TOTAL VEHICLES0TAB' : 'Same make & model on file0TAB');
    expect(reads).toHaveLength(1); rpc(owner);
  });
  it('preserves successful retained counts and applicable recorded year range', async () => {
    await draw(owner); await settle({ ...emptyFor(owner), total: 12, for_sale: 3, ...(owner.name === 'Model' ? { year_range: { min: 1990, max: 2000 } } : {}) });
    expect(text()).toBe(owner.name === 'Make' ? 'TOTAL VEHICLES12FOR SALE3TAB' : 'Same make & model on file12FOR SALE NOW3YEARS1990–2000TAB');
    expect(reads).toHaveLength(1); rpc(owner);
  });
  it('preserves close-before-rejected-transport cancellation', async () => {
    await draw(owner); rpc(owner); await act(async () => root.render(null)); await act(async () => reads[0].reject(new Error(privateMessage)));
    expect(text()).toBe(''); expect(reads).toHaveLength(1);
  });
  it('preserves close-before-success cancellation', async () => {
    await draw(owner); rpc(owner); await act(async () => root.render(null)); await settle({ ...emptyFor(owner), total: 12 });
    expect(text()).toBe(''); expect(reads).toHaveLength(1);
  });
});

it('preserves make model/source filtering, bar values and captured popup/tab actions', async () => {
  const owner = owners[0]; await draw(owner); await settle({ ...emptyMake, total: 10,
    top_models: [{ label: model, cnt: 5, avg_price: 12000, for_sale: 2 }, { label: 'Sedan', cnt: 3, avg_price: 8000, for_sale: 0 }],
    sources: [{ label: 'bat', cnt: 7 }, { label: 'mecum', cnt: 3 }] });
  expect(text()).toBe(`TOTAL VEHICLES10MODELS${model}52Sedan3SOURCESbat7mecum3TAB`);
  expect([...host.querySelectorAll<HTMLElement>('div[style*="transition: width"]')].map(node => node.style.width)).toEqual(['100%', '60%']);
  await click([...host.querySelectorAll('span')].find(node => node.textContent === model)!);
  let [element, title, width] = fixture.openPopup.mock.calls[0]; expect(element.type).toBe(ModelPopup); expect(element.props).toEqual({ make, model }); expect([title, width]).toEqual([model, 420]);
  await click(host.querySelector('[role="button"]')!); [element, title, width] = fixture.openPopup.mock.calls[1];
  expect(element.type).toBe(SourcePopup); expect(element.props).toEqual({ source: 'bat' }); expect([title, width]).toEqual(['BAT', 420]);
  await draw(owner, ' seD '); expect(text()).toBe('TOTAL VEHICLES10MODELSSedan3TAB');
  await click(host.querySelector('button')!); expect(window.open).toHaveBeenCalledWith(`/?tab=feed&make=${encodeURIComponent(make)}`, '_blank');
  expect(reads).toHaveLength(1); rpc(owner);
});
it('preserves make live/recent images, prices, dates and the selected-vehicle followup', async () => {
  const owner = owners[0], date = '2026-09-13T12:00:00Z'; await draw(owner); await settle({ ...emptyMake, total: 2, for_sale: 1,
    live_now: [{ id: 'make-live', year: 2000, model, price: 12500, thumbnail: 'https://images.test/make.jpg', source: 'bat' }],
    recent_sales: [{ id: 'make-sold', year: 1990, model: 'Sedan', sale_price: 24000, sale_date: date, thumbnail: null, mileage: 10, nuke_estimate: 25000, heat_score: 1 }] });
  expect(text()).toBe(`TOTAL VEHICLES2FOR SALE1LIVE NOWBAT2000 ${model}$13KSOLD LAST 90 DAYS1990 Sedan$24K${new Date(date).toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}TAB`);
  expect([...host.querySelectorAll('img')].map(node => node.getAttribute('src'))).toEqual(['https://images.test/make.jpg']);
  await vehicleFollowup(owner, `2000 ${model}`, 'make-live');
});
it('preserves the make price-topology threshold and existing canvas element', async () => {
  const owner = owners[0]; await draw(owner); await settle({ ...emptyMake, price_scatter: Array.from({ length: 5 }, (_, i) => ({ y: 1990 + i, p: 10000 + i * 1000 })) });
  expect(text()).toBe('TOTAL VEHICLES0Sale price sample · 5 pointsTAB'); expect(host.querySelectorAll('canvas')).toHaveLength(1); expect(reads).toHaveLength(1); rpc(owner);
});
const market = { name: make, priced: 37723, sold: 51473, outcomes: 60716, as_of: '2026-01-10T07:10:00.507579+00:00' };
const makePoints = Array.from({ length: 200 }, (_, i) => ({ y: 1985, p: i ? 30000 : 20000 }));

it('separates the full named market, its clock and link from the independent plot and vehicle counts', async () => {
  const owner = owners[0];
  await draw(owner);
  await settle({ ...emptyMake, total: 13055, for_sale: 404, counted_at: '2026-01-17T07:08:00Z',
    market_outcomes: market, price_sampled_at: '2026-01-16T21:40:00-04:00', price_scatter: makePoints });
  const panel = host.querySelector('section[aria-label="Market sales"]')!;
  expect(text()).toContain('Counts as of 2026-01-17 07:08 UTC');
  expect(panel.textContent).toContain('37,723 priced sales');
  expect(panel.textContent).toContain('51,473 marked sold');
  expect(panel.textContent).toContain('60,716 recorded outcomes');
  expect(panel.textContent).toContain('13,750 without a price');
  expect(panel.textContent).toContain('2026-01-10 07:10 UTC');
  expect(panel.textContent).not.toContain('200 points');
  const link = panel.querySelector('a')!;
  expect(link.getAttribute('href')).toBe('/?tab=market&make=Synthetic+%26+Make');
  expect(link.target).toBe('_blank');
  expect(link.rel).toContain('noopener');
  expect(link.getAttribute('aria-label')).toContain(make);
  expect(text()).toContain('Sale price sample · 200 points');
  expect(text()).toContain('The market can group different spellings.');
  expect(text()).toContain('The sample uses the exact make name.');
  expect(text()).toContain('The eligible count is unknown.');
  expect(host.querySelector('canvas')?.getAttribute('aria-label')).toContain('200');
  expect(text()).toContain('2 distinct year and price pairs');
  expect(text()).toContain('Sampled 2026-01-17 01:40 UTC');
  expect(text()).not.toContain('200 of');
  expect(reads).toHaveLength(1); rpc(owner);
});

it('allows a market group without a chart or dated popup count', async () => {
  await draw(owners[0]);
  await settle({ ...emptyMake, market_outcomes: { ...market, priced: 5, sold: 5, outcomes: 5 } });
  expect(text()).toContain('5 priced sales'); expect(text()).toContain('0 without a price');
  expect(text()).not.toContain('Counts as of'); expect(host.querySelector('canvas')).toBeNull();
  expect(reads).toHaveLength(1);
});

it.each([
  null, { ...market, name: make.toLowerCase() }, { ...market, priced: 4 }, { ...market, sold: 37000 },
  { ...market, outcomes: 50001 }, { ...market, as_of: null }, { ...market, as_of: 'yesterday' },
  { ...market, as_of: '2026-01-10' }, { ...market, sold: 51473.7 }, { ...market, priced: '37723' },
  { ...market, outcomes: 2 ** 56 },
])('keeps an independent plot if the dated market is missing or invalid (%#)', async measurement => {
  await draw(owners[0]);
  await settle({ ...emptyMake, market_outcomes: measurement, price_scatter: makePoints });
  expect(text()).toContain('Sale price sample · 200 points');
  expect(text()).toContain('No matching market total available.');
  expect(host.querySelector('a[href*="tab=market"]')).toBeNull();
  expect(host.querySelectorAll('canvas')).toHaveLength(1);
  expect(reads).toHaveLength(1);
});

it('retains the original response contract while the market reader is rolling out', async () => {
  await draw(owners[0]); await settle({ ...emptyMake, price_scatter: makePoints });
  expect(text()).toContain('Sale price sample · 200 points');
  expect(text()).not.toContain('No matching market total');
  expect(host.querySelector('a[href*="tab=market"]')).toBeNull();
});

it('drops the previous make and its link if another make is still loading or fails', async () => {
  await draw(owners[0]); await settle({ ...emptyMake, market_outcomes: market });
  expect(text()).toContain('37,723 priced sales');
  await act(async () => root.render(<MakePopup make="Separate" />));
  expect(text()).toBe('LOADING...');
  await settle({}, 500, 1);
  expect(text()).toBe('Make details unavailable.');
  expect(host.querySelector('a')).toBeNull();
  expect(reads).toHaveLength(2);
});
it('shows one model year once and avoids inferring the currency of untyped prices', async () => {
  const ctx = {
    scale: vi.fn(), fillRect: vi.fn(), fillText: vi.fn(), beginPath: vi.fn(), moveTo: vi.fn(),
    lineTo: vi.fn(), stroke: vi.fn(), arc: vi.fn(), fill: vi.fn(),
  };
  const context2d: (type: '2d') => CanvasRenderingContext2D | null = HTMLCanvasElement.prototype.getContext;
  vi.mocked(context2d).mockReturnValue(ctx as unknown as CanvasRenderingContext2D);
  await draw(owners[0]); await settle({ ...emptyMake, market_outcomes: market, price_scatter: makePoints });
  const labels = ctx.fillText.mock.calls;
  const years = labels.filter(([label]) => label === '1985');
  expect(years).toHaveLength(1);
  expect(ctx.arc).toHaveBeenCalledTimes(200);
  expect(ctx.arc.mock.calls.every(([x]) => x === years[0][1])).toBe(true);
  expect(labels.some(([label]) => label.includes('$'))).toBe(false);
  expect(text()).toContain('Currency can vary');
});

it('preserves model local filtering, persistent source facets and captured tab URL', async () => {
  const owner = owners[1]; await draw(owner); await settle({ ...emptyModel, total: 2, recent_sales: [], live_now: [], sources: [{ label: 'bat', cnt: 2 }] });
  await draw(owner, 'unmatched'); expect(text()).toBe('Same make & model on file2SOURCESbat2TAB');
  await click(host.querySelector('button')!); expect(window.open).toHaveBeenCalledWith(`/?tab=feed&make=${encodeURIComponent(make)}&model=${encodeURIComponent(model)}`, '_blank');
  expect(reads).toHaveLength(1); rpc(owner);
});
it('preserves model live/recent rows, prices, clocks, mileage, estimate and vehicle followup', async () => {
  const owner = owners[1], date = '2026-09-13T12:00:00Z'; await draw(owner); await settle({ ...emptyModel, total: 2,
    live_now: [{ id: 'model-live', year: 2000, make, model, sale_price: 12500, primary_image_url: 'https://images.test/model.jpg', sale_date: null, mileage: 12345.9, nuke_estimate: 14000 }],
    recent_sales: [{ id: 'model-sold', year: 1990, make, model: 'Sedan', sale_price: 24000, primary_image_url: null, sale_date: date, mileage: null, nuke_estimate: null }] });
  expect(text()).toBe(`Same make & model on file2FOR SALE NOW2000 ${model}$13K12,345 miest. $14KRECENT SALES1990 Sedan$24K${new Date(date).toLocaleDateString('en-US', { month: 'short', year: '2-digit' })}TAB`);
  expect([...host.querySelectorAll('img')].map(node => node.getAttribute('src'))).toEqual(['https://images.test/model.jpg']);
  await vehicleFollowup(owner, `2000 ${model}`, 'model-live');
});
it('preserves model price-topology threshold, year range and existing canvas element', async () => {
  const owner = owners[1]; await draw(owner); await settle({ ...emptyModel, year_range: { min: 1990, max: 1994 }, price_scatter: Array.from({ length: 5 }, (_, i) => ({ y: 1990 + i, p: 10000 + i * 1000 })) });
  expect(text()).toBe('Same make & model on file0YEARS1990–1994Sale price sample · 5 pointsTAB'); expect(host.querySelectorAll('canvas')).toHaveLength(1); expect(reads).toHaveLength(1); rpc(owner);
});

it('counts all eligible vehicles even when several share a year and amount', async () => {
  const owner = owners[1];
  await draw(owner);
  const points = Array.from({ length: 252 }, (_, i) => ({ y: 1985 + (i % 20), p: 8000 + i * 5, n: i < 29 ? 2 : 1 }));
  await settle({ ...emptyModel, total: 1948, price_scatter: points });
  expect(text()).toContain('Same make & model on file1,948');
  expect(text()).not.toContain('Model group');
  expect(text()).toContain('Recorded sale prices · 281 of 1,948 vehicles');
  expect(host.querySelector('canvas')?.getAttribute('aria-label')).toBe('Recorded sale prices · 281 of 1,948 vehicles');
  expect(reads).toHaveLength(1);
});
it('shows five sales at a single year and price with the density of five dots', async () => {
  const fills: string[] = [];
  const ctx = {
    scale: vi.fn(), fillRect: vi.fn(), fillText: vi.fn(), beginPath: vi.fn(), moveTo: vi.fn(),
    lineTo: vi.fn(), stroke: vi.fn(), arc: vi.fn(), fillStyle: '', fill() { fills.push(this.fillStyle); },
  };
  const context2d: (type: '2d') => CanvasRenderingContext2D | null = HTMLCanvasElement.prototype.getContext;
  vi.mocked(context2d).mockReturnValue(ctx as unknown as CanvasRenderingContext2D);
  await draw(owners[1]);
  await settle({ ...emptyModel, total: 6, price_scatter: [{ y: 1986, p: 9000, n: 5 }] });
  expect(host.querySelector('canvas')?.getAttribute('aria-label')).toBe('Recorded sale prices · 5 of 6 vehicles');
  expect(ctx.arc).toHaveBeenCalledTimes(1);
  expect(fills).toEqual(['rgba(42, 42, 42, 0.96875)']);
  expect(ctx.fillText.mock.calls.filter(([label]) => label === '1986')).toHaveLength(1);
});
it.each([
  { total: 8, points: [{ y: 1990, p: 9000, n: 4 }] },
  { total: 4, points: [{ y: 1990, p: 9000, n: 5 }] },
  { total: 9, points: [{ y: 1990, p: 9000, n: 6 }, { y: 1990, p: 9500 }] },
])('keeps the threshold for fewer than five verifiable records %#', async ({ total, points }) => {
  await draw(owners[1]);
  await settle({ ...emptyModel, total, price_scatter: points });
  expect(host.querySelector('canvas')).toBeNull();
});

it('does not extrapolate a partially counted set or show a null year range', async () => {
  const owner = owners[1]; await draw(owner);
  const points = Array.from({ length: 100 }, (_, i) => ({ y: 1990 + i % 20, p: 7000 + i, n: i ? 3 : undefined }));
  await settle({ ...emptyModel, total: 525, year_range: { min: null, max: null }, price_scatter: points });
  expect(text()).toContain('Sale price sample · 100 points');
  expect(text()).not.toMatch(/YEARS|Recorded sale prices/);
});

it('dates the stored make counts without adding a second popup request', async () => {
  const owner = owners[0];
  await draw(owner);
  await settle({ ...emptyMake, total: 163947, for_sale: 23113, counted_at: '2026-12-22T20:17:00.656842+00:00' });
  expect(text()).toContain('163,947FOR SALE23,113Counts as of 2026-12-22 20:17 UTC');
  expect(reads).toHaveLength(1);
  rpc(owner);
});

async function timeout(index: number) {
  await act(async () => reads[index].resolve(new Response(
    JSON.stringify({ code: '57014', message: privateMessage }),
    { status: 500, headers: { 'Content-Type': 'application/json' } },
  )));
}

it('keeps the filtered feed reachable while loading, on timeout and through one deliberate retry', async () => {
  const owner = owners[1];
  await draw(owner);
  const target = `/?tab=feed&make=${encodeURIComponent(make)}&model=${encodeURIComponent(model)}`;
  expect(host.querySelector('a')?.getAttribute('href')).toBe(target);
  expect(host.querySelector('a')?.target).toBe('_blank');
  await timeout(0);
  expect(host.querySelector('[role=status]')?.textContent).toBe('Model details timed out.');
  expect(text()).not.toContain(privateMessage);
  expect(host.querySelector('a')?.getAttribute('href')).toBe(target);
  await draw(owner, 'Coupe');
  expect(reads).toHaveLength(1);
  const retry = host.querySelector('button')!;
  expect(retry.textContent).toBe('Try again');
  await click(retry);
  expect(reads).toHaveLength(2);
  expect(reads[1].body).toEqual(reads[0].body);
  expect(reads[1].url.href).toEqual(reads[0].url.href);
  expect(host.querySelector('button')).toBeNull();
  expect(host.querySelector('a')?.getAttribute('href')).toBe(target);
  await settle({ ...emptyModel, total: 14 }, 200, 1);
  expect(text()).toBe('Same make & model on file14TAB');
  expect(reads).toHaveLength(2);
});

it('clears prior totals and ignores a late timeout when the model changes', async () => {
  await draw(owners[1]);
  await settle({ ...emptyModel, total: 71 });
  await act(async () => root.render(<ModelPopup make={make} model="Wagon" />));
  expect(text()).not.toContain('71');
  await act(async () => root.render(<ModelPopup make={make} model="Roadster" />));
  await timeout(1);
  expect(host.querySelector('button')).toBeNull();
  expect(host.querySelector('a')?.getAttribute('href')).toContain('model=Roadster');
  await settle({ ...emptyModel, total: 21 }, 200, 2);
  expect(text()).toBe('Same make & model on file21TAB');
});

it('stays closed if the user retries a model and then leaves', async () => {
  await draw(owners[1]);
  await timeout(0);
  await click(host.querySelector('button')!);
  await act(async () => root.render(null));
  await settle({ ...emptyModel, total: 19 }, 200, 1);
  expect(text()).toBe('');
  expect(reads).toHaveLength(2);
});
