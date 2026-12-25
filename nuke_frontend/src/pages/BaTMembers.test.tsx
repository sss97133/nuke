// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, expect, it, vi } from 'vitest';

// Every count belongs to a Cars & Bids member; a read that asks for BaT rows finds none.
vi.mock('../lib/supabase', () => ({ supabase: { from(table: string) {
  let bat = false;
  const query: any = {
    eq(_field: string, value: string) { bat ||= value === 'bat'; return query; },
    then(resolve: any, reject: any) {
      return Promise.resolve(table === 'external_identities'
        ? { data: [{ id: 'member', handle: 'fixture', metadata: {} }], error: null }
        : { count: bat ? 0 : 7, error: null }).then(resolve, reject);
    },
  };
  for (const step of ['select', 'or', 'order', 'limit', 'not', 'is', 'range']) query[step] = () => query;
  return query;
} } }));
import BaTMembers from './BaTMembers';

const host = document.createElement('div');
afterEach(() => { host.remove(); });

it('counts and names Cars & Bids members when that house is picked', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  document.body.append(host);
  const root = createRoot(host);
  await act(async () => { root.render(<MemoryRouter><BaTMembers /></MemoryRouter>); });
  const house = [...host.querySelectorAll('select')].find(s => s.querySelector('option[value="cars_and_bids"]'))!;
  await act(async () => { house.value = 'cars_and_bids'; house.dispatchEvent(new Event('change', { bubbles: true })); });
  expect(host.textContent).toContain('fixture');
  expect(host.querySelector('h1')?.textContent).toContain('Cars & Bids Members');
  await act(async () => { root.unmount(); });
});
