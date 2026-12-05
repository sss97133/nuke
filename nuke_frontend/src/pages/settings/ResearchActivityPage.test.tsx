// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { AuthContext } from '../../contexts/AuthContext';
import ResearchActivityPage from './ResearchActivityPage';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
let root: Root, container: HTMLDivElement;
const car = '40000000-0000-0000-0000-000000000001';
const spec = '53000000-0000-0000-0000-000000000002';
const job = '30000000-0000-0000-0000-000000000001';
const asOf = '2026-12-04T15:00:00Z';

function response(account: string, model?: string) {
  const topics = model ? [{ make: 'Ford', model, event_count: 1, vehicle_count: 1, active_days: 1 }] : [];
  return { data: { account_id: account, window_end: asOf, total_topics: topics.length, topics }, error: null };
}

async function renderAccount(owner: string | null) {
  await act(async () => root.render(
    <AuthContext.Provider value={{ user: owner ? { id: owner } : null, loading: false, session: null }}>
      <MemoryRouter><ResearchActivityPage /></MemoryRouter>
    </AuthContext.Provider>,
  ));
}

beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  rpc.mockReset();
  container = document.createElement('div');
  document.body.append(container);
  root = createRoot(container);
});

afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

it('keeps a late response from the previous account out of the new account and signed-out views', async () => {
  let finishPrevious!: (value: ReturnType<typeof response>) => void;
  rpc.mockReturnValueOnce({ abortSignal: () => new Promise(resolve => { finishPrevious = resolve; }) });
  rpc.mockReturnValueOnce({ abortSignal: async () => response('B') });
  await renderAccount('A');
  expect(container.textContent).toContain('Loading research activity');
  await renderAccount('B');
  await act(async () => { finishPrevious(response('A', 'Private-to-A')); });
  expect(container.textContent).toContain('No activity to show yet');
  expect(container.textContent).not.toContain('Private-to-A');
  await renderAccount(null);
  expect(container.textContent).toContain('Sign in');
  expect(rpc.mock.calls.map(([name]) => name)).toEqual(['get_my_research_activity', 'get_my_research_activity']);
});

it('rejects an account mismatch and exposes retry separately from a successful empty result', async () => {
  rpc.mockReturnValueOnce({ abortSignal: async () => response('B', 'Other-person-topic') });
  rpc.mockReturnValueOnce({ abortSignal: async () => response('A') });
  await renderAccount('A');
  expect(container.querySelector('[role="alert"]')?.textContent).toContain('could not be loaded');
  expect(container.textContent).not.toContain('Other-person-topic');
  const retry = [...container.querySelectorAll('button')].find(button => button.textContent === 'Try again');
  expect(retry).toBeDefined();
  await act(async () => { retry!.click(); });
  expect(container.textContent).toContain('No activity to show yet');
  expect(container.querySelector('[role="alert"]')).toBeNull();
});

it('shows the actual panel, frame and source datum when drilling into a vehicle', async () => {
  rpc.mockReturnValueOnce({ abortSignal: async () => {
    const summary = response('A', 'Mustang');
    return { ...summary, data: { ...summary.data, panel_focus: [{ zone_key: 'seller', event_count: 7,
      vehicle_count: 2, active_days: 2, topic_count: 2, latest_vehicle_id: car, latest_vehicle_title: '1993 Ford Mustang' }] } };
  }});
  rpc.mockReturnValueOnce({ abortSignal: async () => ({ data: {
    account_id: 'A', window_end: asOf, total_vehicles: 1,
    work_evidence: { total_witnesses: 1, witnesses: [{ vehicle_id: car, work_order_id: job,
      operation_id: '51000000-0000-0000-0000-000000000002', specification_id: spec, line_number: 1,
      direction: 'for', kind: 'reported_performed_spec', strength: 'corroborating', process_key: 'welding.mig',
      public_job: true, viewer_is_performer: true }] },
    panel_focus: [{ zone_key: 'seller', event_count: 6, vehicle_count: 1, active_days: 2,
      latest_vehicle_id: car, latest_vehicle_title: '1993 Ford Mustang' }], vehicles: [{
      vehicle_id: car, title: '1993 Ford Mustang', active_days: 1, event_count: 1, zone_panels: 1, other_events: 1,
      recent_events: [{ at: asOf, kind: 'zone_panel_open', destination: 'panel', client: 'ios',
        frame_key: 'battle', rule_frame_key: '*', zone_key: 'seller', datum_key: 'seller_type' }],
    }],
  }, error: null }) });
  await renderAccount('A');
  const summary = container.querySelector('summary');
  await act(async () => { summary!.click(); });
  expect(container.querySelector('details')?.open).toBe(true);
  expect(container.querySelector('details')?.textContent).toContain('7 opens');
  expect(container.querySelector('details')?.textContent).toContain('2 topics');
  const topic = [...container.querySelectorAll('button')].find(button => button.textContent?.includes('Mustang'));
  await act(async () => { topic!.click(); });
  expect(container.textContent).toContain('1 card panel open');
  const focus = container.querySelector('[aria-label="Card panels you opened"]');
  expect(focus?.textContent).toContain('6 opens');
  expect(focus?.textContent).toContain('1 vehicle · 2 active days');
  expect(container.textContent).toContain('Opened seller panel · Battle · seller type');
  expect(container.querySelector(`a[href="/vehicle/${car}"]`)?.textContent).toBe('1993 Ford Mustang');
  expect(container.querySelector('[aria-label="Work on these vehicles"]')?.textContent).toContain('Reported performed · MIG welding');
  expect(container.querySelector(`a[href="/jobs/${job}#job-specification-${spec}"]`)?.textContent).toBe('Open performed specification');
  await renderAccount(null);
  expect(container.textContent).not.toContain('MIG welding');
  expect(container.textContent).not.toContain('seller type');
});
