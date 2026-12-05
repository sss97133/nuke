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
