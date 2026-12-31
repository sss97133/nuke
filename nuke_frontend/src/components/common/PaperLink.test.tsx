// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const store = vi.hoisted(() => ({ sign: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { storage: { from: () => ({ createSignedUrl: store.sign }) } } }));
import { PaperLink } from './PaperLink';

const own = 'https://store.example/storage/v1/object/authenticated/user-documents/u/papers/1/invoice.jpg';
let host: HTMLDivElement, root: Root, tab: { opener: unknown; location: { replace: ReturnType<typeof vi.fn> }; close: ReturnType<typeof vi.fn> };
const show = async (url: string) => { await act(async () => root.render(<PaperLink url={url} className="as-before">Open file</PaperLink>)); return host.querySelector('a')!; };
const click = async (link: HTMLAnchorElement) => { const event = new MouseEvent('click', { bubbles: true, cancelable: true }); await act(async () => { link.dispatchEvent(event); }); return event; };
beforeEach(() => {
  (globalThis as unknown as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
  tab = { opener: 'us', location: { replace: vi.fn() }, close: vi.fn() };
  vi.spyOn(window, 'open').mockImplementation(() => tab as unknown as Window);
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); store.sign.mockReset(); vi.restoreAllMocks(); });

it('signs a private paper for this viewer at the click, not before', async () => {
  store.sign.mockResolvedValue({ data: { signedUrl: 'https://signed.invalid/1' }, error: null });
  const link = await show(own);
  expect([link.className, link.target, link.rel]).toEqual(['as-before', '_blank', 'noopener noreferrer']);
  expect(store.sign).not.toHaveBeenCalled();
  expect((await click(link)).defaultPrevented).toBe(true);
  expect(tab.location.replace).toHaveBeenCalledWith('https://signed.invalid/1');
  expect(host.textContent).toBe('Open file');
});
it('says so when the store refuses, and forgets it at the next try', async () => {
  store.sign.mockResolvedValueOnce({ data: null, error: { message: 'not allowed' } });
  const link = await show(own);
  await click(link);
  expect(tab.close).toHaveBeenCalled();
  expect(host.querySelector('[role="status"]')?.textContent).toBe(' Not available to this viewer');
  store.sign.mockResolvedValueOnce({ data: { signedUrl: 'https://signed.invalid/2' }, error: null });
  await click(link);
  expect(host.querySelector('[role="status"]')).toBeNull();
});
it('leaves every other address a plain link', async () => {
  for (const url of ['https://shop.example/invoice/7', 'https://store.example/storage/v1/object/public/open-files/a.jpg']) {
    const link = await show(url);
    expect(link.href).toBe(url);
    link.addEventListener('click', event => event.preventDefault(), { once: true });
    await click(link);
  }
  expect(window.open).not.toHaveBeenCalled();
  expect(store.sign).not.toHaveBeenCalled();
});
