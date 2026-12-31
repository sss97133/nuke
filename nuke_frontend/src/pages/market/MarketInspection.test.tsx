// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, useSearchParams } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import MarketLine from './MarketLine';
import { initialInspection, inspectionParams, readInspection } from './paceSelection';
import { offsetDay } from './marketRecords';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));

const day = '2026-03-01';
const outgoing = offsetDay(day, -30);
const nextDay = offsetDay(day, 1);
const revision = 'a'.repeat(64);
const asOf = '2026-03-02T03:21:02.103Z';
const make = 'Example';
const scope = { brand: make, family_key: null };
const one = '00000000-0000-4000-abcd-000000000001';
const two = '00000000-0000-4000-abcd-000000000002';
const entry = { vehicle_id: one, sale_date: day, year: 1974, brand: make, model: 'Coupe', source: 'A', usd: 150, image_url: null };
const exit = { ...entry, vehicle_id: two, sale_date: outgoing, usd: 300 };
const series = {
  scope, houses: ['A'], as_of: asOf, last_settled: day, settling_from: nextDay, window_days: 30,
  days: Array.from({ length: 32 }, (_, i) => {
    const d = offsetDay(outgoing, i);
    return [d, +(d === day || d === outgoing), d === day ? 150 : d === outgoing ? 300 : 0,
      d === nextDay ? null : .03, d === nextDay ? null : d === day ? 5 : 10];
  }),
  ranges: { '1m': { start: outgoing, end: day, n30_end: 1, n30_start: 1, usd30_start: 300, usd30_end: 150,
    pace_n_end: .03, pace_usd_end: 5, enough: false } },
};
function Explorer() {
  const [params, setParams] = useSearchParams();
  return <MarketLine brand={make} familyKey={null} scopeLabel={make} range="1m" onRange={vi.fn()}
    inspection={readInspection(params)} onInspect={selection => setParams(inspectionParams(params, selection))} />;
}
let host: HTMLDivElement, root: Root, client: QueryClient;
const mount = async (url = '/') => {
  await act(async () => {
    root.render(<MemoryRouter initialEntries={[url]}>
      <QueryClientProvider client={client}><Explorer /></QueryClientProvider>
    </MemoryRouter>);
    await import('./MarketInspection');
  });
  await flush();
};
const flush = () => act(async () => { await vi.advanceTimersByTimeAsync(15); });
const get = (s: string) => host.querySelector<HTMLElement>(s)!;
const hit = async (selector: string) => {
  await act(async () => get(selector).click());
  await flush();
};
const key = async (key: string) => {
  await act(async () => { get('.market-line__plot').dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true })); });
  await flush();
};
const calls = () => rpc.mock.calls.filter(([name]) => name === 'market_pace_members').map(([, params]) => params);
beforeEach(() => {
  (globalThis as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers();
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  client = new QueryClient();
  rpc.mockReset().mockImplementation((name: string, q) => {
    if (name === 'market_pace_series') return Promise.resolve({ data: series });
    const row = q.p_through === outgoing ? exit : entry;
    return { abortSignal: () => Promise.resolve({ data: {
      state: 'ok', scope, grain: 'vehicle_record', check: 'exact', as_of: asOf, last_settled: day,
      house: null, exclude: false, from: offsetDay(q.p_through, 1 - q.p_days), through: q.p_through,
      days: q.p_days, n: 1, usd: row.usd, revision, rows: [row], next: null,
    } }) };
  });
});
afterEach(() => {
  act(() => root.unmount());
  client.clear();
  host.remove();
  vi.useRealTimers();
});

it('previews once, keeps scrubbing local, then inspects recorded amounts and profiles at the committed dates', async () => {
  await mount();
  expect(calls()).toHaveLength(0);
  await act(async () => { await vi.advanceTimersByTimeAsync(375); });
  expect(calls()).toEqual([expect.objectContaining({ p_through: day, p_days: 1 })]);
  await key('ArrowLeft');
  await key('ArrowLeft');
  await key('ArrowRight');
  expect(calls()).toHaveLength(1);
  await key('Enter');
  expect(calls()[1]).toMatchObject({ p_days: 30, p_through: day });
  expect(get('.market-record').getAttribute('href')).toBe('/vehicle/' + one);
  await hit('.market-inspect [aria-label^="Left the window"]');
  expect(calls()).toContainEqual(expect.objectContaining({ p_days: 1, p_through: outgoing }));
  expect(get('.market-record').getAttribute('href')).toBe('/vehicle/' + two);
  await key(' ');
  expect(get('.market-record').getAttribute('href')).toBe('/vehicle/' + one);
  expect(calls()).toHaveLength(4);
  await key('Escape');
  expect(get('.market-record')).toBeNull();
});

it('withholds a revised link until the reader deliberately refreshes it', async () => {
  const params = inspectionParams(new URLSearchParams(), { ...initialInspection, pin: { view: 'day', day }, check: 'b'.repeat(64) });
  await mount('/?' + params);
  expect(host.textContent).toContain('set of records has changed');
  expect(get('.market-record')).toBeNull();
  expect(host.textContent).not.toContain('Copy view');
  await hit('.market-inspect [role=status] button');
  expect(get('.market-record').getAttribute('href')).toBe('/vehicle/' + one);
});

it('never changes the date of an expired link', async () => {
  await mount('/?paceDay=2022-01-01&paceView=day');
  expect(host.textContent).toContain('Jan 1, 2022');
  expect(host.textContent).toContain('outside the available chart');
  expect(calls()).toHaveLength(0);
  await hit('.market-line__retry button');
  expect(get('.market-line__plot')).toBeTruthy();
});

it('cannot silently substitute the combined series for an unavailable venue', async () => {
  await mount('/?paceHouse=Missing');
  expect(host.textContent).toContain('outside the available chart');
  expect(calls()).toHaveLength(0);
});

it('checks the comparison even if the primary membership still matches', async () => {
  const params = inspectionParams(new URLSearchParams(), {
    ...initialInspection, pin: { view: 'window', day }, check: revision, basis: '1.2025-01-01_3_590',
  });
  await mount('/?' + params);
  expect(host.textContent).toContain('dates or totals in this comparison changed');
  expect(host.textContent).not.toContain('590');
  expect(get('.market-record')).toBeNull();
  expect(host.textContent).not.toContain('Copy view');
});

it('withholds the result for an equal-price replacement in the paired window', async () => {
  const params = inspectionParams(new URLSearchParams(), {
    ...initialInspection, pin: { view: 'window', day }, check: revision, peer: 'c'.repeat(64),
  });
  await mount('/?' + params);
  expect(calls()).toHaveLength(2);
  expect(calls()[1]).toMatchObject({ p_through: outgoing, p_days: 30 });
  expect(host.textContent).toContain('set of records has changed');
  expect(get('.market-record')).toBeNull();
  expect(host.textContent).not.toContain('Copy view');
});

it.each(['before', 'after'])('keeps the cursor if the route resolves %s the next Enter', async timing => {
  const change = vi.fn();
  const render = async (inspection = initialInspection) => {
    await act(async () => {
      root.render(<MemoryRouter><QueryClientProvider client={client}>
        <MarketLine brand={make} familyKey={null} scopeLabel={make} range="1m" onRange={vi.fn()}
          inspection={inspection} onInspect={change} />
      </QueryClientProvider></MemoryRouter>);
      await import('./MarketInspection');
    });
    await flush();
  };
  // The rightmost day is still settling. Start two keys to its left, open
  // a bar, then step to the last settled day before the route has caught up.
  await render();
  await key('ArrowLeft');
  await key('ArrowLeft');
  await key(' ');
  expect(change).toHaveBeenLastCalledWith(expect.objectContaining({ pin: { day: offsetDay(day, -1), view: 'day' } }));
  await key('ArrowRight');
  if (timing === 'before') await render(change.mock.calls[0][0]);
  await key('Enter');
  expect(change).toHaveBeenLastCalledWith(expect.objectContaining({ pin: { day, view: 'window' } }));
  if (timing === 'after') expect(calls()).toHaveLength(0);
});
