// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import AIAccessPage from './AIAccessPage';

const fixture = vi.hoisted(() => ({ rpc: vi.fn(), invoke: vi.fn() }));
const toast = vi.hoisted(() => ({ showToast: () => undefined }));
vi.mock('../../hooks/useToast', () => ({ useToast: () => toast }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc, functions: { invoke: fixture.invoke }, auth: { getSession: async () => ({ data: { session: null } }) } } }));
let host: HTMLDivElement, root: Root;
beforeEach(() => { Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true }); fixture.invoke.mockReset(); host = document.createElement('div'); document.body.append(host); root = createRoot(host); });
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });
const open = () => act(async () => root.render(<MemoryRouter><AIAccessPage /></MemoryRouter>));

it('sends a person to their profile to connect a plan and never offers to sign in to one', async () => {
  fixture.rpc.mockResolvedValue({ data: 1250, error: null });
  await open();
  expect([...host.querySelectorAll('a')].map(a => [a.textContent, a.getAttribute('href')])).toEqual([['Agents on your profile', '/profile']]);
  expect([...host.querySelectorAll('button')].map(b => b.textContent)).toEqual(['Add $10', 'Add $25', 'Add $50', '+ Add Key']);
  expect(host.textContent).toContain('Credit balance$12.50');
  expect(fixture.invoke).not.toHaveBeenCalled();
});

it('a balance that could not be read is not shown as zero', async () => {
  fixture.rpc.mockResolvedValue({ data: null, error: { code: '57014' } });
  await open();
  expect(host.textContent).toContain('Credit balance\u2014');
  expect(host.textContent).not.toContain('$0.00');
});
