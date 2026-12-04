// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

vi.mock('../../lib/supabase', () => ({
  supabase: { auth: { getSession: async () => ({ data: { session: { access_token: 'user-jwt' } } }) } },
  getSupabaseFunctionsUrl: () => 'https://fn.test/functions/v1',
  SUPABASE_ANON_KEY: 'anon',
}));
import { InstagramConnectRow, INSTAGRAM_PRETAP } from './InstagramConnect';

let container: HTMLDivElement, root: Root;
const assign = vi.fn();
beforeEach(() => {
  (globalThis as unknown as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
  Object.defineProperty(window, 'location', { configurable: true, value: { origin: 'https://nuke.ag', assign } });
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); vi.unstubAllGlobals(); assign.mockReset(); });

it('shows the row with the pre-tap line when the server answers, and opens the authorize URL on click', async () => {
  const fetchMock = vi.fn(async () => new Response(JSON.stringify({ authorize_url: 'https://www.instagram.com/oauth/authorize?x=1' }), { status: 200 }));
  vi.stubGlobal('fetch', fetchMock);
  await act(async () => root.render(<InstagramConnectRow />));
  expect(container.textContent).toContain('Instagram');
  expect(container.textContent).toContain(INSTAGRAM_PRETAP);
  expect(INSTAGRAM_PRETAP).toBe('Instagram may ask to switch account type — tap Change, then Creator.');
  const call = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
  expect(call[0]).toBe('https://fn.test/functions/v1/instagram-connect/start?mode=json&return_to=https%3A%2F%2Fnuke.ag%2Fconnected%2Finstagram');
  expect((call[1].headers as Record<string, string>).Authorization).toBe('Bearer user-jwt');
  await act(async () => container.querySelector('button')!.click());
  expect(assign).toHaveBeenCalledWith('https://www.instagram.com/oauth/authorize?x=1');
});

it('renders nothing when the server refuses (no organization this account manages)', async () => {
  vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ error: 'no_org', message: 'x' }), { status: 409 })));
  await act(async () => root.render(<InstagramConnectRow />));
  expect(container.innerHTML).toBe('');
});
