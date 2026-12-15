// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
const fixture = vi.hoisted(() => ({ rpc: vi.fn(), photos: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc, from: (table: string) => {
  const asked: unknown[][] = [];
  const chain: Record<string, unknown> = { then: (ok: () => void, no: () => void) => Promise.resolve(fixture.photos(table, asked)).then(ok, no) };
  for (const verb of ['select', 'in', 'eq', 'not']) chain[verb] = (...args: unknown[]) => { asked.push([verb, ...args]); return chain; };
  return Object.assign(chain, { abortSignal: () => chain });
} } }));
vi.mock('../../components/PrefetchLink', () => ({ default: ({ to, children, ...props }: React.PropsWithChildren<{ to: string }>) => <a href={to} {...props}>{children}</a> }));
import UserAgents from './UserAgents';
import { answer } from '../../components/finance/__fixtures__/books';

// Synthetic: every id, count and time below is invented, in the shapes my_agent_usage and my_agent_outputs return.
const NOW = '2026-12-15T15:00:00Z', me = '00000000-0000-4000-a000-000000000001', shown = '00000000-0000-4000-a000-0000000000a1', hidden = '00000000-0000-4000-a000-0000000000a2';
const none = { photos_read: 0, facts: 0, cars: 0, newest_at: null };
const day = (d: string, reads: number, reads_asked = reads, plan_limit = false) => ({ day: d, reads, reads_asked, calls: 0, plan_limit });
const worked = { reads: 9, reads_asked: 11, calls: 3, attempts: 10, priced: 8, input_tokens: 2108, output_tokens: 114, list_cost_usd: 1.5, plan_limit_days: 1, plan_limit_last_at: '2026-12-15T14:00:00Z',
  by_day: [day('2026-12-14', 8), day('2026-12-15', 1, 3, true)], by_payer: [{ paid_by: 'own_plan', reads: 9, calls: 3, list_cost_usd: 1.5 }],
  by_action: [{ action: 'classifier', reads: 7, calls: 0, failed: 1 }, { action: 'receipt_ocr', reads: 2, calls: 0, failed: 0 }, { action: 'submit_observation', reads: 0, calls: 3, failed: 0 }] };
const steps = (name: string, url: string, prefilled = false) => ({ url, prefilled, steps: [`Add Nuke in ${name}.`, 'Sign in to Nuke.'] });
const claude = { agent: 'claude', name: 'Claude', connected: true, usage: worked, outputs: { photos_read: 9, facts: 3, cars: 1, newest_at: NOW }, connect: steps('Claude', 'https://claude.example/connect?url=nuke', true),
  connections: [{ id: 'sign-in-1', client: 'Claude', returns_to: 'claude.ai', connected_at: '2026-11-25T12:00:00Z', last_seen_at: '2026-12-15T14:55:00Z' }], last_active_at: '2026-12-15T14:55:00Z', plan_usage_url: 'https://claude.example/usage' };
const idle = (agent: string, name: string, over = {}) => ({ agent, name, connected: false, usage: null, outputs: none, connect: steps(name, `https://${agent}.example/settings`), connections: [], last_active_at: null, plan_usage_url: null, ...over });
const usage = (agents: unknown[] = [claude, idle('chatgpt', 'ChatGPT')], days = 30) =>
  ({ from: days === 7 ? '2026-12-09' : days === 90 ? '2026-09-17' : '2026-11-16', to: '2026-12-15', days, as_of: NOW, server_url: 'https://nuke.example/mcp', agents });
const reading = (id: number, image_id: string, over = {}) => ({ id, at: '2026-12-15T13:00:00Z', model: 'claude-synthetic-1', image_id, vehicle_id: null, vehicle: null, said: 'A red truck in a driveway.', answers: { rust_severity: 'surface' }, ...over });
const outputs = (photos: unknown[] = [reading(9, shown), reading(8, hidden)], next_before: number | null = null) =>
  ({ photos, cars: [{ vehicle_id: 'car-1', vehicle: '1966 Ford F-100', facts: 3, newest_at: '2026-12-15T13:00:00Z' }], next_before });

let node: HTMLDivElement, root: Root, client: QueryClient, replies: Record<string, (args: { p_days: number; p_before: number | null }) => { data: unknown; error: unknown }>;
beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true }); vi.useFakeTimers(); vi.setSystemTime(new Date(NOW)); client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: 5 * 60_000 } } }); // the app keeps a read for 5 minutes (ViewerWorkspace)
  fixture.rpc.mockReset(); fixture.photos.mockReset();
  replies = { my_agent_usage: ({ p_days }) => ({ data: usage(undefined, p_days), error: null }), my_agent_outputs: () => ({ data: outputs(), error: null }), disconnect_assistant: () => ({ data: true, error: null }) };
  fixture.rpc.mockImplementation((name: string, args: { p_days: number; p_before: number | null }) => answer(replies[name](args)));
  // Only the rows this viewer may see come back.
  fixture.photos.mockReturnValue({ data: [{ id: shown, image_url: 'https://photos.example/shown.jpg', thumbnail_url: null }], error: null });
  node = document.createElement('div'); document.body.append(node); root = createRoot(node);
});
afterEach(async () => { await act(async () => root.unmount()); node.remove(); vi.useRealTimers(); client.clear(); });
const settle = async () => { for (let i = 0; i < 4; i++) await act(async () => { await vi.advanceTimersByTimeAsync(50); }); };
const render = async (own = true) => { await act(async () => root.render(<QueryClientProvider client={client}><MemoryRouter><UserAgents userId={me} isOwnProfile={own} /></MemoryRouter></QueryClientProvider>)); await settle(); };
const buttons = () => [...node.querySelectorAll('button')];
const named = (b: Element) => b.getAttribute('aria-label') ?? b.textContent;
const click = async (label: string) => { const b = buttons().find(x => named(x)?.startsWith(label)); expect(b, label).toBeDefined(); await act(async () => b!.click()); await settle(); };
const calls = (name: string) => fixture.rpc.mock.calls.filter(([n]) => n === name).map(([, args]) => args);

it('a visitor gets no heading and no request', async () => {
  await render(false);
  expect(node.textContent).toBe('');
  expect(fixture.rpc).not.toHaveBeenCalled();
});

it('lists each agent once with what it made, its days and one way to connect the rest', async () => {
  await render();
  expect([...node.querySelectorAll('.up-agent__open')].map(row => row.textContent)).toEqual(['ClaudePlan limit hit today9 photos read · 3 facts on 1 car5m ago' + [...node.querySelectorAll('.up-squares title')].map(t => t.textContent).join('')]);
  expect(node.querySelectorAll('.up-squares rect[data-level]')).toHaveLength(30);
  expect([...node.querySelectorAll('.up-squares rect[data-level]:not([data-level="0"]) title')].map(t => t.textContent)).toEqual(['Dec 14: 8 photo reads', 'Dec 15: 1 of 3 photo reads finished, plan limit hit']);
  expect(node.querySelectorAll('[data-ring="limit"]')).toHaveLength(1);
  expect(buttons().filter(b => named(b) === 'Connect ChatGPT')).toHaveLength(1);
  expect(node.querySelector('.k-coverage')?.textContent).toContain('1 of 2 agents connected');
  expect(calls('my_agent_outputs')).toEqual([]); // nothing is read for a row nobody opened
});

it('opens a row in place on its usage, who paid, its photos, its cars and its sign-in', async () => {
  await render(); await click('Claude');
  const rows = [...node.querySelectorAll('.up-agent__detail .k-row')].map(r => r.textContent);
  expect(rows).toEqual(['On your plan9 reads · 3 calls', 'Plan limit hit1 day last 1h ago', 'Tokens2,108 in · 114 out', 'At list price$1.50 8 of 10 attempts priced', 'First reads7 · 1 failed', 'Receipt reads2', 'Submit observation3 calls']);
  expect(node.textContent).toContain('9 of 11 photo reads finished, Nov 16 to Dec 15');
  expect(node.textContent).toContain('Nothing was billed.');
  const links = [...node.querySelectorAll('a')].map(a => [a.textContent, a.getAttribute('href')]);
  expect(links).toContainEqual(["What's left on your plan↗", 'https://claude.example/usage']);
  expect(links).toContainEqual(['1966 Ford F-1003 facts · 2h ago', '/vehicle/car-1']);
  expect(node.textContent).toContain('Last seen 5m ago · Connected Nov 25, 2026');
  expect(node.querySelectorAll('.up-squares')).toHaveLength(1); // the row hands its squares to the opened part
  expect(calls('my_agent_usage')).toHaveLength(1); // the opened part starts on the window already read
});

it("shows only the person's own photos that came back by id, with what the agent said", async () => {
  await render(); await click('Claude');
  const [table, asked] = fixture.photos.mock.calls[0];
  expect(table).toBe('vehicle_images');
  expect(asked.slice(1)).toEqual([['in', 'id', [shown, hidden]], ['eq', 'user_id', me], ['not', 'is_sensitive', 'is', true], ['not', 'is_superseded', 'is', true]]);
  const tiles = [...node.querySelectorAll<HTMLButtonElement>('.up-agent__photos > button')];
  expect(tiles.map(named)).toEqual(['A red truck in a driveway, not on a car yet, 2h ago']);
  await act(async () => tiles[0].click());
  expect(node.querySelector('figure')?.textContent).toBe('claude-synthetic-1 · 2h agoA red truck in a driveway.RustSurface rustNot on a car yet');
});

it('follows the cursor past a page with no photo to show', async () => {
  replies.my_agent_outputs = ({ p_before }) => ({ data: p_before ? outputs([reading(4, shown)], null) : outputs([reading(8, hidden)], 8), error: null });
  await render(); await click('Claude');
  expect(calls('my_agent_outputs')).toEqual([{ p_agent: 'claude', p_before: null }, { p_agent: 'claude', p_before: 8 }]);
  expect(node.querySelectorAll('.up-agent__photos > button')).toHaveLength(1);
  expect(node.textContent).not.toContain('More photos');
});

it('offers the older photos when none of the newest can be shown', async () => {
  replies.my_agent_outputs = ({ p_before }) => ({ data: outputs([reading((p_before ?? 100) - 1, hidden)], (p_before ?? 100) - 1), error: null });
  await render(); await click('Claude');
  expect(calls('my_agent_outputs')).toHaveLength(5); // it stops looking by itself
  expect(node.querySelectorAll('.up-agent__photos > button')).toHaveLength(0);
  replies.my_agent_outputs = () => ({ data: outputs([reading(4, shown)], null), error: null });
  await click('More photos');
  expect(node.querySelectorAll('.up-agent__photos > button')).toHaveLength(1);
  expect(buttons().map(named)).toContain('No older photos'); // the pressed button stays, so the focus does
});

it('changes the window and reads the chosen day', async () => {
  await render(); await click('Claude'); await click('7 days');
  expect(calls('my_agent_usage').map(a => a.p_days)).toEqual([30, 7]);
  const squares = node.querySelector('.up-squares')!;
  expect(squares.querySelectorAll('rect[data-level]')).toHaveLength(7);
  await act(async () => { squares.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true })); });
  const picked = () => node.querySelector('.up-agent__reads')?.textContent;
  expect(picked()).toBe('Dec 14: 8 photo reads');
  const press = (key: string) => act(async () => { squares.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true })); });
  const seen = []; for (const key of ['Home', 'ArrowDown', 'ArrowUp', 'End', 'ArrowRight']) { await press(key); seen.push(picked()); }
  expect(seen).toEqual(['Dec 9: no photo reads', 'Dec 9: no photo reads', 'Dec 10: no photo reads', 'Dec 15: 1 of 3 photo reads finished, plan limit hit', 'Dec 15: 1 of 3 photo reads finished, plan limit hit']);
});

it('speaks for the squares on the rows only, and explains orange once', async () => {
  await render();
  const foot = () => [...node.querySelectorAll('.up-agent__note')].at(-1)?.textContent, orange = () => node.textContent!.split('Orange means').length - 1;
  expect(foot()).toBe('Counts are all time; squares are photo reads a day for 30 days. Orange means its plan ran out.');
  await click('Claude'); await click('90 days');
  expect(node.querySelectorAll('.up-squares rect[data-level]')).toHaveLength(90);
  expect(foot()).toBe('Counts are all time.');
  expect(orange()).toBe(1);
});

it('never says an agent was not used when it filed facts or its sign-in was used', async () => {
  const at = '2026-12-04T15:00:00Z', quiet = (agent: string, name: string, over = {}) => idle(agent, name, { connected: true, connections: [{ id: agent, client: name, returns_to: null, connected_at: '2026-11-18T12:00:00Z', last_seen_at: null }], ...over });
  replies.my_agent_usage = ({ p_days }) => ({ data: usage([
    idle('chatgpt', 'ChatGPT', { outputs: { photos_read: 0, facts: 640, cars: 3, newest_at: at }, last_active_at: at, plan_usage_url: 'https://chatgpt.example/usage' }),
    quiet('cursor', 'Cursor', { last_active_at: at, connections: [{ id: 'cursor', client: 'Cursor', returns_to: null, connected_at: '2026-11-18T12:00:00Z', last_seen_at: at }] }),
    quiet('grok', 'Grok'),
  ], p_days), error: null });
  replies.my_agent_outputs = () => ({ data: { photos: [], cars: [], next_before: null }, error: null });
  await render();
  expect([...node.querySelectorAll('.up-agent__open')].map(row => row.textContent)).toEqual([
    'ChatGPT640 facts on 3 cars11d agoNo photo reads recorded in 30 days', 'CursorConnectedNo photo reads recorded in 30 days11d ago', 'GrokConnectedNothing recorded yet']);
  const times = () => node.querySelectorAll('.up-agent')[1].textContent!.split('No photo reads recorded').length - 1;
  await click('Cursor');
  expect(times()).toBe(1); // said on the row, so not again under it
  expect(node.textContent).toContain('Last seen 11d ago');
  await click('90 days');
  expect(node.querySelector('.up-agent__detail')?.textContent).toContain('No photo reads recorded in 90 days');
  await click('Grok');
  expect(node.textContent).toContain('Last seen not recorded · Connected Nov 18, 2026');
  await click('ChatGPT'); // what is left on a plan does not depend on the window
  expect([...node.querySelectorAll('.up-agent__detail a')].map(a => a.getAttribute('href'))).toEqual(['https://chatgpt.example/usage']);
});

it('keeps the plan limit on a day that had calls and no photo reads', async () => {
  replies.my_agent_usage = () => ({ data: usage([{ ...claude, usage: { ...worked, by_day: [day('2026-12-13', 0, 0, true), ...worked.by_day] } }]), error: null });
  await render();
  expect([...node.querySelectorAll('.up-squares title')].map(t => t.textContent)).toContain('Dec 13: no photo reads, plan limit hit');
});

it('opens the rest of a long list and closes it again with the same button', async () => {
  const many = ['a', 'b', 'c', 'd', 'e', 'f'].map(action => ({ action, reads: 0, calls: 1, failed: 0 }));
  replies.my_agent_usage = () => ({ data: usage([{ ...claude, usage: { ...worked, by_action: many } }]), error: null });
  await render(); await click('Claude');
  const shownRows = () => [...node.querySelectorAll('.up-agent__detail .k-row')].filter(r => /1 call$/.test(r.textContent ?? '')).length;
  const button = buttons().find(b => b.textContent === 'All 6 actions')!;
  const seen = [shownRows()]; for (const _ of [1, 2]) { await act(async () => button.click()); seen.push(shownRows()); }
  expect(seen).toEqual([4, 6, 4]); expect(button.isConnected).toBe(true);
});

it('connects by the shortest way a platform allows', async () => {
  replies.my_agent_usage = () => ({ data: usage([idle('claude', 'Claude', { connect: steps('Claude', 'https://claude.example/connect?url=nuke', true) }), idle('chatgpt', 'ChatGPT'), idle('grok', 'Grok', { connect: steps('Grok', 'javascript:alert(1)') })]), error: null });
  await render();
  const direct = node.querySelector('a[aria-label="Connect Claude"]')!;
  expect([direct.getAttribute('href'), direct.getAttribute('rel')]).toEqual(['https://claude.example/connect?url=nuke', 'noopener noreferrer']);
  await click('Connect ChatGPT');
  const panel = () => node.querySelector('.up-agent__panel')!;
  expect(panel().textContent).toContain('https://nuke.example/mcp');
  expect([...panel().querySelectorAll('li')].map(li => li.textContent)).toEqual(['Add Nuke in ChatGPT.', 'Sign in to Nuke.']);
  expect(panel().querySelector('a')?.getAttribute('href')).toBe('https://chatgpt.example/settings');
  await click('Connect Grok');
  expect(panel().querySelector('a')).toBeNull(); // only a web address is ever opened
  expect(node.textContent).toContain('A connected agent files what it finds about your cars, on your own plan.');
});

it('reads again when the person comes back from a platform page', async () => {
  let joined = false;
  replies.my_agent_usage = () => ({ data: usage([joined ? claude : idle('claude', 'Claude', { connect: claude.connect })]), error: null });
  await render();
  const back = async () => { await act(async () => { window.dispatchEvent(new Event('visibilitychange')); }); await settle(); };
  await back(); expect(calls('my_agent_usage')).toHaveLength(1); // nothing was opened, so nothing is read again
  const link = node.querySelector<HTMLAnchorElement>('a[aria-label="Connect Claude"]')!; link.addEventListener('click', e => e.preventDefault());
  await act(async () => link.click());
  joined = true; await back();
  expect(node.querySelector('.up-agent__open')?.textContent).toContain('Claude');
  expect(node.querySelector('a[aria-label="Connect Claude"]')).toBeNull();
});

it('ends a sign-in only after a second press, then reads again', async () => {
  await render(); await click('Claude'); await click('Disconnect Claude');
  expect(node.textContent).toContain('This ends the sign-in last seen 5m ago. What it filed stays.');
  expect(calls('disconnect_assistant')).toEqual([]);
  await click('Disconnect');
  expect(calls('disconnect_assistant')).toEqual([{ p_connection_id: 'sign-in-1' }]);
  expect(calls('my_agent_usage').length).toBeGreaterThan(1);
});

it('says a sign-in ended even when the read after it fails', async () => {
  await render(); await click('Claude'); await click('Disconnect Claude');
  replies.my_agent_usage = () => ({ data: null, error: { code: '57014' } });
  await click('Disconnect');
  expect(node.querySelector('[role="status"]')?.textContent).toBe('That sign-in has ended.');
  expect(node.textContent).not.toContain('Last seen 5m ago'); // the ended sign-in is gone from the page
});

it('sends one request when the button is pressed twice in the same instant', async () => {
  await render(); await click('Claude'); await click('Disconnect Claude');
  const confirm = buttons().find(b => named(b) === 'Disconnect')!;
  await act(async () => { confirm.click(); confirm.click(); }); await settle();
  expect(calls('disconnect_assistant')).toHaveLength(1);
  expect(node.textContent).not.toContain('had already ended');
});

it('keeps two sign-ins of one agent apart: their names, their requests and what is said of each', async () => {
  const second = { id: 'sign-in-2', client: 'Claude', returns_to: 'claude.ai', connected_at: '2026-11-15T12:00:00Z', last_seen_at: '2026-12-03T14:55:00Z' };
  replies.my_agent_usage = () => ({ data: usage([{ ...claude, connections: [...claude.connections, second] }]), error: null });
  await render(); await click('Claude');
  expect(buttons().map(named).filter(n => n?.startsWith('Disconnect'))).toEqual(['Disconnect Claude, last seen 5m ago', 'Disconnect Claude, last seen 12d ago']);
  let fail!: (reply: unknown) => void; fixture.rpc.mockImplementationOnce(() => new Promise(done => { fail = done; }));
  await click('Disconnect Claude, last seen 5m ago'); await click('Disconnect');
  await click('Disconnect Claude, last seen 12d ago'); // pressed while the first is still on its way
  await act(async () => fail({ data: null, error: { code: '57014' } })); await settle();
  const said = [...node.querySelectorAll('.up-agent__signin')].map(s => s.textContent);
  expect(said[0]).toContain('It is still connected: the request failed.');
  expect(said[1]).toContain('This ends the sign-in last seen 12d ago.'); expect(said[1]).not.toContain('the request failed');
});

it("hands the keyboard's focus to the question, and back when the sign-in is kept", async () => {
  await render(); await click('Claude'); await click('Disconnect Claude');
  expect(document.activeElement?.textContent).toBe('Keep it');
  await click('Keep it');
  expect(named(document.activeElement!)).toBe('Disconnect Claude, last seen 5m ago');
  replies.my_agent_usage = () => ({ data: usage([{ ...claude, connected: false, connections: [] }]), error: null });
  await click('Disconnect Claude'); await act(async () => { const b = buttons().find(x => named(x) === 'Disconnect')!; b.focus(); b.click(); }); await settle();
  expect(document.activeElement?.textContent).toBe('That sign-in has ended.');
});

it('says a sign-in is still there when ending it failed, and that it had gone when it had', async () => {
  replies.disconnect_assistant = () => ({ data: null, error: { code: '57014' } });
  await render(); await click('Claude'); await click('Disconnect Claude'); await click('Disconnect');
  expect(node.textContent).toContain('It is still connected: the request failed.');
  replies.disconnect_assistant = () => ({ data: false, error: null });
  await click('Try again');
  expect(node.textContent).toContain('That sign-in had already ended.');
});

it('a failed read says so and offers a retry, never an empty list of agents', async () => {
  replies.my_agent_usage = () => ({ data: null, error: { code: '57014' } });
  await render();
  expect(node.textContent).toContain('Your agents could not load.');
  expect(node.textContent).not.toContain('Connect');
  replies.my_agent_usage = () => ({ data: usage(), error: null });
  await click('Try again');
  expect(node.textContent).toContain('9 photos read');
});
