// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { Link, MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import Discover from './Discover';
import type { LiveAuction } from './useMarketPulse';
import { clip, pagesFrom, readingList, type Page } from './findNotebook';
import { readLot } from './homeFinds';
import { usePhotoSwipe } from './useDiscovery';
import edition from 'virtual:discovery-archive';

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
      <Link to="/" className="back-home">Discover</Link>
    </QueryClientProvider>
  </MemoryRouter>));
const click = (selector: string) => act(() => host.querySelector<HTMLElement>(selector)!.click());
const history = (id = '') => JSON.parse(sessionStorage.getItem(visitor(id)) ?? 'null');
const reminder = () => host.querySelector<HTMLAnchorElement>('.df-reminder a');

function prime(id = '', auctions = [lot(1), lot(2)]) {
  const key = ['discover', visitor(id)];
  client.setQueryData([...key, 'board'], { syncedAt: now, auctions });
  client.setQueryData([...key, 'classifieds'], []);
  client.setQueryData(['market-row-specs', lot(1).id], [{ field: 'description', source_descriptions: [{
    status: 'preserved', source_completeness: 'unknown', source_event_time_status: 'unknown', reader_truncated: false,
    source_observation_id: lot(5).id, source_url: lot(1).listingUrl, recorded_observed_at: at, ingested_at: at,
    source_captured_at: null, extraction_method: 'html_description_capture', confidence: 1,
    text: quote + ' The truck is finished in blue and has an automatic transmission with an optional radio in the dashboard.',
  }] }]);
  client.setQueryData(['market-row-specs', lot(2).id], []);
}

beforeEach(() => {
  api.rpc.mockReset();
  api.from.mockReset();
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
  vi.useRealTimers();
  await act(() => root.unmount());
  client.clear();
  host.remove();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

it('lets a visitor explore first and only advances to a note after an intentional source check', async () => {
  prime('', [lot(1), { ...lot(2), title: '1975 Ford F-100 Project' }]);
  await draw();
  await click('[aria-label="Next story"]');
  await click('[aria-label="Previous story"]');
  expect(history()).toBeNull();
  expect(reminder()).toBeNull();
  await click('.df-feature-photo');
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).toContain('Check the ownership dates');
  const first = reminder()?.href;
  await click('.df-reminder a');
  expect(host.querySelector('dialog .df-proof')?.textContent).toContain(quote);
  expect(host.querySelector('dialog .df-evidence[open]')).not.toBeNull();
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).toContain('What could confirm the dates?');
  expect(reminder()?.href).toBe(first);
  await click('.df-reminder a');
  expect(document.activeElement).toBe(host.querySelector('dialog h2'));
  expect(host.querySelector<HTMLTextAreaElement>('#find-note')!.value).toBe('');
  await click('.df-question button');
  const writing = host.querySelector<HTMLTextAreaElement>('#find-note')!.value;
  expect(writing).not.toBe('');
  expect(localStorage.getItem(notebook())).toBeNull();
  await click('.df-note-controls button');
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).toContain('Build a field note');
  expect(sessionStorage.getItem(visitor())).not.toContain(writing);
  expect(sessionStorage.getItem(visitor())).not.toContain(quote);
  await click('.df-reminder a');
  await vi.waitFor(() => expect(host.querySelectorAll('.df-field input[type=checkbox]:checked')).toHaveLength(1));
  expect(pagesFrom(localStorage.getItem(notebook()))).toHaveLength(1);
  const saved = localStorage.getItem(notebook());
  expect(host.querySelector<HTMLButtonElement>('.df-field-controls .df-primary')?.disabled).toBe(true);
  await click('.df-field-heading button');
  expect(host.querySelector('.df-cited .df-copy')?.textContent).toBe(lot(1).title);
  expect(host.querySelector('.df-cited a')?.textContent).toBe('Original listing');
  expect(host.querySelector('.df-cited')?.textContent).toContain('Observation');
  expect(host.querySelector('.df-cited')?.textContent).not.toContain(writing);
  await click('.df-cited button');
  expect(host.querySelector('.df-private-reading')?.textContent).toContain(writing);
  await click('[aria-label="Edit field note"]');
  expect(host.querySelector<HTMLInputElement>('.df-field-text input')?.value).toBe('');
  expect(host.querySelector<HTMLTextAreaElement>('.df-field-text textarea')?.value).toBe('');
  expect(host.querySelectorAll('.df-field input:checked')).toHaveLength(1);
  expect(localStorage.getItem(notebook())).toBe(saved);
  expect(sessionStorage.getItem(visitor())).not.toContain(writing);
});

it('keeps one exact comparison through inspecting a member, skimming a third car and returning home', async () => {
  const { rows } = primeProjects();
  await draw('/?tab=projects&seller=only');
  expect(history()).toBeNull();
  await click('.df-project-grid article:nth-child(2) .df-compare');
  await click('.df-project-grid article:nth-child(1) .df-compare');
  const sources = () => Array.from(host.querySelectorAll<HTMLAnchorElement>('.df-pair .df-side-row a'), a => a.href);
  expect(sources()).toEqual([rows[1].url, rows[0].url]);
  const step = history().progress;
  expect(step.step).toMatchObject({ kind: 'compare', filters: 'seller=only' });
  await click('.df-pair-cars .df-save');
  expect(pagesFrom(localStorage.getItem(notebook()))).toHaveLength(1);
  expect(history().progress).toEqual(step);
  expect(JSON.stringify(step)).not.toMatch(/https:|price|observation|facts/);
  await click('dialog .df-read');
  await click('dialog .df-evidence summary');
  await click('dialog [aria-label="Close"]');
  await click('dialog [aria-label="Close"]');
  await click('.back-home');
  await click('.df-feature-photo');
  await click('dialog [aria-label="Close"]');
  expect(history().progress).toEqual(step);
  expect(reminder()?.href).toContain('seller=only&pair=');
  await click('.df-reminder a');
  expect(sources()).toEqual([rows[1].url, rows[0].url]);
  await click('dialog [aria-label="Close"]');
  await click('.df-calls button:nth-child(2)');
  await click('.back-home');
  expect(reminder()?.href).toMatch(/\?tab=projects&view=donor&seller=only$/);
  expect(reminder()?.textContent).toContain('Donors · Seller says parts only');
});

it('separates dismiss, clear and pause across viewers and keeps explicit saves independent', async () => {
  await draw();
  await click('.df-feature-photo');
  await click('dialog [aria-label="Close"]');
  viewer.id = 'signed-in';
  prime(viewer.id);
  await draw();
  expect(reminder()).toBeNull();
  viewer.id = '';
  await draw();
  expect(reminder()).not.toBeNull();
  await click('[aria-label="Dismiss reminder"]');
  expect(reminder()).toBeNull();
  expect(history().looks).toHaveLength(1);
  await click('.df-footer a[href="/?tab=notebook"]');
  await click('.df-recent .df-heading button');
  expect(history().looks).toEqual([]);
  await click('.df-recent > button');
  expect(history().paused).toBe(true);
  await click('.back-home');
  await click('.df-feature-photo');
  await click('dialog .df-evidence summary');
  await click('dialog .df-save');
  await click('dialog [aria-label="Close"]');
  expect(pagesFrom(localStorage.getItem(notebook()))).toHaveLength(1);
  expect(history()).toEqual({ privateEbay: false, paused: true, looks: [] });
  expect(reminder()).toBeNull();
  await click('.df-footer a[href="/?tab=notebook"]');
  await click('.df-recent > button');
  expect(history().paused).toBe(false);
  await click('.back-home');
  await click('.df-feature-photo');
  await click('dialog [aria-label="Close"]');
  expect(reminder()).not.toBeNull();
  expect(history(viewer.id).looks).toHaveLength(1);
  expect(history('signed-in')).toBeNull();
});

it('retires the saved reminder when its page disappears and allows another question', async () => {
  await draw();
  await click('.df-stage .df-save');
  expect(reminder()?.textContent).toContain('What caught your eye?');
  await click('.df-stage .df-save');
  expect(reminder()).toBeNull();
  await click('.df-feature-photo');
  await click('dialog [aria-label="Close"]');
  expect(history().progress.step.kind).toBe('read');
  await click('.df-stage .df-save');
  expect(history().progress.step.kind).toBe('saved');
  await act(() => {
    localStorage.setItem(notebook(), '[]');
    window.dispatchEvent(new StorageEvent('storage', { key: notebook(), newValue: '[]' }));
  });
  expect(history().progress).toBeUndefined();
});

it('can return to a specific archived auction and bid without recording automatic ticks or restarting', async () => {
  vi.useFakeTimers();
  const { lot, earlier } = edition.stories[0];
  const episode = earlier ?? lot;
  await draw('/?tab=archive');
  expect(history()).toBeNull();
  await click(earlier ? '.df-lot-row button' : '[aria-label="Play bids"]');
  const started = history().progress;
  await act(() => vi.advanceTimersByTimeAsync(800));
  expect(history().progress).toEqual(started);
  if (host.querySelector('[aria-label="Pause"]')) await click('[aria-label="Pause"]');
  await click('[aria-label="Previous bid"]');
  const step = history().progress.step;
  expect(step).toMatchObject({ kind: 'replay', story: lot.id, lot: episode.id });
  await click('.back-home');
  expect(reminder()?.textContent).toContain('Resume at bid ' + (step.bid + 1));
  await click('.df-reminder a');
  expect(host.querySelector('.df-playback a')?.getAttribute('href')).toContain('lot=' + episode.id);
  await act(() => vi.advanceTimersByTimeAsync(1200));
  expect(host.querySelector<HTMLInputElement>('.df-playback input[type=range]')!.value).toBe(String(step.bid));
  expect(host.querySelector('[aria-label="Play bids"]')).not.toBeNull();
});

it('waits for the visible story and prepares only the next responsive photo without an open', async () => {
  vi.useFakeTimers();
  const warm = vi.fn();
  vi.stubGlobal('Image', class {
    set src(url: string) { warm(url, { ...this }); }
  });
  prime('', [lot(1), { ...lot(2), title: '1975 Ford F-100 Project' }, { ...lot(3), title: 'One-Owner 1975 Ford F-100' }]);
  await draw();
  const image = () => host.querySelector<HTMLImageElement>('.df-feature-photo img')!;
  vi.spyOn(image(), 'getBoundingClientRect').mockReturnValue(new DOMRect(14, 60, 350, 240));
  await act(() => vi.advanceTimersByTimeAsync(1000));
  expect(warm).not.toHaveBeenCalled();
  await act(() => { image().dispatchEvent(new Event('load')); });
  expect(warm).not.toHaveBeenCalled();
  await act(() => vi.advanceTimersByTimeAsync(1000));
  expect(warm).toHaveBeenCalledOnce();
  expect(host.querySelectorAll('.df-stage img')).toHaveLength(1);
  expect(history()).toBeNull();
  expect(reminder()).toBeNull();
  await click('[aria-label="Next story"]');
  expect(warm).toHaveBeenCalledWith(image().src, expect.objectContaining({
    sizes: image().sizes, srcset: image().srcset, referrerPolicy: 'no-referrer', fetchPriority: 'low',
  }));
  expect(image().src).toContain('truck-2');
  expect(history()).toBeNull();
});

it.each(['save data', 'reduced data', '2g', '3g', 'offscreen', 'hidden', 'reading', 'moved on', 'other host'])(
  'skips an unneeded next story download when %s', async reason => {
    vi.useFakeTimers();
    const warm = vi.fn();
    vi.stubGlobal('Image', class { set src(url: string) { warm(url); } });
    const connection = { saveData: reason === 'save data', effectiveType: reason === '2g' || reason === '3g' ? reason : '4g' };
    vi.stubGlobal('navigator', Object.create(navigator, { connection: { value: connection } }));
    if (reason === 'reduced data') vi.stubGlobal('matchMedia', (q: string) => ({ matches: q.includes('reduced-data') }));
    const next = { ...lot(2), title: '1975 Ford F-100 Project' };
    if (reason === 'other host') next.imageUrl = 'https://test.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + next.id + '/images/car.jpg';
    prime('', [lot(1), next]);
    await draw();
    expect(host.querySelector('[aria-label="Next story"]')).not.toBeNull();
    const photo = host.querySelector<HTMLImageElement>('.df-feature-photo img')!;
    vi.spyOn(photo, 'getBoundingClientRect').mockReturnValue(new DOMRect(14, reason === 'offscreen' ? -650 : 60, 350, 240));
    await act(() => { photo.dispatchEvent(new Event('load')); });
    if (reason === 'hidden') vi.spyOn(document, 'hidden', 'get').mockReturnValue(true);
    if (reason === 'reading') await click('.df-feature-photo');
    if (reason === 'moved on') await click('[aria-label="Next story"]');
    await act(() => vi.advanceTimersByTimeAsync(1000));
    expect(warm).not.toHaveBeenCalled();
  });

it('keeps photo gestures, paging and saving independent as the featured car changes', async () => {
  viewer.id = 'photo-control-paging';
  prime(viewer.id, [lot(1), { ...lot(2), title: '1975 Ford F-100 Project' }]);
  await draw();
  const cover = host.querySelector('.df-stage .df-feature-photo')!;
  const save = host.querySelector<HTMLButtonElement>('.df-stage .df-save')!;
  const first = cover.querySelector('img')!;
  expect(first.getAttribute('src')).toContain('truck-1');
  expect(cover.querySelector('button')).toBeNull();
  expect(host.querySelectorAll('.df-stage .df-lens[aria-hidden="true"]')).toHaveLength(2);
  expect(host.querySelectorAll('.df-stage img')).toHaveLength(1);
  expect(host.querySelector('.df-stage .df-controls [aria-live]')?.textContent).toBe('1 / 2');
  await click('[aria-label="Next story"]');
  expect(cover.querySelector('img')?.getAttribute('src')).toContain('truck-2');
  expect(first.isConnected).toBe(false);
  await click('.df-stage .df-save');
  expect(save.getAttribute('aria-pressed')).toBe('true');
  expect(pagesFrom(localStorage.getItem(notebook(viewer.id)))[0].url).toBe(lot(2).listingUrl);
  await click('[aria-label="Previous story"]');
  expect(save.getAttribute('aria-pressed')).toBe('false');
  expect(host.querySelector('dialog')).toBeNull();
  await click('.df-feature-photo');
  expect(host.querySelector('dialog a.df-primary')?.getAttribute('href')).toBe(lot(1).listingUrl);
});

it('sets photo request options before a URL can start a download on return', async () => {
  const assign = HTMLImageElement.prototype.setAttribute;
  const starts: string[][] = [];
  vi.spyOn(HTMLImageElement.prototype, 'setAttribute').mockImplementation(function (this: HTMLImageElement, name, value) {
    if (/^src(set)?$/i.test(name) && this.classList.contains('df-photo')) {
      starts.push([name.toLowerCase(), this.getAttribute('loading') ?? '', this.getAttribute('referrerpolicy') ?? '',
        this.getAttribute('fetchpriority') ?? '', this.hasAttribute('sizes') ? 'sized' : '']);
    }
    assign.call(this, name, value);
  });
  await draw();
  expect(starts).toContainEqual(['src', 'lazy', 'no-referrer', '', '']);
  expect(starts).toContainEqual(['srcset', 'eager', 'no-referrer', 'high', 'sized']);
  expect(starts.every(([, loading, policy]) => loading && policy === 'no-referrer')).toBe(true);
});

it('keeps offscreen row text available and starts its photos only once the row approaches', async () => {
  const notify = new Map<Element, (visible: boolean) => void>();
  vi.stubGlobal('IntersectionObserver', class {
    observe: (target: Element) => void;
    constructor(callback: (entries: { isIntersecting: boolean }[]) => void) {
      this.observe = target => { notify.set(target, visible => callback([{ isIntersecting: visible }])); };
    }
    disconnect() {}
  });
  await draw();
  const row = host.querySelector('.df-shelf .df-rail')!;
  expect(host.querySelector('.df-feature img.df-photo')).not.toBeNull();
  expect(row.querySelector('.df-read')?.textContent).toContain('F-100');
  expect(row.querySelector('img.df-photo')).toBeNull();
  await act(() => notify.get(row)!(false));
  expect(row.querySelector('img.df-photo')).toBeNull();
  await act(() => notify.get(row)!(true));
  expect(row.querySelector('img.df-photo')?.getAttribute('src')).toContain('truck-2.jpg');
});

it('offers the local notebook during a slow first read, even before a response', async () => {
  vi.useFakeTimers();
  client.clear();
  api.rpc.mockImplementation(() => ({ abortSignal: () => new Promise(() => {}) }));
  await draw();
  expect(host.querySelector('.df-placeholder')).not.toBeNull();
  await click('.df-topics button:nth-child(3)');
  await act(() => vi.advanceTimersByTimeAsync(3100));
  expect(host.querySelector('.df-start a')?.getAttribute('href')).toBe('/mcp-advisor');
  expect(host.textContent).toContain('taking longer');
  expect(host.querySelector('.df-archive-preview')?.textContent).toContain(edition.stories[0].lot.title);
  await click('.df-empty a');
  expect(host.querySelector('.df-notebook h1')?.textContent).toBe('Notebook');
  expect(host.textContent).toContain('Add a lead');
  expect(api.rpc).toHaveBeenCalledTimes(2);
});

it('reserves the first row for late classifieds without replacing the parts cars below it', async () => {
  vi.useFakeTimers();
  client.removeQueries({ queryKey: ['discover', visitor(), 'classifieds'] });
  api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
  await draw();
  const preview = host.querySelector('.df-project-preview');
  expect(preview).not.toBeNull();
  expect(preview?.parentElement?.previousElementSibling?.classList.contains('df-loading')).toBe(true);
  await act(async () => { primeAd(null); await vi.advanceTimersByTimeAsync(35); });
  expect(host.querySelector('.df-project-preview')).toBe(preview);
  expect(preview?.parentElement?.previousElementSibling?.getAttribute('aria-label')).toBe('From the classifieds');
  expect(host.querySelectorAll('.df-shelf .df-card')).toHaveLength(2);
  expect(host.querySelectorAll('.df-archive-preview')).toHaveLength(1);
  expect(host.querySelector('.df-archive-preview img.df-photo')).toBeNull();
});

it('offers a saved search before a slow first paint and keeps the link when the live board arrives', async () => {
  vi.useFakeTimers();
  client.clear();
  api.rpc.mockImplementation(() => ({ abortSignal: () => new Promise(() => {}) }));
  sessionStorage.setItem(visitor(), JSON.stringify({ looks: [], privateEbay: false,
    progress: { at: now - 1000, step: { kind: 'browse', filters: 'view=donor&seller=only' } } }));
  await draw();
  const link = reminder();
  expect(host.querySelector('.df-placeholder')).not.toBeNull();
  expect(link?.getAttribute('href')).toBe('/?tab=projects&view=donor&seller=only');
  await act(() => vi.advanceTimersByTimeAsync(2100));
  expect(host.querySelector('.df-archive-preview')).not.toBeNull();
  expect(reminder()).toBe(link);
  await act(async () => { prime(); await vi.advanceTimersByTimeAsync(40); });
  expect(host.querySelector('.df-feature')).not.toBeNull();
  expect(host.querySelectorAll('.df-reminder')).toHaveLength(1);
  expect(reminder()).toBe(link);
});

it('does not turn a missing listing into a completed source check', async () => {
  const absent = readLot(lot(6), now, now)!;
  const { key, year, make, model } = absent;
  const progress = { at: now - 5000, step: { kind: 'read', car: { key, year, make, model } } };
  sessionStorage.setItem(visitor(), JSON.stringify({ privateEbay: false, looks: [], progress }));
  await draw();
  await click('.df-reminder a');
  expect(host.querySelector('dialog a[href="/vehicle/' + absent.id + '"]')).not.toBeNull();
  expect(history().progress).toEqual(progress);
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).not.toContain('Research note');
});

it('retains the archive under the reader’s finger if current listings arrive late', async ({ onTestFinished }) => {
  const opening = edition.stories[0];
  const earlier = opening.earlier!;
  // A valid future capture can withdraw this image. Continue exercising
  // image load failure with a test fixture even if the capture has none.
  const photo = earlier.photo ?? { id: earlier.id, checkedAt: edition.readAt,
    url: 'https://bringatrailer.com/wp-content/uploads/2022/03/test.jpg' };
  edition.stories[0] = { ...opening, earlier: { ...earlier, photo } };
  onTestFinished(() => { edition.stories[0] = opening; });
  vi.useFakeTimers();
  client.clear();
  api.rpc.mockImplementation(() => ({ abortSignal: () => new Promise(() => {}) }));
  await draw();
  await act(() => vi.advanceTimersByTimeAsync(2100));
  const origin = host.querySelector('.df-archive-preview')!;
  expect(origin).not.toBeNull();
  const image = origin.querySelector<HTMLImageElement>('img.df-photo')!;
  expect(origin.textContent).toContain('Same car, two auctions');
  expect(origin.querySelector('figcaption')?.textContent).toContain('Bring a Trailer · Mar 31, 2022 listing');
  expect(image?.getAttribute('src')).toBe(photo.url + '?w=600');
  expect(image?.dataset.imageId).toBe(photo.id);
  expect(image?.getAttribute('referrerpolicy')).toBe('no-referrer');
  expect(origin.textContent).toContain('Mar 31, 2022');
  expect(origin.textContent).toContain('Jun 30, 2022');
  expect(origin.textContent).toContain('$26,750');
  expect(origin.textContent).toContain('$26,000');
  expect(origin.querySelector('svg.df-bid-bars')).toBeNull();
  await act(async () => { image.dispatchEvent(new Event('error')); });
  expect(origin.querySelector('img.df-photo')).toBeNull();
  expect(origin.textContent).toContain('13 bids');
  expect(origin.textContent).toContain('36 bids');
  expect(origin.getAttribute('href')).toBe('/?tab=archive&lot=' + edition.stories[0].lot.id);
  expect(api.rpc).toHaveBeenCalledTimes(2);
  await act(async () => { prime(); await vi.advanceTimersByTimeAsync(35); });
  expect(host.querySelectorAll('.df-archive-preview')).toHaveLength(1);
  expect(host.querySelector('.df-archive-preview')).toBe(origin);
  expect(host.querySelector('.df-feature')).not.toBeNull();
  expect(host.textContent).toContain('Latest listings');
});
it('can still open the bid comparison after both photos are withdrawn', async ({ onTestFinished }) => {
  const opening = edition.stories[0];
  edition.stories[0] = {
    ...opening, earlier: { ...opening.earlier!, photo: undefined }, lot: { ...opening.lot, photo: undefined },
  };
  onTestFinished(() => { edition.stories[0] = opening; });
  vi.useFakeTimers();
  client.clear();
  api.rpc.mockImplementation(() => ({ abortSignal: () => new Promise(() => {}) }));
  await draw();
  await act(() => vi.advanceTimersByTimeAsync(2100));
  const link = host.querySelector('.df-archive-preview')!;
  expect(link.querySelector('img.df-photo')).toBeNull();
  expect(link.querySelectorAll('svg.df-bid-bars')).toHaveLength(2);
  expect(link.getAttribute('href')).toBe('/?tab=archive&lot=' + opening.lot.id);
});
it('can explore a retained auction without either live read and preserve its sources on a guest page', async () => {
  vi.useFakeTimers();
  client.clear();
  const { earlier, lot: latest } = edition.stories[0];
  await draw('/?tab=archive');
  expect(api.rpc).not.toHaveBeenCalled();
  expect(host.querySelector('.df-study-text h2')?.textContent).toBe(latest.title);
  expect(host.querySelectorAll('.df-bid-bars rect')).toHaveLength(latest.bids.length);
  const log = () => host.querySelector('.df-playback a')?.getAttribute('href');
  expect(log()).toBe('/stacks/order-book/' + latest.vehicleId + '?lot=' + latest.id + '&layer=log');
  if (earlier) {
    const copy = host.querySelector('.df-study-text p')!;
    expect(copy.querySelector('a')?.href).toBe(latest.sourceUrl);
    for (const auction of [earlier, latest]) {
      expect(copy.textContent).toContain('$' + auction.bids[0].toLocaleString('en-US'));
    }
    expect(copy.textContent).not.toMatch(/fell through|repaired|air conditioning/i);
    await click('.df-lot-row button');
    expect(log()).toBe('/stacks/order-book/' + earlier.vehicleId + '?lot=' + earlier.id + '&layer=log');
    expect(host.querySelectorAll('.df-bid-bars rect')).toHaveLength(earlier.bids.length);
    expect(host.querySelector('[aria-label="Pause"]')).not.toBeNull();
    await act(() => vi.advanceTimersByTimeAsync(620));
    await click('[aria-label="Pause"]');
    expect(Number(host.querySelector<HTMLInputElement>('input[type=range]')!.value)).toBeGreaterThan(0);
  }
  await click('.df-study button.df-primary');
  expect(api.rpc).not.toHaveBeenCalled();
  const entries = pagesFrom(localStorage.getItem('nuke:discovery-notes:1:' + visitor('')));
  const output = readingList(entries);
  expect(entries).toHaveLength(1);
  expect(output).toContain(latest.sourceUrl);
  expect(output).toContain('/?tab=archive&lot=' + latest.id);
  if (earlier) expect(output).toContain(earlier.sourceUrl);
  entries[0].receipt!.archive!.earlier = 'https://example.net/listing/other';
  expect(pagesFrom(JSON.stringify(entries))).toEqual([]);
});

it('does not silently replace an older saved archive link with a different story', async () => {
  await draw('/?tab=archive&lot=old');
  expect(host.querySelector('h1')?.textContent).toContain('outside the current selection');
  expect(host.querySelector('.df-study')).toBeNull();
  expect(api.rpc).not.toHaveBeenCalled();
});

it('distinguishes an interrupted first read from a successful empty board', async () => {
  vi.useFakeTimers();
  client.clear();
  api.rpc.mockImplementation(() => ({ abortSignal: async () => ({ error: new Error('timeout') }) }));
  await draw();
  await act(() => vi.advanceTimersByTimeAsync(25));
  expect(host.querySelector('.df-empty h1')?.textContent).toContain('couldn’t load');
  expect(host.querySelector('.df-empty a')?.getAttribute('href')).toBe('/?tab=notebook');
  expect(api.rpc).toHaveBeenCalledTimes(2);
  await act(async () => { prime('', []); await vi.advanceTimersByTimeAsync(25); });
  expect(host.querySelector('.df-empty h1')?.textContent).toContain('couldn’t find');
  expect(host.querySelector('.df-empty a')?.getAttribute('href')).toBe('/search');
});

it('changes photos for deliberate horizontal swipes only', async () => {
  const move = vi.fn();
  function Surface() {
    const swipe = usePhotoSwipe(move);
    return <div {...swipe} />;
  }
  await act(() => root.render(<Surface />));
  const touch = (type: string, x: number, y: number, count = 1) => {
    const points = Array.from({ length: count }, () => ({ clientX: x, clientY: y }));
    host.firstElementChild!.dispatchEvent(Object.assign(new Event(type, { bubbles: true }), {
      changedTouches: points, touches: type === 'touchstart' ? points : [],
    }));
  };
  touch('touchstart', 210, 140);
  touch('touchend', 120, 420);
  touch('touchstart', 298, 200);
  touch('touchcancel', 25, 200);
  touch('touchend', 25, 200);
  touch('touchstart', 25, 200, 2);
  touch('touchend', 240, 200);
  expect(move).not.toHaveBeenCalled();
  touch('touchstart', 280, 215);
  touch('touchend', 90, 202);
  touch('touchstart', 0, 170);
  touch('touchend', 245, 180);
  expect(move.mock.calls).toEqual([[1], [-1]]);
});

it('returns keyboard focus to the new source link when the original story action is hidden', async () => {
  await draw();
  const button = host.querySelector<HTMLButtonElement>('.df-feature-foot .df-primary')!;
  button.focus();
  await act(() => button.click());
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).toContain('Check');
  expect(document.activeElement).toBe(reminder());
});

it('keeps a disputed ownership date with its title, observation and saved question', async () => {
  const auction = { ...lot(1), title: '26-Years-Owned 1975 Ford F-100' };
  viewer.id = 'ownership-reader';
  prime(viewer.id, [auction]);
  const key = ['market-row-specs', auction.id];
  const row = client.getQueryData<Array<{ source_descriptions: { text: string }[] }>>(key)![0];
  const text = 'This 1975 Ford F-100 was purchased by the seller in 1986 and modified in 1998. It has a blue exterior and cabin.';
  const ownership_check = { basis: 'auction_title_purchase_v1', vehicle_id: auction.id,
    source_observation_id: lot(5).id, title: auction.title, title_years: 26,
    ends_at: new Date(auction.endsAt).toISOString(), vehicle_updated_at: at,
    purchase_prefix: text.split(' and ')[0], purchase_year: 1986, auction_year: new Date(auction.endsAt).getUTCFullYear() };
  client.setQueryData(key, [{ ...row, ownership_check, source_descriptions: [{ ...row.source_descriptions[0], text }] }]);
  await draw();
  expect(host.querySelector('h1')?.textContent).toBe('26 years with one owner?');
  expect(host.querySelector('.df-feature .df-primary')?.textContent).toContain('Check dates');
  await click('.df-feature .df-primary');
  const proof = host.querySelector('.df-proof')!;
  expect(proof.textContent).toContain(auction.title);
  expect(proof.textContent).toContain('purchased by the seller in 1986');
  expect(proof.textContent).toContain('Nuke asks · Was ownership continuous from 1986');
  expect(host.querySelector('.df-evidence')?.textContent).toContain(text);
  expect(document.activeElement).toBe(host.querySelector('dialog h2'));
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('.df-reminder strong')?.textContent).toBe('What could confirm the dates?');
  await click('.df-feature-photo');
  expect(host.querySelector('.df-dek')?.textContent).toContain('The title says 26 years. Was ownership continuous from 1986');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain(text);
  await click('dialog .df-save');
  const notes = pagesFrom(localStorage.getItem(notebook(viewer.id)));
  const receipt = readingList(notes);
  for (const part of [auction.title, 'Nuke asks · Was ownership continuous from 1986', '#listing-' + lot(5).id]) expect(receipt).toContain(part);
  expect(receipt).toContain('From the description · “' + ownership_check.purchase_prefix + '”');
  expect(receipt).not.toContain('modified in 1998');
  expect(notes[0].note).toBe('');
  await click('dialog .df-question button');
  expect(host.querySelector<HTMLTextAreaElement>('#find-note')?.value).toContain('earliest dated record');
  expect(pagesFrom(localStorage.getItem(notebook(viewer.id)))[0].note).toBe('');
  await click('dialog .df-note-controls button');
  const [updated] = pagesFrom(localStorage.getItem(notebook(viewer.id)));
  expect(updated.note).toContain('earliest dated record');
  expect(updated.receipt).toEqual(notes[0].receipt);
});

it('opens the dated comparison inside Market without replacing the lead or loading its records on Discover', async () => {
  await draw();
  const link = host.querySelector('a.market-weekend-link');
  expect(link?.getAttribute('href')).toBe('/?tab=market&view=weekend&week=2026-12-27');
  expect(link?.textContent).toContain('Bring a Trailer');
  expect(host.querySelector('.df-feature')).not.toBeNull();
  expect(api.rpc.mock.calls.some(call => call[0] === 'market_weekend_read')).toBe(false);
});

it('delivers a sourced story without intent, then permits a deliberate open, save, second find and return', async () => {
  await draw();
  expect(host.querySelector('h1')?.textContent).toBe('35 years in one family?');
  expect(host.textContent).toContain(quote);
  expect(localStorage.length).toBe(0);
  expect(sessionStorage.length).toBe(0);
  await click('.df-feature .df-primary');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain(quote);
  expect(host.querySelector('dialog figcaption')?.textContent).toContain('Recorded');
  expect(host.querySelector('dialog .df-evidence')?.textContent).toContain('Capture time unknown');
  expect(host.querySelector('dialog a[href*="/observation/"]')?.getAttribute('href')).toBe('/vehicle/' + lot(1).id + '/observation/' + lot(5).id);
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

it('keeps the matched observation in the notebook and export after the lot leaves, with no extra read', async () => {
  await draw();
  await click('.df-feature .df-save');
  const path = '/vehicle/' + lot(1).id + '/observation/' + lot(5).id;
  const raw = localStorage.getItem(notebook());
  expect(readingList(pagesFrom(raw))).toContain('https://nuke.ag' + path);
  expect(raw).not.toContain(quote);
  await act(async () => {
    prime('', []);
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  await click('a[href="/?tab=notebook"]');
  expect(host.querySelector('.df-page a[href*="/observation/"]')?.getAttribute('href')).toBe(path);
  expect(host.querySelector('.df-page .df-thumb')).toBeNull();
  expect(api.rpc).not.toHaveBeenCalled();
});

it('retains the first board receipt when editing a note under a later board', async () => {
  viewer.id = 'returning-reader';
  prime(viewer.id);
  const original = clip(readLot(lot(1), now - 60_000, now)!, 'Earlier thought.');
  localStorage.setItem(notebook(viewer.id), JSON.stringify([original]));
  await draw();
  await click('.df-feature .df-primary');
  const editor = host.querySelector<HTMLTextAreaElement>('#find-note')!;
  await act(() => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(editor, 'Updated thought.');
    editor.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await click('.df-note-controls button');
  const [saved] = pagesFrom(localStorage.getItem(notebook(viewer.id)));
  expect(saved.note).toBe('Updated thought.');
  expect(saved.receipt?.observed).toBe(original.receipt?.observed);
  expect(readingList([saved])).toContain('/observation/' + lot(5).id);
  expect(api.rpc).not.toHaveBeenCalled();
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
  const listing = '/vehicle/' + lot(1).id + '#listing-' + lot(5).id;
  expect(text).toContain('https://nuke.ag' + listing);
  expect(host.querySelector('dialog a[href*="#listing-"]')?.getAttribute('href')).toBe(listing);
  expect(text).not.toMatch(/Private research|12,000|12000/);
  expect(host.querySelector('.df-research button')?.textContent).toContain('Copied');
  await click('.df-research button');
  expect(host.querySelector<HTMLTextAreaElement>('[aria-label="Listing citation"]')?.value).toBe(text);
});

it('a saved item outside the pool retains its source, never its past bid or deadline as current', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'Check the paperwork.');
  saved.receipt!.observation = lot(5).id;
  localStorage.setItem(notebook(), JSON.stringify([saved]));
  prime('', []);
  await draw('/?tab=notebook&find=' + saved.key);
  expect(host.textContent).toContain('Check the paperwork.');
  const dialog = host.querySelector('dialog')!;
  expect(dialog.textContent).toContain('availability is unknown');
  expect(dialog.textContent).not.toMatch(/bid|Ends in/i);
  expect(dialog.querySelector('a[target="_blank"]')?.getAttribute('href')).toBe(saved.url);
  expect(dialog.querySelector('a[href*="/observation/"]')?.getAttribute('href')).toBe('/vehicle/' + lot(1).id + '/observation/' + lot(5).id);
  const listing = '/vehicle/' + lot(1).id + '#listing-' + lot(5).id;
  expect(dialog.querySelector('a[href*="#listing-"]')?.getAttribute('href')).toBe(listing);
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelector('.df-page a')?.getAttribute('href')).toBe('/vehicle/' + lot(1).id);
  expect(host.querySelector('.df-page a[href*="#listing-"]')?.getAttribute('href')).toBe(listing);
  expect(readingList([saved])).toContain('https://nuke.ag' + listing);
});

it('preserves older notes and omits invalid observation links from both the page and the file', async () => {
  const saved = clip(readLot(lot(1), now, now)!, 'Earlier thought.');
  const other = clip(readLot(lot(2), now, now)!, 'Another note.');
  other.receipt!.observation = '../other';
  localStorage.setItem(notebook(), JSON.stringify([saved, other]));
  prime('', []);
  await draw('/?tab=notebook');
  expect(host.querySelectorAll('.df-page')).toHaveLength(2);
  expect(host.querySelector('.df-page a[href*="/observation/"]')).toBeNull();
  expect(host.querySelector('.df-page a[href*="#listing-"]')).toBeNull();
  const text = readingList(pagesFrom(localStorage.getItem(notebook())));
  expect(text).not.toContain('#listing-');
  expect(text).toContain('Earlier thought.');
  expect(text).toContain('Another note.');
  expect(text).not.toContain('/observation/');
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

function primeAd(recency: { dated: number; days_730: number } | null, venues: Record<string, number> = {}) {
  const sample = { n: 20, thin: false, p25: 8500, p50: 14000, p75: 19000, at_or_below: 1,
    as_of: at, year_from: 1975, year_to: 1975, by_source: {} };
  const until = new Date(now + 3600000).toISOString();
  const sold = { ...sample, recency, first_on: '2003-01-05', last_on: at.slice(0, 10) };
  client.setQueryData(['discover', visitor(), 'classifieds'], [{
    year: 1975, make: 'Ford', model: 'F-100', source: 'facebook_marketplace', vehicle_id: lot(3).id, event_id: lot(4).id,
    url: 'https://www.facebook.com/marketplace/item/123456/', asking_price: 5200,
    image: 'https://sample.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + lot(3).id + '/images/car.jpg',
    first_seen_at: at, witnessed_at: at, live_until: until, low_ask_until: until,
    position: { family: 'F-Series', family_id: lot(5).id, basis: 'asked', asked: { ...sample, by_source: venues }, sold },
  }]);
}

function preservedOffer(phrase: string) {
  return [{ field: 'description', source_descriptions: [{
    status: 'preserved', source_completeness: 'unknown', source_event_time_status: 'unknown', reader_truncated: false,
    source_observation_id: lot(9).id, source_url: 'https://www.facebook.com/marketplace/item/123456/',
    recorded_observed_at: at, ingested_at: at, source_captured_at: null, extraction_method: 'fb_direct_input',
    text: phrase + ' Call 555 555 0100. Ask for Jane. The paint is original. The truck has been parked for six months and needs work.',
  }] }];
}

// The seller's phone starts with 555. Either receipt timestamp can also end
// in .555Z. Verify both clocks and exclude only those exact fields.
function withoutReceiptTimes(output: string, page: Page) {
  const saved = 'Saved ' + new Date(page.savedAt).toISOString();
  const observed = 'Observed ' + new Date(page.receipt!.observed).toISOString();
  expect(output).toContain(saved);
  expect(output).toContain(observed);
  return output.replace(saved, '').replace(observed, '');
}

it('keeps a short repair disclosure and its exact source with a saved offer', async () => {
  vi.useFakeTimers({ toFake: ['Date'], now: new Date(now).setUTCMilliseconds(555) });
  primeAd(null);
  client.setQueryData(['market-row-specs', lot(3).id], preservedOffer('Frame rot.'));
  await draw();
  const shelf = host.querySelector('.df-shelf .df-read')!;
  expect(shelf.textContent).toContain('Frame rot.');
  expect(shelf.textContent).not.toContain('Jane');
  await click('.df-shelf .df-read');
  expect(host.querySelector('dialog blockquote')?.textContent).toBe('“Frame rot.”');
  expect(host.querySelector('dialog')?.textContent).toContain('$5,200 asking');
  expect(host.querySelector('dialog')?.textContent).not.toMatch(/Only the search|Jane|555/);
  expect(host.querySelector('dialog a[href*="#listing-"]')?.getAttribute('href')).toBe('/vehicle/' + lot(3).id + '#listing-' + lot(9).id);
  await click('dialog .df-save');
  const pages = pagesFrom(localStorage.getItem(notebook()));
  expect(pages).toHaveLength(1);
  const output = readingList(pages);
  expect(output).toContain('Frame rot.');
  expect(output).toContain('#listing-' + lot(9).id);
  expect(output).toContain('/observation/' + lot(9).id);
  expect(withoutReceiptTimes(output, pages[0])).not.toMatch(/Jane|555|been parked/);
});

it('preserves the seller’s tow requirement and source on a new local receipt and later note edits', async () => {
  vi.useFakeTimers({ toFake: ['Date'], now: new Date(now).setUTCMilliseconds(555) });
  primeAd(null);
  const key = ['discover', visitor(), 'classifieds'];
  const [offer] = client.getQueryData<object[]>(key)!;
  const url = 'https://www.craigslist.org/view/d/truck/example3';
  const observation = lot(9).id;
  client.setQueryData(key, [{ ...offer, url, observation_id: observation, source: 'craigslist',
    image: 'https://images.craigslist.org/car.jpg' }]);
  const specs = preservedOffer('Body is solid, NO RUST. Buyer must tow it.');
  const source = specs[0].source_descriptions[0];
  source.source_url = url;
  source.extraction_method = 'html_parse';
  client.setQueryData(['market-row-specs', lot(3).id], specs);
  await draw();
  await click('.df-shelf .df-read');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain('Buyer must tow it.');
  await click('dialog .df-save');
  const [first] = pagesFrom(localStorage.getItem(notebook()));
  const output = readingList([first]);
  expect(output).toContain('“Buyer must tow it.”');
  expect(output).toContain('/observation/' + observation);
  expect(output).toContain('$5,200');
  expect(withoutReceiptTimes(output, first)).not.toMatch(/Jane|555|NO RUST/);
  await act(async () => { client.setQueryData(['market-row-specs', lot(3).id], []); });
  const editor = host.querySelector<HTMLTextAreaElement>('#find-note')!;
  await act(() => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(editor, 'Check the paperwork.');
    editor.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await click('dialog .df-note-controls button');
  const [edited] = pagesFrom(localStorage.getItem(notebook()));
  expect(edited.note).toBe('Check the paperwork.');
  expect(edited.receipt).toEqual(first.receipt);
});

it('does not present a price comparison while checking a Marketplace ad, and reuses its evidence', async () => {
  primeAd(null);
  let deliver!: (data: { data: ReturnType<typeof preservedOffer>; error: null }) => void;
  api.rpc.mockReturnValue(new Promise(resolve => { deliver = resolve; }));
  await draw();
  expect(api.rpc).not.toHaveBeenCalled();
  await click('.df-shelf .df-read');
  expect(api.rpc).toHaveBeenCalledWith('get_vehicle_specs', { p_vehicle_id: lot(3).id });
  expect(host.querySelector('dialog .df-comparison')).toBeNull();
  await act(async () => {
    deliver({ data: preservedOffer('This truck needs a rear end, otherwise complete. Could be used for parts.'), error: null });
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  expect(host.querySelector('dialog blockquote')?.textContent).toContain('This truck needs a rear end');
  expect(host.querySelector('dialog .df-comparison')?.textContent).toContain('median');
  await click('dialog .df-save');
  expect(readingList(pagesFrom(localStorage.getItem(notebook())))).toContain('This truck needs a rear end');
  expect(api.rpc).toHaveBeenCalledTimes(1);
});

function primeProjects() {
  const ad = (n: number) => ({
    year: 1986, make: 'Test', model: 'Truck ' + n, source: 'facebook_marketplace', vehicle_id: lot(n).id, event_id: lot(n+1).id,
    url: 'https://www.facebook.com/marketplace/item/12345' + (n + 3) + '/', asking_price: n * 100,
    image: 'https://sample.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + lot(n).id + '/images/car.jpg',
    first_seen_at: at, witnessed_at: at, live_until: new Date(now + 3600000).toISOString(),
    observation_id: lot(9).id, region: 'NY',
    project: { priority: 1, whole: true, by_price: true, by_share: false, matched_by: 'item', method: 'fb_direct_input',
      recorded_at: at, ingested_at: at, call: 'donor', seller: 'parts_only', facts: ['frame','engine'] },
  });
  const a = ad(3);
  const b = ad(5);
  b.project = { ...b.project, priority: 0, whole: false, call: 'open', facts: ['engine'] };
  const c = ad(6);
  c.project = { ...c.project, priority: 2, seller: 'options', call: 'project', facts: ['running','rear'] };
  const projects = { asOf: now, rows: [a, b, c], coverage: {
    priced: 19, regions: 2, sampled: 16, with_photo: 12, with_account: 9, with_signal: 6, assessed: 5, matching: 3,
    by_source: { facebook_marketplace: 3 }, by_call: { donor: 1, project: 1, open: 1 },
  } };
  client.setQueryData(['discover', visitor(), 'projects'], projects);
  client.setQueryData(['market-row-specs', a.vehicle_id], preservedOffer('Frame rot, 305 motor needs work.'));
  client.setQueryData(['market-row-specs', b.vehicle_id], []);
  return projects;
}

it('requests only the linked pair’s photos on entry and keeps the grid when comparing from the list', async () => {
  const { rows } = primeProjects();
  const pair = rows.slice(0, 2).map(row => 'ask.' + row.vehicle_id + '.' + row.event_id).join('~');
  await draw('/?tab=projects&pair=' + pair);
  const grid = () => Array.from(host.querySelectorAll<HTMLImageElement>('.df-project-grid img.df-photo'));
  const displayed = Array.from(host.querySelectorAll<HTMLImageElement>('dialog .df-pair-cars img.df-photo'));
  expect(displayed).toHaveLength(2);
  expect(grid().map(img => img.src).sort()).toEqual(displayed.map(img => img.src).sort());
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(3);
  expect(history()).toBeNull();
  await click('dialog [aria-label="Close"]');
  const before = grid();
  expect(before).toHaveLength(3);
  await click('.df-project-grid article:nth-child(1) .df-compare');
  await click('.df-project-grid article:nth-child(2) .df-compare');
  expect(host.querySelector('dialog .df-pair')).toBeTruthy();
  expect(grid()).toHaveLength(3);
  expect(grid().every((img, i) => img === before[i])).toBe(true);
});

it('keeps list photos available when one of the linked ads is gone', async () => {
  const { rows } = primeProjects();
  const one = 'ask.' + rows[0].vehicle_id + '.' + rows[0].event_id;
  await draw('/?tab=projects&pair=' + one + '~ask.' + lot(7).id + '.' + lot(9).id);
  expect(host.querySelector('.df-missing-pair')).toBeTruthy();
  expect(host.querySelectorAll('.df-project-grid img.df-photo')).toHaveLength(3);
});

it.each([
  ['running', 'Who can show a cold start?', 'Can the seller show a cold start?'],
  ['body', 'Which panels are usable?', 'Can I see both sides of the panels?'],
  ['clean_title', 'Which titles can you verify?', 'Can I see the title for this VIN?'],
  ['whole', 'What comes with each car?', 'Does the price include the whole car?'],
])('keeps the chosen %s question across a side trip, a pair and an individual source', async (need, group, single) => {
  const sample = primeProjects();
  const rows = sample.rows.slice(0, 2).map((row, i) => ({ ...row, observation_id: lot(8 + i).id,
    project: { ...row.project, whole: true, facts: ['running', 'body', 'clean_title', 'frame'] } }));
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows });
  await draw('/?tab=projects&view=donor');
  await click('.df-more');
  const choose = (key: string) => act(() => {
    const select = host.querySelector<HTMLSelectElement>('#df-extra select')!;
    select.value = key;
    select.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await choose(need);
  const resume = async (prompt: string) => {
    await click('.back-home');
    expect(host.querySelectorAll('.df-reminder')).toHaveLength(1);
    expect(host.querySelector('.df-reminder strong')?.textContent).toBe(prompt);
    expect(reminder()?.href).toContain('need=' + need);
    await click('.df-reminder a');
  };
  await resume(group);
  await click('.df-calls button:first-child');
  await click('.df-project-grid article:nth-child(1) .df-compare');
  await click('.df-project-grid article:nth-child(2) .df-compare');
  expect(host.querySelector('.df-pair h2')?.textContent).toBe(group);
  await click('dialog [aria-label="Close"]');
  await resume(group);
  expect(host.querySelector('.df-pair h2')?.textContent).toBe(group);
  await act(async () => { host.querySelector<HTMLElement>('.df-write-pair button')!.click(); await import('./FieldNote'); });
  expect(host.querySelector('.df-field')?.textContent).toContain(group);
  expect(host.querySelector<HTMLTextAreaElement>('.df-field textarea')?.value).toBe('');
  await click('dialog [aria-label="Close"]');
  await click('dialog [aria-label="Close"]');
  await click('.df-project-grid .df-read');
  await click('dialog .df-evidence summary');
  await click('dialog [aria-label="Close"]');
  await resume(single);
  expect(host.querySelector('.df-question p')?.textContent).toBe(single);
  expect(host.querySelector<HTMLTextAreaElement>('#find-note')?.value).toBe('');
  await click('dialog [aria-label="Close"]');
  await choose('');
  await click('.back-home');
  expect(reminder()?.textContent).not.toContain(group);
  expect(reminder()?.textContent).not.toContain(single);
});

it('explains a higher donor ask only for the current recommended order', async () => {
  const projects = primeProjects();
  const [a, b] = projects.rows;
  const first = { ...a, asking_price: 750, project: { ...a.project, priority: 3, whole: false, seller: 'parts',
    facts: ['running', 'body', 'frame'] } };
  const second = { ...b, asking_price: 300, observation_id: lot(8).id,
    project: { ...b.project, priority: 2, call: 'donor', seller: 'parts', facts: ['body', 'missing_pair'] } };
  client.setQueryData(['discover', visitor(), 'projects'], { ...projects, rows: [first, second] });
  await draw('/?tab=projects&view=donor');
  expect(host.querySelector('.df-study')?.textContent).toContain('Why start with the higher ask?');
  expect(host.querySelector('.df-projects > header')?.textContent).toContain('currency');
  await click('.df-study');
  expect(host.querySelector('dialog h2')?.textContent).toBe('Why rank $750 above $300?');
  expect(host.querySelector('.df-donor-order')?.textContent).toMatch(/both sellers.*bodywork.*running engine.*frame/i);
  expect(host.querySelector('.df-donor-order')?.textContent).toContain('The $450 gap assumes US dollars.');
  await click('.df-pair .df-read');
  expect(host.querySelector('.df-assessment')?.textContent).toContain('US dollars assumed.');
  await click('dialog [aria-label="Close"]');
  await click('dialog [aria-label="Close"]');
  await click('.df-more');
  const order = host.querySelectorAll<HTMLSelectElement>('#df-extra select')[1];
  await act(() => {
    order.value = 'price';
    order.dispatchEvent(new Event('change', { bubbles: true }));
  });
  expect(host.querySelector('.df-study')?.textContent).not.toContain('higher');
  await click('.df-study');
  expect(host.querySelector('.df-donor-order')).toBeNull();
  expect(host.querySelector('.df-pair-price')?.textContent).toContain('$300');
});

it('lets a guest narrow a pending national read without inventing counts or restarting it', async () => {
  api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
  await draw('/?tab=projects&seller=only');
  expect(host.querySelector('.df-projects')?.textContent).toContain('Checking recent ads');
  const select = host.querySelector<HTMLSelectElement>('.df-seller-filter select');
  expect(select?.value).toBe('only');
  expect(host.querySelector('.df-calls')?.textContent).not.toMatch(/\d/);
  expect(host.querySelector('.df-project-grid')).toBeNull();
  expect(host.querySelector('.df-study')).toBeNull();
  await click('.df-calls button:nth-child(2)');
  await click('.df-more');
  const need = host.querySelector<HTMLSelectElement>('#df-extra select')!;
  need.focus();
  await act(() => {
    need.value = 'whole';
    need.dispatchEvent(new Event('change', { bubbles: true }));
  });
  expect(host.querySelector('.df-calls button[aria-pressed=true]')?.textContent).toContain('Donor');
  await act(async () => {
    primeProjects();
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  expect(host.querySelector('#df-extra select')).toBe(need);
  expect(document.activeElement).toBe(need);
  expect(need.value).toBe('whole');
  expect(host.querySelector('.df-seller-filter select')).toBe(select);
  expect(select?.value).toBe('only');
  expect(host.querySelector('.df-calls button[aria-pressed=true] span')?.textContent).toBe('1');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  expect(host.querySelector('.df-project-grid .df-identity')?.textContent).toContain('Truck 3');
  expect(api.rpc).toHaveBeenCalledTimes(1);
});

it('follows contrasting ads on one model and returns to the original filtered list', async () => {
  const sample = primeProjects();
  const rows = sample.rows.map((r, i) => ({ ...r, model: 'Orchard', year: 1986 + i, observation_id: lot(9 - i).id }));
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows });
  await draw('/?tab=projects&view=donor');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  await click('.df-project-grid .df-read');
  const section = 'dialog .df-related[aria-label="Same model, different calls"]';
  const picks = host.querySelectorAll(section + ' button');
  expect(picks).toHaveLength(2);
  expect(picks[0].textContent).toContain('Nuke · Still unclear');
  expect(picks[1].textContent).toContain('Nuke · Project candidate');
  expect(host.querySelectorAll('dialog .df-related button')).toHaveLength(2);
  await click(section + ' button');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Still unclear');
  expect(host.querySelector('dialog a[href*="/observation/"]')?.getAttribute('href')).toBe('/vehicle/' + lot(5).id + '/observation/' + lot(8).id);
  await click('dialog .df-save');
  await click('dialog button[aria-label="Previous find"]');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Donor candidate');
  await click('dialog button[aria-label="Close"]');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  expect(pagesFrom(localStorage.getItem(notebook()))[0].url).toBe(rows[1].url);
});

async function openSharedAd() {
  const sample = primeProjects();
  const rows = sample.rows.map((r, i) => ({ ...r, model: 'Orchard', year: 1986 + i, observation_id: lot(9 - i).id }));
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows });
  await draw('/?tab=projects&view=donor&find=ask.' + rows[0].vehicle_id + '.' + rows[0].event_id);
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Donor candidate');
  expect(host.querySelector('dialog [aria-label="Previous find"]')).toBeNull();
  const next = 'dialog .df-related[aria-label="Same model, different calls"] button';
  await click(next);
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Still unclear');
  await click(next + ':last-child');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Project candidate');
}

it('retraces a shared ad through both related listings without backing out of the site', async () => {
  await openSharedAd();
  const previous = 'dialog button[aria-label="Previous find"]';
  expect(host.querySelector(previous)).not.toBeNull();
  await click(previous);
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Still unclear');
  await click(previous);
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Donor candidate');
  expect(host.querySelector(previous)).toBeNull();
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
});

it('closes a shared ad chain in one tap and keeps the original filters', async () => {
  await openSharedAd();
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  await click('.df-project-grid .df-read');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Donor candidate');
  expect(host.querySelector('dialog [aria-label="Previous find"]')).toBeNull();
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
});

it('compares sellers with the same label, opens the exact source and returns to the filtered pair', async () => {
  const { rows } = primeProjects();
  await draw('/?tab=projects&seller=only');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(2);
  expect(host.querySelector('.df-projects .df-evidence')?.textContent).toContain('sampled 16');
  await click('.df-calls button:nth-child(2)');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  await click('.df-calls button:nth-child(1)');
  await click('.df-project-grid article:nth-child(1) .df-compare');
  await click('.df-project-grid article:nth-child(2) .df-compare');
  const pair = host.querySelector('dialog')!;
  expect(pair.textContent).toContain('Donor candidate');
  expect(pair.textContent).toContain('Still unclear');
  expect(pair.querySelectorAll('.df-side-row a')).toHaveLength(2);
  await click('dialog .df-read');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain('Frame rot, 305 motor needs work.');
  expect(host.querySelector('.df-comparison')).toBeNull();
  const question = host.querySelector('.df-question p')!.textContent;
  await click('.df-question button');
  expect(host.querySelector<HTMLTextAreaElement>('#find-note')!.value).toBe(question);
  await click('.df-note-controls button');
  const saved = pagesFrom(localStorage.getItem(notebook()))[0];
  expect(saved.note).toBe(question);
  expect(saved.url).toBe(rows[0].url);
  const exported = readingList([saved]);
  expect(exported).toContain('#listing-' + lot(9).id);
  expect(exported).toContain('Seller · Parts only · Whole vehicle');
  expect(exported).not.toContain('Jane');
  await click('button[aria-label="Close"]');
  expect(host.querySelector('dialog .df-pair')).toBeTruthy();
  await click('dialog .df-pair-cars > div:nth-child(2) .df-read');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Still unclear');
  expect(host.querySelector('dialog a[href*="#listing-"]')).toBeNull();
  expect(host.querySelector('dialog a[href*="/observation/"]')?.getAttribute('href')).toBe('/vehicle/' + lot(5).id + '/observation/' + lot(9).id);
  await click('button[aria-label="Close"]');
  await click('button[aria-label="Close"]');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(2);
  expect(api.rpc).not.toHaveBeenCalled();
});

it('does not attach the sample’s assessment when an ordinary ad has a different price', async () => {
  primeAd(null);
  primeProjects();
  await draw();
  await click('.df-shelf .df-read');
  expect(host.querySelector('.df-assessment')).toBeNull();
  expect(host.querySelector('dialog .df-dek')?.textContent).toBe('$5,200 asking');
});

it('puts an exact project assessment ahead of market context on an existing price link', async () => {
  primeAd(null);
  const sample = primeProjects();
  sample.rows[0].asking_price = 5200;
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows: [...sample.rows] });
  await draw('/?find=ask.' + lot(3).id + '.' + lot(4).id);
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Donor candidate');
  const prices = host.querySelector('dialog .df-comparison')!;
  expect(prices.querySelector('details')?.open).toBe(false);
  expect(prices.textContent).toContain('median');
  expect(prices.textContent).not.toContain('This ask is below');
});

function primeReviewedAd(minutes = 0) {
  primeAd(null);
  const projects = primeProjects();
  const prices = ['discover', visitor(), 'classifieds'];
  const [offer] = client.getQueryData<object[]>(prices)!;
  client.setQueryData(prices, [{ ...offer, region: 'NY', project: projects.rows[0].project,
    observation_id: projects.rows[0].observation_id, reviewedAt: now - minutes * 60_000 }]);
  client.removeQueries({ queryKey: ['discover', visitor(), 'projects'] });
  api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
  return projects;
}

it.each([
  ['body', 'Usable bodywork', 'Can I see both sides of the panels?'],
  ['clean_title', 'Clean title', 'Can I see the title for this VIN?'],
  ['running', 'Engine runs', 'Can the seller show a cold start?'],
  ['whole', 'Whole vehicle', 'Does the price include the whole car?'],
])('connects the chosen %s question to a matching home ad, its source and an empty note', async (need, report, prompt) => {
  const { rows } = primeReviewedAd();
  const prices = ['discover', visitor(), 'classifieds'];
  const [offer] = client.getQueryData<object[]>(prices)!;
  const facts = need === 'whole' ? ['engine'] : [need, 'engine'];
  client.setQueryData(prices, [{ ...offer, project: { ...rows[1].project, whole: need === 'whole', facts } }]);
  sessionStorage.setItem(visitor(), JSON.stringify({ looks: [], privateEbay: false,
    progress: { at: now - 1000, step: { kind: 'browse', filters: 'seller=only&need=' + need } } }));
  await draw();
  const wording = host.querySelector('.df-feature .df-judgment');
  expect(wording?.textContent).toContain('Nuke · Still unclear');
  expect(wording?.textContent).toContain('Seller · Parts only');
  expect(wording?.textContent).toContain(report);
  await click('.df-feature-photo');
  expect(history().progress.step.kind).toBe('browse');
  expect(host.querySelector('.df-question p')?.textContent).toBe(prompt);
  await click('dialog .df-provenance ~ .df-evidence summary');
  await click('dialog [aria-label="Close"]');
  expect(history().progress.step.kind).toBe('source');
  expect(reminder()?.textContent).toContain(prompt);
  expect(reminder()?.getAttribute('href')).toBe('/?find=ask.' + rows[0].vehicle_id + '.' + rows[0].event_id);
  await click('.df-reminder a');
  expect(host.querySelector('dialog .df-assessment')?.textContent).toContain('Still unclear');
  expect(host.querySelector('.df-question p')?.textContent).toBe(prompt);
  expect(host.querySelector<HTMLTextAreaElement>('#find-note')?.value).toBe('');
  await click('dialog [aria-label="Close"]');
  await click('[aria-label="Dismiss reminder"]');
  expect(reminder()).toBeNull();
  await click('.df-feature-photo');
  expect(host.querySelector('.df-question p')?.textContent).not.toBe(prompt);
});

it('does not attach a prior question to a home ad outside the chosen seller scope', async () => {
  const { rows } = primeReviewedAd();
  const prices = ['discover', visitor(), 'classifieds'];
  const [offer] = client.getQueryData<object[]>(prices)!;
  client.setQueryData(prices, [{ ...offer, project: { ...rows[1].project, facts: ['body','engine'] } }]);
  sessionStorage.setItem(visitor(), JSON.stringify({ looks: [], privateEbay: false,
    progress: { at: now - 1000, step: { kind: 'browse', filters: 'seller=project&need=body' } } }));
  await draw();
  await click('.df-shelf .df-read');
  expect(host.querySelector('.df-question p')?.textContent).toMatch(/engine test/);
  await click('dialog .df-provenance ~ .df-evidence summary');
  await click('dialog [aria-label="Close"]');
  expect(reminder()?.textContent).not.toMatch(/panels/);
  expect(history().progress.step).not.toHaveProperty('filters');
});

it.each([false, true])('keeps the visible auction and follows the question on a late shelf (dismissed %s)', async dismissed => {
  vi.useFakeTimers();
  const { rows } = primeReviewedAd();
  const key = ['discover', visitor(), 'classifieds'];
  const [unrelated] = client.getQueryData<object[]>(key)!;
  const match = { ...unrelated, vehicle_id: lot(5).id, event_id: lot(6).id, model: 'Orchard', image: rows[1].image,
    url: rows[1].url, observation_id: lot(8).id, project: { ...rows[1].project, facts: ['body'] } };
  client.removeQueries({ queryKey: key });
  sessionStorage.setItem(visitor(), JSON.stringify({ looks: [], privateEbay: false,
    progress: { at: now - 1000, step: { kind: 'browse', filters: 'seller=only&need=body' } } }));
  await draw();
  await act(() => vi.advanceTimersByTimeAsync(550));
  const photo = host.querySelector('.df-feature-photo');
  expect(photo?.getAttribute('aria-label')).toContain('1975 Ford');
  if (dismissed) await click('[aria-label="Dismiss reminder"]');
  const show = (ads: object[]) => act(async () => {
    client.setQueryData(key, ads);
    await vi.advanceTimersByTimeAsync(50);
  });
  await show([unrelated, match]);
  const first = () => host.querySelector('.df-shelf .df-identity')?.textContent;
  expect(host.querySelector('.df-feature-photo')).toBe(photo);
  expect(photo?.getAttribute('aria-label')).toContain('1975 Ford');
  expect(first()).toContain(dismissed ? 'F-100' : 'Orchard');
  expect(host.querySelector('.df-shelf')?.querySelectorAll('.df-read')).toHaveLength(2);
  if (dismissed) return;
  await click('.df-shelf .df-read');
  expect(host.querySelector('dialog .df-question')?.textContent).toMatch(/panels/);
  await click('dialog .df-provenance ~ .df-evidence summary');
  await click('dialog [aria-label="Close"]');
  expect(first()).toContain('Orchard');
  await show([unrelated]);
  expect(first()).toContain('F-100');
  expect(host.querySelector('.df-shelf')?.textContent).not.toContain('Orchard');
});

it('keeps a filtered Discover ad usable while waiting, including when a different national offer arrives', async () => {
  const full = primeReviewedAd();
  await draw('/?tab=projects&seller=only&view=donor');
  const fallback = '.df-recent-ads';
  expect(host.querySelector(fallback)?.textContent).toContain('From Discover');
  expect(host.querySelector(fallback)?.textContent).toContain('$5,200');
  expect(host.querySelector(fallback)?.textContent).toContain('Donor candidate');
  expect(host.querySelector('.df-calls')?.textContent).not.toMatch(/\d/);
  expect(host.querySelector('.df-study')).toBeNull();
  expect(host.querySelector('.df-project-grid')).toBeNull();
  await click('.df-calls button:nth-child(4)');
  expect(host.querySelector(fallback)).toBeNull();
  await click('.df-calls button:nth-child(2)');
  await click(fallback + ' button');
  expect(host.querySelector('dialog blockquote')?.textContent).toContain('Frame rot');
  expect(host.querySelector('dialog')?.textContent).toContain('$5,200');
  await act(async () => {
    client.setQueryData(['discover', visitor(), 'projects'], full);
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  // Same vehicle and event, but a different price. Do not silently switch the open source.
  expect(host.querySelector('dialog')?.textContent).toContain('$5,200');
  expect(host.querySelector('dialog')?.textContent).not.toContain('$300 asking');
  await click('dialog .df-save');
  expect(readingList(pagesFrom(localStorage.getItem(notebook())))).toContain('$5,200');
  await click('dialog button[aria-label="Close"]');
  expect(host.querySelector(fallback)).toBeNull();
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
  expect(host.querySelector('.df-project-grid')?.textContent).toContain('$300 asking');
  expect(api.rpc).toHaveBeenCalledTimes(1);
});

it('does not fill in missing or expired evidence from Discover', async () => {
  primeReviewedAd(20);
  await draw('/?tab=projects');
  expect(host.querySelector('.df-recent-ads')).toBeNull();
  await act(async () => { primeAd(null); await new Promise(resolve => setTimeout(resolve, 10)); });
  expect(host.querySelector('.df-recent-ads')).toBeNull();
});

function resumablePair() {
  const { rows } = primeProjects();
  client.removeQueries({ queryKey: ['discover', visitor(), 'projects'] });
  const cars = rows.slice(0, 2).map(({ vehicle_id, event_id, year, make, model }) => ({
    key: 'ask.' + vehicle_id + '.' + event_id, year, make, model,
  }));
  sessionStorage.setItem(visitor(), JSON.stringify({ looks: [], privateEbay: false,
    progress: { at: now - 1000, step: { kind: 'compare', filters: 'seller=only', cars } } }));
  return cars.map(c => c.key);
}

it('keeps both histories in reach without borrowing terms while an interrupted comparison retries', async () => {
  const keys = resumablePair();
  api.rpc.mockReturnValueOnce({ abortSignal: async () => ({ error: new Error('timeout') }) })
    .mockReturnValueOnce({ abortSignal: () => new Promise(() => {}) });
  await draw('/?tab=projects&seller=only&pair=' + keys.join('~'));
  const status = () => host.querySelector('.df-projects [role=status]')?.textContent;
  await vi.waitFor(() => expect(status()).toContain('We couldn’t check both ads'));
  expect(status()).toContain('What could still be rebuilt?');
  const checkHistories = () => {
    const links = Array.from(host.querySelectorAll('.df-projects [role=status] a[href^="/vehicle/"]'));
    expect(links.map(a => a.getAttribute('href'))).toEqual(keys.map(key => '/vehicle/' + key.split('.')[1]));
    expect(links.map(a => a.querySelector('strong')?.textContent)).toEqual(['1986 Test Truck 3', '1986 Test Truck 5']);
    expect(links.every(a => a.textContent?.includes('Vehicle history'))).toBe(true);
    expect(status()).not.toMatch(/[$]|in this sample|outside this sample/i);
    expect(host.querySelector('.df-projects a[href*="tab=notebook"]')).not.toBeNull();
  };
  checkHistories();
  expect(api.rpc).toHaveBeenCalledTimes(1);
  await click('.df-empty button');
  await vi.waitFor(() => expect(status()).toContain('Checking both ads'));
  checkHistories();
  expect(host.querySelector('.df-pair')).toBeNull();
  await act(async () => { primeProjects(); await new Promise(resolve => setTimeout(resolve, 10)); });
  expect(host.querySelector('.df-pair-cars')?.textContent).toContain('$300');
  expect(history().progress.step.cars.map((c: { key: string }) => c.key)).toEqual(keys);
  expect(api.rpc).toHaveBeenCalledTimes(2);
});

it('consumes an interrupted opening read once and leaves the comparison URL off a deliberate retry', async () => {
  const keys = resumablePair();
  const opening = new Map([['leads', {
    read: Promise.resolve({ response: new Response(null, { status: 502 }) }),
    controller: new AbortController(),
  }]]);
  const request = vi.fn(() => new Promise<Response>(() => {}));
  vi.stubEnv('DEV', false);
  vi.stubGlobal('__nukeOpeningBoards', opening);
  vi.stubGlobal('fetch', request);
  await draw('/?tab=projects&seller=only&pair=' + keys.join('~'));
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  expect(opening.size).toBe(0);
  expect(host.querySelector('.df-check-actions button')?.textContent).toBe('Try again');
  expect(api.rpc).not.toHaveBeenCalled();
  expect(request).not.toHaveBeenCalled();
  await click('.df-check-actions button');
  expect(request).toHaveBeenCalledOnce();
  expect(request).toHaveBeenCalledWith('/api/discovery?pool=leads', {
    signal: expect.any(AbortSignal), credentials: 'omit', referrerPolicy: 'no-referrer',
  });
});

it('does not apply remembered car names to a different comparison', async () => {
  const keys = resumablePair();
  api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
  await draw('/?tab=projects&seller=only&pair=' + keys.reverse().join('~'));
  const status = host.querySelector('.df-projects [role=status]')?.textContent;
  expect(status).toContain('Checking recent ads');
  expect(status).not.toContain('Test Truck');
  expect(host.querySelector('.df-projects a[href^="/vehicle/"]')).toBeNull();
});

it('offers a known ad after a failed national read without inventing a ranking or retrying', async () => {
  primeReviewedAd();
  api.rpc.mockReturnValue({ abortSignal: async () => ({ error: new Error('timeout') }) });
  await draw('/?tab=projects&seller=only&view=donor');
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  expect(host.querySelector('.df-recent-ads')?.textContent).toContain('F-100');
  expect(host.querySelector('.df-projects')?.textContent).toContain('Try again');
  expect(host.querySelector('.df-study')).toBeNull();
  await click('.df-recent-ads button');
  await click('dialog button[aria-label="Close"]');
  expect(api.rpc).toHaveBeenCalledTimes(1);
});

it('retries an interrupted shared listing in place without guessing or replacing the saved filters', async () => {
  const sample = primeProjects();
  const [a] = sample.rows;
  client.removeQueries({ queryKey: ['discover', visitor(), 'projects'] });
  api.rpc.mockReturnValueOnce({ abortSignal: async () => ({ error: new Error('timeout') }) })
    .mockReturnValueOnce({ abortSignal: () => new Promise(() => {}) });
  await draw('/?tab=projects&seller=only&view=donor&find=ask.' + a.vehicle_id + '.' + a.event_id);
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  const reader = host.querySelector('dialog')!;
  expect(reader.textContent).toContain('couldn’t load this listing');
  expect(reader.textContent).not.toContain('outside the current selection');
  expect(reader.querySelector('a')?.getAttribute('href')).toBe('/vehicle/' + a.vehicle_id);
  expect(api.rpc).toHaveBeenCalledTimes(1);
  await click('dialog .df-primary');
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  expect(reader.textContent).toContain('Opening listing');
  expect(reader.querySelector('.df-primary')).toBeNull();
  expect(api.rpc).toHaveBeenCalledTimes(2);
  expect(api.rpc.mock.calls[1]).toEqual(api.rpc.mock.calls[0]);
  await act(async () => {
    client.setQueryData(['discover', visitor(), 'projects'], sample);
    await new Promise(resolve => setTimeout(resolve, 25));
  });
  expect(host.querySelector('dialog')).toBe(reader);
  expect(reader.querySelector('h2')?.textContent).toContain('Truck 3');
  expect(reader.querySelector('.df-assessment')?.textContent).toContain('Donor candidate');
  await click('dialog [aria-label="Close"]');
  expect(host.querySelector<HTMLSelectElement>('.df-seller-filter select')?.value).toBe('only');
  expect(host.querySelectorAll('.df-project-grid article')).toHaveLength(1);
});

it('offers a fresh lookup for an expired sample without displaying its old terms', async () => {
  const sample = primeProjects();
  const [a] = sample.rows;
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, asOf: now - 20 * 60_000 });
  await draw('/?tab=projects&find=ask.' + a.vehicle_id + '.' + a.event_id);
  expect(host.querySelector('dialog .df-primary')?.textContent).toBe('Try again');
  expect(host.querySelector('dialog .df-assessment')).toBeNull();
  expect(host.querySelector('dialog')?.textContent).not.toContain('$300');
  expect(api.rpc).not.toHaveBeenCalled();
});

it('keeps a successful lookup without a match distinct from an interrupted lookup', async () => {
  primeProjects();
  await draw('/?tab=projects&find=ask.' + lot(1).id + '.' + lot(2).id);
  expect(host.querySelector('dialog')?.textContent).toContain('outside the current selection');
  expect(host.querySelector('dialog')?.textContent).not.toContain('Try again');
  expect(api.rpc).not.toHaveBeenCalled();
});

it.each([
  ['classifieds', 'ask.' + lot(3).id + '.' + lot(4).id],
  ['board', 'lot.' + lot(1).id + '.1975-ford-f-100-1'],
])('retries only the failed %s request when opening a Discover link', async (pool, key) => {
  client.removeQueries({ queryKey: ['discover', visitor(), pool] });
  api.rpc.mockReturnValue({ abortSignal: async () => ({ error: new Error('timeout') }) });
  await draw('/?find=' + key);
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  expect(host.querySelector('dialog .df-primary')?.textContent).toBe('Try again');
  await click('dialog .df-primary');
  expect(api.rpc).toHaveBeenCalledTimes(2);
  expect(api.rpc.mock.calls[1]).toEqual(api.rpc.mock.calls[0]);
});

it('leaves a direct national listing alone even if Discover already knows the same ad', async () => {
  primeReviewedAd();
  await draw('/?tab=projects&find=ask.' + lot(3).id + '.' + lot(4).id);
  expect(host.querySelector('.df-recent-ads')).toBeNull();
  expect(host.querySelector('dialog .df-assessment')).toBeNull();
  expect(host.querySelector('dialog')?.textContent).not.toContain('$5,200');
});

it('does not substitute fallback cards when waiting for a direct pair', async () => {
  primeReviewedAd();
  await draw('/?tab=projects&pair=ask.unknown~ask.unknown');
  expect(host.querySelector('.df-recent-ads')).toBeNull();
  expect(host.querySelector('dialog')).toBeNull();
});

it.each([0, 1])('keeps the original question and identifies side %i by event when an ad leaves the sample', async index => {
  const keys = resumablePair();
  const sample = primeProjects();
  const missing = sample.rows[index], current = sample.rows[1 - index];
  // The same vehicle has a different ad now. That event is not the one the visitor chose.
  const rows = sample.rows.map(row => row === missing ? { ...row, event_id: lot(8).id, asking_price: 1600 } : row);
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows });
  await draw('/?tab=projects&seller=only&pair=' + keys.join('~'));
  const panel = () => host.querySelector('.df-missing-pair')!;
  expect(panel().querySelector('h2')?.textContent).toBe('What could still be rebuilt?');
  expect(Array.from(panel().querySelectorAll('strong'), el => el.textContent)).toEqual(['1986 Test Truck 3', '1986 Test Truck 5']);
  expect(panel().querySelector('a')?.textContent).toContain(missing.model);
  expect(panel().querySelector('a')?.textContent).toContain('Availability unknown');
  expect(panel().querySelector('a')?.getAttribute('href')).toBe('/vehicle/' + missing.vehicle_id);
  expect(panel().querySelector(':scope > button')?.textContent).toContain(current.model);
  expect(panel().textContent).not.toContain('$');
  expect(host.querySelector('dialog')).toBeNull();
  await click('.df-missing-pair > button');
  expect(host.querySelector('dialog .df-sheet-text .df-actions a')?.getAttribute('href')).toBe(current.url);
  await click('dialog [aria-label="Close"]');
  expect(history().progress.step.kind).toBe('compare');
  await click('.df-missing-pair .df-link');
  expect(panel()).toBeNull();
  expect(document.activeElement).toBe(host.querySelector('.df-calls [aria-pressed=true]'));
  expect(history().progress.step).toEqual({ kind: 'browse', filters: 'seller=only' });
  expect(host.querySelector<HTMLSelectElement>('.df-seller-filter select')?.value).toBe('only');
});

it('offers both histories when neither original ad is in the new sample', async () => {
  const keys = resumablePair();
  const sample = primeProjects();
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows: sample.rows.slice(2) });
  await draw('/?tab=projects&seller=only&pair=' + keys.join('~'));
  const links = Array.from(host.querySelectorAll('.df-missing-pair a'));
  expect(links.map(a => a.getAttribute('href'))).toEqual(sample.rows.slice(0, 2).map(row => '/vehicle/' + row.vehicle_id));
  expect(links.every(a => a.textContent?.includes('Outside this sample'))).toBe(true);
  expect(host.querySelector('.df-missing-pair > button')).toBeNull();
  expect(host.querySelector('dialog')).toBeNull();
  await click('.df-calls button:nth-child(2)');
  expect(host.querySelector('.df-missing-pair')).toBeNull();
  expect(history().progress.step).toEqual({ kind: 'browse', filters: 'view=donor&seller=only' });
});

it('does not borrow names or the question from another comparison link', async () => {
  const keys = resumablePair();
  const sample = primeProjects();
  client.setQueryData(['discover', visitor(), 'projects'], { ...sample, rows: [sample.rows[0]] });
  await draw('/?tab=projects&pair=' + keys.slice().reverse().join('~'));
  const message = host.querySelector('.df-missing-pair')!;
  expect(message.querySelector('h2')?.textContent).toBe('Compare listings');
  expect(message.querySelector('a')?.textContent).toContain('First vehicle');
  expect(message.textContent).not.toContain('Truck 5');
  expect(message.querySelector(':scope > button')?.textContent).toContain('Truck 3');
  expect(api.rpc).not.toHaveBeenCalled();
});

it('does not silently substitute a different vehicle when a comparison link has aged out', async () => {
  primeProjects();
  await draw('/?tab=projects&pair=ask.unknown~ask.unknown');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.querySelector('.df-projects')?.textContent).toContain('Both listings need to be current');
});

it('retires expired sample data and keeps the notebook reachable', async () => {
  const projects = primeProjects();
  client.setQueryData(['discover', visitor(), 'projects'], { ...projects, asOf: now - 20 * 60_000 });
  await draw('/?tab=projects');
  expect(host.querySelector('.df-projects')?.textContent).toContain('latest US sample is unavailable');
  expect(host.querySelector('.df-projects a[href="/?tab=notebook"]')).toBeTruthy();
  expect(host.querySelector('.df-project-grid')).toBeNull();
});

it('does not reintroduce a parts-only offer after the classified reader withdraws its comparison', async () => {
  primeAd(null);
  const classified = ['discover', visitor(), 'classifieds'];
  client.setQueryData(classified, (rows: object[] = []) => rows.map(row =>
    ({ ...row, condition: 'for parts only', position: null, low_ask_until: null })));
  await draw('/?find=ask.' + lot(3).id + '.' + lot(4).id);
  expect(host.querySelector('.df-shelf[aria-label="From the classifieds"]')).toBeNull();
  const dialog = host.querySelector('dialog')!;
  expect(dialog.textContent).toContain('availability is unknown');
  expect(dialog.textContent).not.toMatch(/median|5,200/);
  expect(dialog.querySelector('a')?.getAttribute('href')).toBe('/vehicle/' + lot(3).id);
  expect(api.rpc).not.toHaveBeenCalledWith('get_vehicle_specs', { p_vehicle_id: lot(3).id });
});

it('keeps a structured parts-car condition even when the matched account is unavailable', async () => {
  primeAd(null);
  const classified = ['discover', visitor(), 'classifieds'];
  client.setQueryData(classified, (rows: object[] = []) => rows.map(row => ({ ...row, condition: 'parts car' })));
  client.setQueryData(['market-row-specs', lot(3).id], []);
  await draw();
  await click('.df-shelf .df-read');
  expect(host.querySelector('.df-condition')?.textContent).toContain('Listed as parts car');
  expect(host.querySelector('dialog')?.textContent).toContain('Listed as parts car');
  expect(host.querySelector('dialog')?.textContent).not.toMatch(/Only the search|below/);
  expect(host.querySelector('dialog a[href*="#listing-"]')).toBeNull();
  expect(host.querySelector('dialog a[href^="https://www.facebook.com/"]')).not.toBeNull();
});

it('does not reprice a past save or insert a later quote into its terms', async () => {
  primeAd(null);
  client.setQueryData(['market-row-specs', lot(3).id], preservedOffer('This truck needs a rear end.'));
  await draw();
  await click('.df-shelf .df-read');
  await click('dialog .df-save');
  const [original] = pagesFrom(localStorage.getItem(notebook()));
  expect(original.receipt?.text).toContain('needs a rear end');
  await act(async () => {
    client.setQueryData(['market-row-specs', lot(3).id], preservedOffer('Frame rot.'));
    client.setQueryData(['discover', visitor(), 'classifieds'], (rows: object[] = []) =>
      rows.map(row => ({ ...row, asking_price: 2400 })));
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  expect(host.querySelector('dialog blockquote')?.textContent).toContain('Frame rot.');
  expect(host.querySelector('dialog .df-dek')?.textContent).toContain('$2,400');
  const editor = host.querySelector<HTMLTextAreaElement>('#find-note')!;
  await act(() => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(editor, 'Check the paperwork.');
    editor.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await click('.df-note-controls button');
  const [saved] = pagesFrom(localStorage.getItem(notebook()));
  expect(saved.receipt).toEqual(original.receipt);
  expect(saved.note).toBe('Check the paperwork.');
});


it.each([100, 650])('avoids a moving first card when classifieds win the race by %i ms', async (delay) => {
  vi.useFakeTimers();
  try {
    const key = ['discover', visitor(), 'board'];
    client.removeQueries({ queryKey: key });
    api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
    primeAd(null);
    await draw();
    expect(host.querySelector('h1')).toBeNull();
    await act(async () => { await vi.advanceTimersByTimeAsync(delay); });
    const fast = delay < 500;
    expect(host.querySelector('h1')?.textContent).toBe(fast ? undefined : '$5,200 asking');
    await act(async () => {
      client.setQueryData(key, { syncedAt: now, auctions: [lot(1)] });
      await vi.advanceTimersByTimeAsync(10);
    });
    expect(host.querySelector('h1')?.textContent).toBe(fast ? '35 years in one family?' : '$5,200 asking');
    expect(host.querySelectorAll('.df-shelf .df-card')).toHaveLength(fast ? 1 : 0);
    if (!fast) {
      await click('[aria-label="Next story"]');
      expect(host.querySelector('h1')?.textContent).toBe('35 years in one family?');
    }
  } finally { vi.useRealTimers(); }
});

it.each([
  { recency: { dated: 17, days_730: 5 }, expected: '17 dated · 3 undated' },
  { recency: { dated: 20, days_730: 5 }, expected: '20 dated' },
  { recency: { dated: 21, days_730: 5 }, expected: null },
  { recency: { dated: 3, days_730: 5 }, expected: null },
  { recency: null, expected: null },
])('distinguishes all prices from known sale dates ($recency)', async ({ recency, expected }) => {
  primeAd(recency);
  client.setQueryData(['market-row-specs', lot(3).id], preservedOffer('This truck needs a rear end.'));
  await draw();
  await click('.df-shelf .df-read');
  const evidence = host.querySelector('dialog .df-comparison details')?.textContent;
  expect(evidence).toContain('$14,000 median across 20 sales.');
  expect(evidence).toContain('Known sale dates · 2003-01-05 – ' + at.slice(0, 10));
  if (expected) {
    expect(evidence).toContain(expected);
    expect(evidence).toContain('5 in the 730 days through ' + at.slice(0, 10));
  } else expect(evidence).not.toMatch(/dated|730 days/);
});

it.each([true, false])('applies gallery eligibility before opening an ad, including when a board cover was removed (%s)', async (hasPhoto) => {
  const sample = { n: 20, thin: false, p25: 8500, p50: 14000, p75: 19000, at_or_below: 1,
    as_of: at, year_from: 1975, year_to: 1975, by_source: {} };
  const until = new Date(now + 3600000).toISOString();
  const row = {
    year: 1975, make: 'Ford', model: 'F-100', source: 'craigslist', vehicle_id: lot(3).id, event_id: lot(4).id,
    url: 'https://www.craigslist.org/view/d/ford/example1', asking_price: 5200,
    image: 'https://images.craigslist.org/excluded.jpg', first_seen_at: at, witnessed_at: at, live_until: until, low_ask_until: until,
    position: { family: 'F-Series', family_id: lot(5).id, basis: 'asked', asked: sample, sold: sample },
  };
  client.setQueryData(['discover', visitor(), 'classifieds'], [row]);
  const photo = { vehicle_id: row.vehicle_id, source_url: row.url, image_url: 'https://images.craigslist.org/eligible.jpg' };
  const data = [{ ...photo, vehicle_id: lot(9).id }, { ...photo, source_url: 'https://www.craigslist.org/view/d/ford/example2' }];
  if (hasPhoto) data.push(photo);
  const filter = vi.fn().mockReturnThis();
  api.from.mockReturnValue({ select: filter, eq: filter, not: filter, is: filter, order: filter, limit: filter,
    abortSignal: () => Promise.resolve({ data, error: null }) });
  await draw();
  await click('.df-shelf .df-read');
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 10)); });
  expect(api.from).toHaveBeenCalledWith('vehicle_images_public');
  expect(filter).toHaveBeenCalledWith('vehicle_image_gallery_eligible', true);
  expect(filter).toHaveBeenCalledWith('source_url', row.url);
  expect(filter).toHaveBeenCalledWith('vehicle_id', row.vehicle_id);
  const photos = Array.from(host.querySelectorAll<HTMLImageElement>('dialog .df-cover img')).map(i => i.src);
  expect(photos).toEqual(hasPhoto ? [photo.image_url] : []);
  if (!hasPhoto) expect(host.querySelector('dialog .df-cover')?.textContent).toContain('No eligible photos');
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

it('uses the full annual count with the median and keeps the selected offer out of the rank', async () => {
  primeAd(null, { 'Facebook Marketplace': 12, Craigslist: 9 });
  client.setQueryData(['market-row-specs', lot(3).id], preservedOffer('This truck needs a rear end.'));
  await draw();
  await click('.df-shelf .df-read');
  const text = host.querySelector('dialog .df-comparison')?.textContent;
  expect(text).toContain('$14,000 median · 21 asks');
  expect(text).toContain('below 19 of 20 others');
  expect(text).toContain('source counts cover 21 ads');
  expect(text).toContain('Facebook Marketplace (12) · Craigslist (9)');
  expect(text).toContain('median across 20 sales.');
});

it('saves an ordered field note and makes re-opening the extras an explicit choice', async () => {
  const personal = { key: 'note.local', title: 'Truck', note: 'For my eyes only', url: 'https://example.test/a', savedAt: now };
  const auction = clip(readLot(lot(1), now, now)!, 'Unrelated auction writing');
  localStorage.setItem(notebook(), JSON.stringify([personal, auction]));
  await draw('/?tab=notebook');
  await act(async () => { host.querySelector<HTMLElement>('.df-write')!.click(); await import('./FieldNote'); });
  const button = (text: string) => Array.from(host.querySelectorAll('dialog button,.df-page button'))
    .find(el => el.textContent === text) as HTMLButtonElement;
  const set = (selector: string, value: string) => act(() => {
    const field = host.querySelector<HTMLInputElement | HTMLTextAreaElement>(selector)!;
    Object.getOwnPropertyDescriptor(Object.getPrototypeOf(field), 'value')!.set!.call(field, value);
    field.dispatchEvent(new Event('input', { bubbles: true }));
  });
  const selected = () => host.querySelectorAll('dialog input[type=checkbox]:checked').length;
  expect(selected()).toBe(0);
  expect(host.querySelector('.df-field-heading button')).toBeNull();
  await set('dialog .df-field-text input', 'One question');
  await set('dialog textarea', 'Guest writing');
  expect(button('Preview file').disabled).toBe(true);
  await act(() => host.querySelectorAll<HTMLInputElement>('.df-choice input')[1].click());
  await click('.df-choice input');
  await click('.df-field-heading button');
  expect(Array.from(host.querySelectorAll('.df-cited h3'), h => h.textContent)).toEqual([auction.title, personal.title]);
  expect(host.querySelector('.df-field')!.innerHTML).not.toMatch(/eyes only|example.test|Unrelated auction/);
  await act(() => host.querySelectorAll<HTMLButtonElement>('.df-cited button')[1].click());
  expect(host.querySelector('.df-private-reading')?.textContent).toContain(personal.note);
  expect(host.querySelector('.df-field')!.innerHTML).not.toMatch(/example.test|Unrelated auction/);
  await click('[aria-label="Edit field note"]');
  expect(selected()).toBe(2);
  expect(host.querySelector<HTMLInputElement>('.df-field-text input')?.value).toBe('One question');
  expect(host.querySelector<HTMLTextAreaElement>('.df-field-text textarea')?.value).toBe('Guest writing');
  await act(() => button('Preview file').click());
  expect(host.querySelector('.df-field')!.innerHTML).not.toMatch(/eyes only|example.test|Unrelated auction/);
  await click('[aria-label="Edit field note"]');
  await click('.df-choice label:nth-of-type(2) input');
  expect(selected()).toBe(3);
  await act(() => button('Save in notebook').click());
  const pages = pagesFrom(localStorage.getItem(notebook()));
  expect(pages).toHaveLength(3);
  expect(pages[0].references).toEqual([auction, personal].map(p => ({ key: p.key, savedAt: p.savedAt })));
  expect(JSON.stringify(pages[0])).not.toMatch(/eyes only|example.test|Unrelated auction/);
  await act(() => button('Preview file').click());
  const preview = host.querySelector('.df-field')!;
  expect(preview.textContent).toContain(personal.note);
  expect(preview.innerHTML).not.toMatch(/example.test|Unrelated auction/);
  await click('dialog [aria-label="Close"]');
  await act(() => button('Open field note').click());
  expect(selected()).toBe(2);
  await act(() => button('Preview file').click());
  expect(host.querySelector('.df-field')!.textContent).not.toContain(personal.note);
  viewer.id = 'another-reader';
  prime(viewer.id);
  await draw('/?tab=notebook');
  expect(host.querySelector('dialog')).toBeNull();
  expect(host.textContent).not.toMatch(/Guest writing|Truck|For my eyes only/);
  expect(localStorage.getItem(notebook(viewer.id))).toBeNull();
  expect(pagesFrom(localStorage.getItem(notebook()))).toEqual(pages);
});

it('withdraws the preview if a selected page changes or disappears in a second tab', async () => {
  const entry = { key: 'note.source', title: 'Original', note: 'secret', savedAt: now, url: '' };
  const saved = { key: 'note.field', title: 'Field', note: 'Thought', savedAt: now, url: '',
    references: [{ key: entry.key, savedAt: entry.savedAt }] };
  localStorage.setItem(notebook(), JSON.stringify([saved, entry]));
  await draw('/?tab=notebook');
  await act(async () => { host.querySelector<HTMLElement>('.df-page-links button')!.click(); await import('./FieldNote'); });
  const notify = (data: object[]) => act(() => {
    window.dispatchEvent(new StorageEvent('storage', { key: notebook(), newValue: JSON.stringify(data) }));
  });
  await click('.df-field-heading button');
  await click('.df-cited button');
  expect(host.querySelector('.df-private-reading')?.textContent).toContain('secret');
  await notify([saved, { ...entry, savedAt: now + 5, note: 'Changed elsewhere' }]);
  expect(host.querySelector('.df-field')?.textContent).not.toMatch(/secret|Changed elsewhere/);
  expect(host.querySelector('.df-field-heading button')).toBeNull();
  await notify([saved, entry]);
  expect(host.querySelector('.df-cited')).toBeNull();
  await click('.df-field-controls .df-primary');
  expect(host.querySelector('.df-cited')?.textContent).toContain('Original');
  await notify([saved, { ...entry, savedAt: now + 10, title: 'Changed', note: 'Updated writing' }]);
  expect(host.querySelector('.df-cited')).toBeNull();
  expect(host.querySelector('.df-field')?.textContent).not.toContain('Updated writing');
  expect(host.querySelector('.df-field [role="alert"]')?.textContent).toContain('source has changed');
  expect(host.querySelector<HTMLButtonElement>('.df-field-controls .df-primary')?.disabled).toBe(true);
  await click('dialog .df-choice [role="alert"] button');
  await click('.df-field-controls .df-primary');
  expect(host.querySelector('.df-cited')?.textContent).toContain('Changed');
  expect(host.querySelector('.df-cited')?.textContent).not.toContain('Updated writing');
  await notify([saved]);
  expect(host.querySelector('.df-cited')).toBeNull();
  expect(host.querySelector('.df-field [role="alert"]')?.textContent).toContain('has been removed');
  expect(host.querySelector<HTMLButtonElement>('.df-field-controls .df-primary')?.disabled).toBe(true);
});

it('preserves both edits if a newer field note is already stored before the tab is notified', async () => {
  const lead = { key: 'note.lead', title: 'Truck', note: '', savedAt: now, url: '' };
  const entry = { key: 'note.writing', title: 'Repairs', note: 'Original', savedAt: now - 20, url: '',
    references: [{ key: lead.key, savedAt: now }] };
  localStorage.setItem(notebook(), JSON.stringify([entry, lead]));
  await draw('/?tab=notebook');
  await act(async () => { host.querySelector<HTMLElement>('.df-page-links button')!.click(); await import('./FieldNote'); });
  const button = () => host.querySelector<HTMLButtonElement>('.df-field-controls .df-secondary')!;
  const field = host.querySelector<HTMLTextAreaElement>('.df-field textarea')!;
  await act(() => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(field, 'My new idea');
    field.dispatchEvent(new Event('input', { bubbles: true }));
  });
  const other = { ...entry, savedAt: now - 5, note: 'Newer thought' };
  const saved = JSON.stringify([other, lead]);
  localStorage.setItem(notebook(), saved);
  expect(button().textContent).toBe('Save in notebook');
  await act(() => button().click());
  expect(localStorage.getItem(notebook())).toBe(saved);
  expect(field.value).toBe('My new idea');
  expect(button().textContent).toBe('Save a copy');
  await act(() => button().click());
  const current = pagesFrom(localStorage.getItem(notebook()));
  expect(current).toHaveLength(3);
  expect(current.slice(1)).toEqual([other, lead]);
  expect(current[0].key).not.toBe(entry.key);
  expect(current[0].note).toBe('My new idea');
  expect(current[0].references).toEqual(entry.references);
  expect(button().textContent).toBe('Saved');
});

it('moves from a suggested comparison to two citations in one write and keeps the editor after expiry', async () => {
  const projects = primeProjects();
  await draw('/?tab=projects&seller=only');
  expect(host.querySelector('.df-study')?.textContent).toContain('Compare two “parts only” ads');
  await click('.df-study');
  expect(host.querySelector('dialog h2')?.textContent).toContain('What’s left?');
  const save = vi.spyOn(localStorage, 'setItem');
  await act(async () => { host.querySelector<HTMLElement>('.df-write-pair button')!.click(); await import('./FieldNote'); });
  expect(save.mock.calls.filter(([key]) => key === notebook())).toHaveLength(1);
  const pages = pagesFrom(localStorage.getItem(notebook()));
  expect(pages.map(p => p.url)).toEqual(projects.rows.slice(0, 2).map(row => row.url));
  expect(host.querySelectorAll('.df-choice input:checked')).toHaveLength(2);
  const title = host.querySelector<HTMLInputElement>('.df-field-text input')!;
  await act(() => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(title, 'Two takes');
    title.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await act(async () => {
    client.setQueryData(['discover', visitor(), 'projects'], { ...projects, asOf: now - 20 * 60_000 });
    await new Promise(resolve => setTimeout(resolve, 10));
  });
  expect(host.querySelector('.df-project-grid')).toBeNull();
  expect(host.querySelector<HTMLInputElement>('.df-field-text input')?.value).toBe('Two takes');
  await click('.df-field-controls .df-secondary');
  const entry = pagesFrom(localStorage.getItem(notebook()))[0];
  expect(entry.title).toBe('Two takes');
  expect(entry.references).toEqual(pages.map(({ key, savedAt }) => ({ key, savedAt })));
  await click('.df-field-controls .df-primary');
  expect(host.querySelectorAll('.df-cited')).toHaveLength(2);
  expect(host.querySelector('.df-field')!.textContent).not.toContain('Jane');
});

it('never silently replaces a saved price or includes earlier writing when collecting both ads', async () => {
  primeProjects();
  await draw('/?tab=projects&seller=only');
  await click('.df-study');
  await click('.df-pair-cars .df-save');
  const entry = pagesFrom(localStorage.getItem(notebook()))[0];
  const changed = { ...entry, savedAt: entry.savedAt - 100, note: 'Unshared writing',
    receipt: { ...entry.receipt!, text: '$240 asking' } };
  localStorage.setItem(notebook(), JSON.stringify([changed]));
  await click('.df-write-pair button');
  expect(host.querySelector('.df-pair [role="alert"]')?.textContent).toContain('notebook changed');
  expect(pagesFrom(localStorage.getItem(notebook()))).toEqual([changed]);
  await act(async () => { host.querySelector<HTMLElement>('.df-write-pair button')!.click(); await import('./FieldNote'); });
  expect(pagesFrom(localStorage.getItem(notebook()))[1]).toEqual(changed);
  expect(host.querySelector('.df-field')?.textContent).toContain('$240 asking');
  expect(host.querySelector('.df-field')?.textContent).not.toContain('Unshared writing');
  expect(host.querySelectorAll('.df-choice input:checked')).toHaveLength(2);
  expect(host.querySelector<HTMLInputElement>('.df-choice label:nth-of-type(2) input')?.checked).toBe(false);
  await click('dialog button[aria-label="Close"]');
  expect(host.querySelector('.df-write-pair')?.textContent).toContain('Write about both');
  const save = vi.spyOn(localStorage, 'setItem');
  await click('.df-write-pair button');
  expect(save.mock.calls.filter(([key]) => key === notebook())).toHaveLength(0);
});

it('leaves the comparison open if storage cannot keep both ads', async () => {
  primeProjects();
  await draw('/?tab=projects&seller=only');
  await click('.df-study');
  vi.spyOn(localStorage, 'setItem').mockImplementation(() => { throw Error('Storage full'); });
  await click('.df-write-pair button');
  expect(host.querySelector('.df-pair [role="alert"]')?.textContent).toContain('Check storage');
  expect(host.querySelector('.df-field')).toBeNull();
  expect(pagesFrom(localStorage.getItem(notebook()))).toEqual([]);
});

it('compares the two visible homepage picks and closes back to the same shelf', async () => {
  const projects = primeProjects();
  const next = projects.rows.map((r, i) => i === 1 ? { ...r, project: { ...r.project, seller: 'options' } } : r);
  client.setQueryData(['discover', visitor(), 'projects'], { ...projects, rows: next });
  await draw();
  const picks = Array.from(host.querySelectorAll<HTMLAnchorElement>('.df-project-picks a'))
    .map(a => new URL(a.href).searchParams.get('find'));
  const shortcut = host.querySelector<HTMLAnchorElement>('.df-project-links a[href*="pair="]')!;
  expect(shortcut.textContent).toContain('Compare these two');
  expect(picks).toHaveLength(2);
  expect(new URL(shortcut.href).searchParams.get('pair')?.split('~')).toEqual(picks);
  await act(() => shortcut.click());
  expect(host.querySelector('dialog .df-pair')?.textContent).toContain('Donor candidate');
  expect(host.querySelector('dialog .df-pair')?.textContent).toContain('Project candidate');
  await click('button[aria-label="Close"]');
  expect(host.querySelector('.df-project-picks')).toBeTruthy();
  expect(host.querySelector('dialog')).toBeNull();
});

it('retains the shown pair when the same offer arrives late and gives way to changed terms', async () => {
  vi.useFakeTimers();
  const projects = primeProjects();
  const classified = ['discover', visitor(), 'classifieds'];
  client.removeQueries({ queryKey: classified });
  api.rpc.mockReturnValue({ abortSignal: () => new Promise(() => {}) });
  await draw();
  const shortcut = () => host.querySelector<HTMLAnchorElement>('.df-project-links a[href*="pair="]')?.href;
  const before = shortcut();
  expect(before).toContain(lot(3).id);
  await click('.df-project-links a[href*="pair="]');
  await act(async () => {
    primeAd(null);
    client.setQueryData(classified, (rows: object[] = []) =>
      rows.map(row => ({ ...row, asking_price: projects.rows[0].asking_price })));
    await vi.advanceTimersByTimeAsync(35);
  });
  await click('button[aria-label="Close"]');
  expect(shortcut()).toBe(before);
  expect(host.querySelectorAll('.df-shelf[aria-label="From the classifieds"]')).toHaveLength(0);
  await act(async () => { primeAd(null); await vi.advanceTimersByTimeAsync(35); });
  expect(shortcut()).not.toContain(lot(3).id);
  expect(host.querySelector('.df-shelf[aria-label="From the classifieds"]')?.textContent).toContain('$5,200');
});

it('offers a guest a profile, a vehicle-specific research question and a private draft without automatic writes', async () => {
  await draw();
  const panel = host.querySelector('.df-start')!;
  expect(panel.querySelector('a')?.getAttribute('href')).toBe('/signup?returnUrl=%2Fvehicle%2Fadd');
  await click('.df-topics button:nth-child(3)');
  expect(panel.querySelector('a')?.getAttribute('href')).toBe('/mcp-advisor');
  await click('.df-start button.df-link');
  expect(panel.querySelector('textarea')?.value).toContain(lot(1).id);
  await click('.df-topics button:nth-child(4)');
  expect(panel.textContent).toContain('TestFlight');
  await click('.df-topics button:nth-child(2)');
  expect(panel.textContent).toContain('Working concepts');
  expect(panel.querySelector('a')?.getAttribute('href')).toBe('/?tab=garage&publish=concept');
  expect(localStorage.length).toBe(0);
  expect(sessionStorage.length).toBe(0);
  await click('.df-start button.df-link');
  expect(host.querySelector('dialog #find-note')).toBeTruthy();
  expect(host.querySelector('dialog .df-note')?.textContent).toContain('Only in this browser');
  expect(host.querySelector('dialog a.df-primary')?.getAttribute('href')).toBe(lot(1).listingUrl);
  expect(localStorage.length).toBe(0);
});

it('sends an existing member directly to vehicle entry and leaves the notebook alone', async () => {
  viewer.id = 'returning';
  prime(viewer.id);
  await draw();
  expect(host.querySelector('.df-start a')?.getAttribute('href')).toBe('/vehicle/add');
  await click('a[href="/?tab=notebook"]');
  expect(host.querySelector('.df-start')).toBeNull();
});

it('takes a guest from the opening comparison to a blank field note with the exact two auctions', async () => {
  await draw();
  const link = host.querySelector('.df-opening')?.nextElementSibling;
  expect(link?.classList.contains('df-replay-card')).toBe(true);
  await click('.df-replay-card');
  expect(host.querySelector('.df-compose')).toBeNull();
  expect(localStorage.getItem(notebook())).toBeNull();
  await click('.df-study button.df-primary');
  const stored = localStorage.getItem(notebook());
  await act(async () => { host.querySelector<HTMLElement>('.df-compose')!.click(); await import('./FieldNote'); });
  expect(host.querySelector<HTMLInputElement>('.df-field-text input')?.value).toBe('');
  expect(host.querySelector<HTMLTextAreaElement>('.df-field-text textarea')?.value).toBe('');
  expect(host.querySelectorAll('.df-choice input:checked')).toHaveLength(1);
  await click('.df-field-heading button');
  const { earlier, lot } = edition.stories[0];
  const links = Array.from(host.querySelectorAll<HTMLAnchorElement>('.df-cited a'), a => a.href);
  expect(links.slice(0, 2)).toEqual([earlier!.sourceUrl, lot.sourceUrl]);
  expect(host.querySelectorAll('.df-note-bids span')).toHaveLength(earlier!.bids.length + lot.bids.length);
  expect(localStorage.getItem(notebook())).toBe(stored);
});

it('does not silently replace a saved auction from another edition when offering to write', async () => {
  const { lot, earlier } = edition.stories[0];
  const old = { key: 'lot.' + lot.vehicleId + '.' + new URL(lot.sourceUrl).pathname.split('/')[2],
    source: 'bat', url: lot.sourceUrl, title: lot.title, note: 'My earlier thought', savedAt: now,
    receipt: { text: 'Older record', observed: Date.parse(edition.readAt) - 1,
      archive: { id: lot.id, earlier: earlier!.sourceUrl } } };
  localStorage.setItem(notebook(), JSON.stringify([old]));
  await draw('/?tab=archive');
  expect(host.querySelector('.df-compose')).toBeNull();
  expect(host.querySelector('.df-study-text')?.textContent).toContain('different record');
  expect(pagesFrom(localStorage.getItem(notebook()))).toEqual([old]);
});
