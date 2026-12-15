// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { Link, MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import Discover from './Discover';
import type { LiveAuction } from './useMarketPulse';
import { clip } from './findNotebook';
import { readLot } from './homeFinds';

const viewer = vi.hoisted(() => ({ id: '' }));
const api = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: api }));
vi.mock('../../hooks/useAuth', () => ({ useAuth: () => ({ user: viewer.id ? viewer : null, loading: false }) }));

const now = Date.now();
const at = new Date(now - 3600_000).toISOString();
const lot = (n: number): LiveAuction => ({
  id: '00000000-0000-4000-8000-00000000000' + n, year: 1975, make: 'FORD', model: 'F-100',
  currentBid: 12000, endsAt: now + 3600000, updatedAt: now, listedAt: now - 3600000,
  imageUrl: 'https://bringatrailer.com/wp-content/uploads/truck-' + n + '.jpg', noReserve: false,
  listingUrl: 'https://bringatrailer.com/listing/1975-ford-f-100-' + n, title: '35-Years-Family-Owned 1975 Ford F-100',
  house: 'bringatrailer', currency: 'USD', band: null,
});
const visitor = (id = '') => 'nuke:finds:1:' + (id || 'guest');
const notebook = (id = '') => 'nuke:discovery-notes:1:' + visitor(id);
const quote = 'The family acquired it in 1991.';
let client: QueryClient;
let root: ReturnType<typeof createRoot>;
let host: HTMLDivElement;
const draw = (path = '/') => act(() => root.render(
  <MemoryRouter initialEntries={[path]}>
    <QueryClientProvider client={client}>
      <Link to="/?tab=notebook">Notebook</Link>
      <Discover />
    </QueryClientProvider>
  </MemoryRouter>));
const click = (selector: string) => act(() => host.querySelector<HTMLElement>(selector)!.click());

function prime(id = '', auctions = [lot(1), lot(2)]) {
  const key = ['discover', visitor(id)];
  client.setQueryData([...key, 'board'], { syncedAt: now, auctions });
  client.setQueryData([...key, 'classifieds'], []);
  client.setQueryData([...key, 'text', false, [lot(1).id]], [
    { id: 'one', vehicle_id: lot(1).id, source_url: lot(1).listingUrl, observed_at: at, content_text: quote }]);
  client.setQueryData([...key, 'text', false, [lot(2).id]], []);
}

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} });
  vi.stubGlobal('scrollTo', vi.fn());
  Object.assign(HTMLDialogElement.prototype, {
    showModal(this: HTMLDialogElement) { this.setAttribute('open', ''); },
    close(this: HTMLDialogElement) { this.removeAttribute('open'); },
  });
  for (const key of ['localStorage', 'sessionStorage']) {
    const values = new Map<string, string>();
    vi.stubGlobal(key, {
      get length() { return values.size; },
      getItem: (id: string) => values.get(id) ?? null,
      setItem: (id: string, value: string) => { values.set(id, value); },
    });
  }
  viewer.id = '';
  host = document.createElement('div');
  document.body.appendChild(host);
  client = new QueryClient();
  root = createRoot(host);
  prime();
});

afterEach(async () => {
  await act(() => root.unmount());
  client.clear();
  host.remove();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

it('delivers a sourced story without intent, then permits a deliberate open, save, second find and return', async () => {
  await draw();
  expect(host.querySelector('h1')?.textContent).toBe('35 years in one family.');
  expect(host.textContent).toContain(quote);
  expect(localStorage.length).toBe(0);
  expect(sessionStorage.length).toBe(0);
  await click('.df-feature .df-primary');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain(quote);
  expect(host.querySelector('dialog a.df-primary')?.getAttribute('href')).toBe(lot(1).listingUrl);
  await click('dialog .df-save');
  expect(JSON.parse(localStorage.getItem(notebook())!)[0].url).toBe(lot(1).listingUrl);
  await click('dialog .df-related button');
  expect(host.querySelector('dialog a.df-primary')?.getAttribute('href')).toBe(lot(2).listingUrl);
  expect(host.textContent?.match(/acquired it/g)).toHaveLength(1);
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelector('.df-feature .df-save')?.getAttribute('aria-pressed')).toBe('true');
  await click('a[href="/?tab=notebook"]');
  expect(host.querySelectorAll('.df-page')).toHaveLength(1);
  expect(host.querySelectorAll('.df-recent a')).toHaveLength(2);
  await click('.df-recent button');
  expect(host.querySelectorAll('.df-recent a')).toHaveLength(0);
  expect(api.rpc).not.toHaveBeenCalled();
  expect(api.from).not.toHaveBeenCalled();
});

it('copies a dated citation without adding private notes or an undated bid and offers manual copy when unavailable', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'Private research.');
  localStorage.setItem(notebook(), JSON.stringify([saved]));
  const writeText = vi.fn().mockResolvedValueOnce(undefined).mockRejectedValueOnce(new Error('Denied'));
  vi.stubGlobal('navigator', { clipboard: { writeText } });
  await draw();
  await click('.df-feature .df-primary');
  await click('.df-research button');
  const text = writeText.mock.calls[0][0];
  for (const fragment of [quote, at, 'Observed', lot(1).listingUrl, '/vehicle/' + lot(1).id]) expect(text).toContain(fragment);
  expect(text).not.toMatch(/Private research|12,000|12000/);
  expect(host.querySelector('.df-research button')?.textContent).toContain('Copied');
  await click('.df-research button');
  expect(host.querySelector<HTMLTextAreaElement>('[aria-label="Listing citation"]')?.value).toBe(text);
});

it('a saved item outside the pool retains its source, never its past bid or deadline as current', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'Check the paperwork.');
  localStorage.setItem(notebook(), JSON.stringify([saved]));
  prime('', []);
  await draw('/?tab=notebook&find=' + saved.key);
  expect(host.textContent).toContain('Check the paperwork.');
  const dialog = host.querySelector('dialog')!;
  expect(dialog.textContent).toContain('availability is unknown');
  expect(dialog.textContent).not.toMatch(/bid|Ends in/i);
  expect(dialog.querySelector('a[target="_blank"]')?.getAttribute('href')).toBe(saved.url);
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelector('.df-page a')?.getAttribute('href')).toBe('/vehicle/' + lot(1).id);
});

it('keeps an open note editable if the lot leaves the board while writing', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'Check the paperwork.');
  localStorage.setItem(notebook(), JSON.stringify([saved]));
  await draw();
  await click('.df-feature .df-primary');
  const editor = host.querySelector('dialog #find-note');
  expect(editor).toBeTruthy();
  await act(async () => {
    client.setQueryData(['discover', visitor(), 'board'], { syncedAt: now, auctions: [] });
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  expect(host.querySelector('dialog #find-note')).toBe(editor);
  expect(host.querySelector('dialog')?.textContent).toContain('availability is unknown');
  expect(host.querySelector('dialog')?.textContent).not.toMatch(/bid|Ends in/i);
});

it('separates guest and signed-in notebooks and reports denied storage without claiming success', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'A private draft.');
  localStorage.setItem(notebook(), JSON.stringify([saved]));
  await draw('/?tab=notebook');
  expect(host.textContent).toContain('A private draft.');
  viewer.id = 'other';
  prime('other');
  await draw();
  expect(host.textContent).not.toContain('A private draft.');
  await click('.df-empty a');
  vi.spyOn(localStorage, 'setItem').mockImplementation(() => { throw new Error('Storage disabled'); });
  await click('.df-feature .df-save');
  expect(host.querySelector('[role="alert"]')?.textContent).toContain('Couldn’t save');
  expect(host.querySelector('.df-feature .df-save')?.getAttribute('aria-pressed')).toBe('false');
});
