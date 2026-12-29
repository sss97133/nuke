// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc } }));
vi.mock('recharts', () => ({ ResponsiveContainer: () => null, Treemap: () => null, Tooltip: () => null }));
vi.mock('../../../components/common/MakeIdentity', () => ({ MakeIdentity: ({ make }: { make: string }) => <span>{make}</span> }));
vi.mock('../../../components/vehicles/micro-portals/MicroPortal', () => ({
  default: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
}));
import { clearPortalCache } from '../../../components/vehicles/micro-portals/useMicroPortalData';
import YearPortal from '../../../components/vehicles/micro-portals/YearPortal';
import MakePortal from '../../../components/vehicles/micro-portals/MakePortal';
import ModelPortal from '../../../components/vehicles/micro-portals/ModelPortal';
import { BrandHeartbeat } from './BrandHeartbeat';

let root: Root, host: HTMLDivElement;
const make = 'Example';
const model = 'Example Sport';
const stamp = '2026-10-19T13:15:00Z';
const summary = { make: 'example', total_listings: 106, median_price: 40000, sell_through_pct: 0.94,
  top_models: [{ model: 'North', count: 51 }, { model: 'South', count: 20 }] };
const previous = { last_measured: summary, computed_at: stamp };
const selected = { make, model, total_listings: 9, median_price: 21000, p25: 12000, p75: 28000, avg_days_on_market: 22 };

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  rpc.mockReset();
  clearPortalCache();
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  vi.unstubAllGlobals();
});

const draw = async (node: React.ReactNode) => { await act(async () => root.render(node)); };
const text = () => host.textContent ?? '';
const reply = (data: unknown) => ({ data, error: null });

it('labels the broad make separately from the model, with the measurement and top-group denominator', async () => {
  rpc.mockImplementation(async name => reply(name === 'get_make_market_stats' ? previous : selected));
  await draw(<BrandHeartbeat make={make} model={model} />);
  expect(text()).toContain('ExampleAll models');
  expect(text()).toContain('Last measured 2026-10-19 13:15 UTC');
  expect(text()).toContain('Priced records106');
  expect(text()).toContain('Marked sold94%');
  expect(text()).toContain('2 leading model groups · 71 of 106 priced records');
  expect(text()).toContain('Example Sport · Model group');
  expect(text()).toContain('recorded or standardized model name');
  expect(text()).toContain('Groups can overlap.');
  expect(text()).toContain('Priced records9');
  expect(text()).toContain('25th percentile$12K');
  expect(text()).toContain('75th percentile$28K');
  expect(text()).toContain('Avg. age of sold records22 days');
  expect(text()).not.toMatch(/stable/i);
  await act(async () => host.querySelector('button')!.click());
  expect(text()).toContain('106 priced records');
  expect(text()).toContain('Last measured');
  expect(text()).not.toContain('Example Sport');
  expect(rpc.mock.calls).toEqual([
    ['get_make_market_stats', { p_make: make }],
    ['get_model_market_stats', { p_make: make, p_model: model }],
  ]);
});

it('does not lose a model result when the broader measurement is unavailable', async () => {
  rpc.mockImplementation(async name => name === 'get_make_market_stats' ? reply(null) : reply(selected));
  await draw(<BrandHeartbeat make={make} model={model} />);
  expect(text()).toContain('Example Sport · Model group');
  expect(text()).toContain('Groups can overlap.');
  expect(text()).toContain('Priced records9');
  expect(text()).not.toContain('All models');
});

it('does not carry a previous make or a slow model over a filter change', async () => {
  let late!: (value: ReturnType<typeof reply>) => void;
  rpc.mockResolvedValueOnce(reply(previous))
    .mockReturnValueOnce(new Promise(resolve => { late = resolve; }))
    .mockResolvedValueOnce(reply({ ...summary, make: 'another', total_listings: 2, top_models: [] }));
  await draw(<BrandHeartbeat make={make} model={model} />);
  await draw(<BrandHeartbeat make="Another" />);
  await act(async () => late(reply(selected)));
  expect(text()).toContain('AnotherAll models');
  expect(text()).not.toContain('Groups can overlap.');
  expect(text()).toContain('Priced records2');
  expect(text()).not.toContain('106');
  expect(text()).not.toContain('Example Sport');
});

it('shows dated year and make prices, including the fraction at the correct scale', async () => {
  rpc.mockResolvedValueOnce(reply({ ...summary, year: 1975, computed_at: stamp, sell_through_pct: 1 }))
    .mockResolvedValueOnce(reply(previous));
  await draw(<YearPortal year={1975} activePortal="year" onOpen={vi.fn()} />);
  expect(text()).toContain('Measured 2026-10-19 13:15 UTC');
  expect(text()).toContain('Marked sold100%');
  expect(text().match(/Median/g)).toHaveLength(1);
  await draw(<MakePortal make={make} activePortal="make" onOpen={vi.fn()} />);
  expect(text()).toContain('Marked sold94%');
  expect(text()).toContain('Last measured 2026-10-19 13:15 UTC');
});

it('uses the returned model percentiles without inventing a missing trend', async () => {
  rpc.mockResolvedValueOnce(reply(selected));
  await draw(<ModelPortal make={make} model={model} activePortal="model" onOpen={vi.fn()} />);
  expect(text()).toContain('Example Sport · Model group');
  expect(text()).toContain('Groups can overlap.');
  expect(text()).toContain('P25');
  expect(text()).toContain('P75');
  expect(text()).not.toMatch(/stable/i);
});

it('explains model grouping even when the group only has a count', async () => {
  rpc.mockResolvedValueOnce(reply({ make, model, total_listings: 1 }));
  await draw(<ModelPortal make={make} model={model} activePortal="model" onOpen={vi.fn()} />);
  expect(text()).toContain('Example Sport · Model group');
  expect(text()).toContain('Priced records1');
  expect(text()).toContain('recorded or standardized model name');
  expect(text()).not.toContain('Median');
  expect(rpc).toHaveBeenCalledTimes(1);
});
