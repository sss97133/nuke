// @vitest-environment jsdom
// The two developer pages against the answers api-keys-manage gives: the list as { data: [...] }, a new key as { data: { key } }.
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import DeveloperDashboard from './DeveloperDashboard';
import DeveloperSignup from './DeveloperSignup';

const invoke = vi.hoisted(() => vi.fn());
const auth = vi.hoisted(() => ({ user: { id: 'viewer-a' }, session: { access_token: 'synthetic-a' }, loading: false }));
vi.mock('../hooks/useAuth', () => ({ useAuth: () => auth }));
vi.mock('../lib/supabase', () => ({ supabase: { functions: { invoke }, auth: {
  signUp: async () => ({ data: { user: { id: 'viewer-a' }, session: { access_token: 'synthetic-a' } }, error: null }),
  getSession: async () => ({ data: { session: { access_token: 'synthetic-a' } } }),
} } }));
const key = { id: 'synthetic-key', name: 'Garage reader', key_prefix: 'abcd1234', is_active: true, rate_limit_per_hour: 1000, rate_limit_remaining: 800, last_used_at: null, expires_at: null, created_at: '2026-10-01T00:00:00Z', requests_24h: 7 };
let host: HTMLDivElement, root: Root;
beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  invoke.mockReset();
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });
const mount = (page: React.ReactElement) => act(async () => root.render(<MemoryRouter>{page}</MemoryRouter>));
async function click(label: string) {
  const button = [...host.querySelectorAll('button')].find(b => b.textContent?.trim() === label);
  expect(button, label).toBeDefined(); await act(async () => button!.click());
}
async function fill(type: string, value: string) {
  const input = host.querySelector<HTMLInputElement>(`input[type="${type}"]`)!;
  await act(async () => { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, value); input.dispatchEvent(new Event('input', { bubbles: true })); });
}

it('lists the keys a person has', async () => {
  invoke.mockResolvedValue({ data: { data: [key] }, error: null });
  await mount(<DeveloperDashboard />);
  expect(host.textContent).toContain('Garage reader');
  expect(host.textContent).not.toContain('No API keys yet');
});
it('keeps a list that could not be read apart from no keys', async () => {
  invoke.mockResolvedValue({ data: null, error: new Error('503') });
  await mount(<DeveloperDashboard />);
  expect(host.textContent).toContain('Your keys could not be read');
  expect(host.textContent).not.toContain('No API keys yet');
  expect(host.textContent).not.toContain('0Active Keys');
});
it('shows a new key the one time it can be seen', async () => {
  invoke.mockImplementation(async (_name: string, { method }: { method: string }) =>
    method === 'POST' ? { data: { data: { ...key, key: 'nk_live_synthetic' } }, error: null } : { data: { data: [key] }, error: null });
  await mount(<DeveloperDashboard />);
  await click('Create Key');
  expect(host.textContent).toContain('nk_live_synthetic');
  expect(host.textContent).not.toContain('Failed to create key');
});
it('hands a new developer the key their sign-up made', async () => {
  invoke.mockResolvedValue({ data: { data: { ...key, key: 'nk_live_synthetic' } }, error: null });
  await mount(<DeveloperSignup />);
  await fill('email', 'someone@example.invalid'); await fill('password', 'synthetic-pass');
  await click('Create Account & Get API Key');
  expect(host.textContent).toContain('nk_live_synthetic');
  expect(host.textContent).not.toContain('failed to generate API key');
});
