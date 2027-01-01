// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
vi.mock('../../lib/track', () => ({ track: vi.fn() }));
import { ConnectAI } from './ConnectAI';

const agent = (key: string, name: string, over = {}) => ({ agent: key, name, connected: false, usage: null, outputs: null, connections: [], last_active_at: null, plan_usage_url: null,
  connect: { url: `https://${key}.example/add`, prefilled: key === 'claude', steps: [`Paste it in ${name}.`] }, ...over });
let node: HTMLDivElement, root: Root;
beforeEach(() => { Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true }); node = document.createElement('div'); document.body.append(node); root = createRoot(node); });
afterEach(async () => { await act(async () => root.unmount()); node.remove(); });
const show = async (agents: unknown[]) => {
  fixture.rpc.mockResolvedValue({ data: { server_url: 'https://nuke.example/mcp', agents }, error: null });
  await act(async () => root.render(<QueryClientProvider client={new QueryClient()}><ConnectAI userId="me" /></QueryClientProvider>));
  await act(async () => { await new Promise(r => setTimeout(r, 20)); });
};

it('offers the filled-in link where there is one, and the address and steps where there is not', async () => {
  await show([agent('claude', 'Claude'), agent('chatgpt', 'ChatGPT')]);
  expect(node.querySelector('a[aria-label="Connect Claude"]')?.getAttribute('href')).toBe('https://claude.example/add');
  expect(node.textContent).not.toContain('nuke.example');
  await act(async () => node.querySelector<HTMLButtonElement>('button[aria-label="Connect ChatGPT"]')!.click());
  expect(node.textContent).toContain('Paste it in ChatGPT.'); expect(node.textContent).toContain('https://nuke.example/mcp');
});
it('once one is connected it says what to tell it and offers no buttons', async () => {
  await show([agent('claude', 'Claude', { connected: true }), agent('chatgpt', 'ChatGPT')]);
  expect(node.textContent).toContain('Claude is connected.'); expect(node.querySelector('button, a')).toBeNull();
});
